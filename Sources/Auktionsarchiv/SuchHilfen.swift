import SwiftUI
import AppKit
import SQLite3

// Suchmaske und kleinere Lücken in Liste und Details wie BayWotch (Handbuch bw4doku.pdf, gelesen 15.11.2026:
// Kap. 4.1, 4.1.1, 4.1.2, 4.1.12, 4.6, 5, 6.1 bis 6.6, 6.26, 6.28, 7.8, 7.9, 7.17, 12.8.1; Bilder 171 und 172). Umgesetzt 15.11.2026.

// MARK: Artikeldetails: Versand nach, Verkaufsoptionen, geplante Laufzeit

extension Datenbank {
    /// BayWotch-Feld shipping_to (Teil 6: "<=-10000 = Ländergruppen, -1 = noch nicht bekannt, -3 = Selbstabholer, sonst Ländercode").
    /// Belegt: -10007 = "Europäische Union" (Bild 171, Artikel <Artikelnummer>), -3 und -1 laut Feldbeschreibung, Ländercode 77 = Deutschland.
    /// Andere Gruppen (-10006, -10001, -10000) und 0 sind nicht belegt und werden als Code angezeigt.
    static func versandZiel(_ code: Int64) -> String? {
        switch code {
        case -10007: return "Europäische Union"
        case -3: return "Nur Selbstabholer"
        case -1: return nil
        case 1...: return EbaySeite.name(code)
        default: return "Code \(code) (Bedeutung nicht belegt)"
        }
    }

    /// Verkaufsoptionen als Text (BayWotch zeigt Symbole mit Legende, Kap. 4.6.2; Bedeutung der Felder laut Teil 6).
    static func verkaufsoptionen(fett: Int64?, hervor: Int64?, rahmen: Int64?, top: Int64?, startseite: Int64?, premium: Int64?, galerie: Int64?,
                                 bilder: Int64?, xxl: Int64?, bilderschau: Int64?, sofortNeu: Int64?, vorlage: Int64?, preisvorschlag: Int64?,
                                 kaufoptionen: String?, bilderApi: Int?, mindestpreis: Int64?) -> String? {
        var l: [String] = []
        func an(_ v: Int64?) -> Bool { (v ?? 0) != 0 }
        if an(fett) { l.append("Fett") }
        if an(hervor) { l.append("Hervorgehoben") }
        if an(rahmen) { l.append("Rahmen") }
        if an(top) { l.append("Top-Angebot") }
        if an(startseite) { l.append("Startseite") }
        if an(premium) { l.append("Premium") }
        switch galerie { case 2: l.append("Galerie"); case 4: l.append("Top-Angebot in Galerie"); case 5: l.append("Galerie-Plus"); default: break }
        if let b = bilder, b > 0 { l.append("\(b) Bild\(b == 1 ? "" : "er")") } else if let b = bilderApi { l.append("\(b) Bild\(b == 1 ? "" : "er")") }
        if an(xxl) { l.append("XXL-Foto") }
        if an(bilderschau) { l.append("Bilderschau") }
        if an(vorlage) { l.append("Angebotsvorlage") }
        if an(mindestpreis) { l.append("Mindestpreis") }
        switch preisvorschlag {
        case 1: l.append("Preisvorschlag möglich")
        case 2: l.append("Preisvorschlag erfolgt")
        case 3: l.append("Mit Preisvorschlag verkauft")
        default: if (kaufoptionen ?? "").uppercased().contains("BEST_OFFER") { l.append("Preisvorschlag möglich") }
        }
        return l.isEmpty ? nil : l.joined(separator: ", ")
    }

    /// Ursprüngliches Ende (origin_end) für neu gespeicherte Artikel: Auktion = Ende; Festpreis = Start plus ein Monat
    /// (wie Bild 171: Start 21.07., origin_end 21.08., BayWotch zeigt "(31T)").
    static func geplantesEnde(_ t: Treffer) -> String? {
        let o = t.kaufoptionen.split(separator: ",").map(String.init)
        if o.contains("AUCTION") { return t.ende }
        guard let s = t.start, let d = ArtikelTabelle.lesen.date(from: s) else { return nil }
        return EbayClient.festpreisEnde(start: s, optionen: o, jetzt: d.addingTimeInterval(1))
    }

    /// Startpreis für Auktionen (Festlegung Nutzer 15.11.2026): der erste Preis, den LotScout von eBay bekommt (aktuelles Gebot),
    /// weil die Browse API keinen Startpreis liefert. Ohne Gebote ist das der Startpreis; mit Geboten nur der erste bekannte Preis.
    static func ersterPreis(_ t: Treffer) -> Int64? {
        guard t.kaufoptionen.contains("AUCTION"), t.gebotE4 > 0 else { return nil }
        return t.gebotE4
    }

    // MARK: Werte in der Tabelle system (Benutzer-Grundeinstellung der Suchmaske)
    func systemWert(_ k: String) -> String? {
        var v: String?
        _ = try? abfrage("SELECT value_text FROM system WHERE key_text=?", [.text(k)]) { st in v = Datenbank.text(st, 0) }
        return v
    }
    func setzeSystemWert(_ k: String, _ v: String) throws {
        try transaktion {
            try abfrage("DELETE FROM system WHERE key_text=?", [.text(k)])
            try abfrage("INSERT INTO system (key_text, value_text) VALUES (?,?)", [.text(k), .text(v)])
        }
    }

    /// Gespeicherte Artikel ohne Beschreibung (für "Beschreibung nachladen", Kap. 7.9)
    func ohneBeschreibung(_ nummern: [String]) throws -> Set<String> {
        var s = Set<String>()
        for teil in stride(from: 0, to: nummern.count, by: 500) {
            let n = Array(nummern[teil..<min(teil + 500, nummern.count)])
            try abfrage("SELECT article_no FROM artikel WHERE COALESCE(article_desc,'')='' AND article_no IN (\(Array(repeating: "?", count: n.count).joined(separator: ",")))",
                        n.map { .text($0) }) { st in if let x = Datenbank.text(st, 0) { s.insert(x) } }
        }
        return s
    }
}

// MARK: Historie der Eingabefelder (Kap. 4.1.2)

enum EingabeHistorie {
    static let maximal = 100
    static func schluessel(_ feld: String) -> String { "historie." + feld }
    static func eintraege(_ feld: String) -> [String] { UserDefaults.standard.stringArray(forKey: schluessel(feld)) ?? [] }
    static func setze(_ feld: String, _ l: [String]) { UserDefaults.standard.set(Array(l.prefix(maximal)), forKey: schluessel(feld)) }
    /// Neuester Eintrag zuerst, keine Doppelten
    static func merke(_ feld: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        setze(feld, [t] + eintraege(feld).filter { $0 != t })
    }
    static func alleLoeschen() { for f in ["suchtext", "verkaeufer"] { UserDefaults.standard.removeObject(forKey: schluessel(f)) } }
}

/// Dialog zur Historie eines Feldes: übernehmen, löschen, aktuellen Wert hinzufügen (Kap. 4.1.2)
struct HistorieDialog: View {
    let titel: String
    let feld: String
    @Binding var wert: String
    @Environment(\.dismiss) private var schliessen
    @State private var liste: [String] = []
    @State private var gewaehlt: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Historie: \(titel)").font(.headline)
            Text("Doppelklick oder \"Übernehmen\" setzt den Eintrag ins Feld. Neue Einträge kommen beim Verlassen des Feldes und bei jeder Suche dazu.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            List(liste, id: \.self, selection: $gewaehlt) { e in
                Text(e).lineLimit(1).help(e)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture(count: 2).onEnded { wert = e; schliessen() })
            }.frame(height: 260).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Button("Aktuellen Wert hinzufügen") { EingabeHistorie.merke(feld, wert); laden() }.disabled(wert.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Löschen") { if let g = gewaehlt { EingabeHistorie.setze(feld, liste.filter { $0 != g }); gewaehlt = nil; laden() } }.disabled(gewaehlt == nil)
                Button("Alle löschen") { EingabeHistorie.setze(feld, []); laden() }.disabled(liste.isEmpty)
                Spacer()
                Button("Schließen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { if let g = gewaehlt { wert = g }; schliessen() }.keyboardShortcut(.defaultAction).disabled(gewaehlt == nil)
            }
        }.padding(16).frame(width: 520).onAppear(perform: laden)
    }
    private func laden() { liste = EingabeHistorie.eintraege(feld) }
}

/// Verkäufer einzeln bearbeiten (29.11.2026, Wunsch Nutzer): oben die Verkäufer der Suchmaske je Zeile (entfernen, hinzufügen),
/// unten alle früher verwendeten Verkäufer einzeln (aus der Historie, Kombinationen mit "|" aufgeteilt). Gespeichert wird weiter
/// mit "|" getrennt wie BayWotch und wie der eBay-Filter sellers:{a|b}.
struct SuchVerkaeuferDialog: View {
    @Binding var wert: String
    @Environment(\.dismiss) private var schliessen
    @State private var namen: [String] = []
    @State private var gewaehlt: String?
    @State private var neuerName = ""
    @State private var frueher: [String] = []
    @State private var frueherGewaehlt: String?
    /// Aus der Historie zu löschende Namen; geschrieben erst bei "Übernehmen", "Abbrechen" verwirft sie (04.12.2026, Prüfbericht Codex)
    @State private var ausHistorie: Set<String> = []

    static func teile(_ s: String) -> [String] { s.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private func enthaelt(_ n: String) -> Bool { namen.contains { $0.lowercased() == n.lowercased() } }
    private func dazu(_ n: String) {
        for x in Self.teile(n) where !enthaelt(x) { namen.append(x) }
        neuerName = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Verkäufer").font(.headline)
            Text("Die Suche liefert nur Angebote dieser Verkäufer. Jede Zeile ist ein Verkäufer (eBay-Name).")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            List(namen, id: \.self, selection: $gewaehlt) { Text($0) }
                .frame(height: 150).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            HStack {
                TextField("eBay-Name des Verkäufers", text: $neuerName).onSubmit { dazu(neuerName) }
                Button("Hinzufügen") { dazu(neuerName) }.disabled(neuerName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Entfernen") { if let g = gewaehlt { namen.removeAll { $0 == g }; gewaehlt = nil } }.disabled(gewaehlt == nil)
                Button("Alle entfernen") { namen = []; gewaehlt = nil }.disabled(namen.isEmpty)
            }
            Divider()
            Text("Früher verwendete Verkäufer").font(.subheadline.bold())
            List(frueher, id: \.self, selection: $frueherGewaehlt) { n in
                Text(n).foregroundColor(enthaelt(n) ? .secondary : .primary)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture(count: 2).onEnded { dazu(n) })
            }.frame(height: 150).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Button("In die Suchmaske übernehmen") { if let f = frueherGewaehlt { dazu(f) } }.disabled(frueherGewaehlt == nil || frueherGewaehlt.map(enthaelt) == true)
                Button("Aus der Historie löschen") {
                    if let f = frueherGewaehlt { ausHistorie.insert(f.lowercased()); frueherGewaehlt = nil; laden() }
                }.disabled(frueherGewaehlt == nil)
                Spacer()
            }
            Text("Doppelklick auf einen früheren Verkäufer übernimmt ihn ebenfalls. Alle Änderungen, auch das Löschen aus der Historie, gelten erst mit \"Übernehmen\"; \"Abbrechen\" verwirft sie.").font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") {
                    if !neuerName.trimmingCharacters(in: .whitespaces).isEmpty { dazu(neuerName) }
                    wert = namen.joined(separator: "|")
                    if !ausHistorie.isEmpty {
                        // Namen aus allen Historien-Einträgen entfernen; leere und doppelte Einträge fallen weg
                        let l = EingabeHistorie.eintraege("verkaeufer").map { Self.teile($0).filter { !ausHistorie.contains($0.lowercased()) }.joined(separator: "|") }.filter { !$0.isEmpty }
                        var gesehen = Set<String>(); EingabeHistorie.setze("verkaeufer", l.filter { gesehen.insert($0).inserted })
                    }
                    EingabeHistorie.merke("verkaeufer", wert)
                    schliessen()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 480)
        .onAppear { namen = Self.teile(wert); laden() }
    }
    private func laden() {
        var gesehen = Set<String>(); var l: [String] = []
        for e in EingabeHistorie.eintraege("verkaeufer") { for n in Self.teile(e) where !ausHistorie.contains(n.lowercased()) && gesehen.insert(n.lowercased()).inserted { l.append(n) } }
        frueher = l.sorted { $0.lowercased() < $1.lowercased() }
    }
}

// MARK: Suchtext-Assistent (Kap. 5)

struct SuchtextTeile: Equatable {
    var alle = ""          // 5.1 Begriffe einbeziehen (UND)
    var ohne = ""          // 5.2 Begriffe ausschließen
    var gruppen = [""]     // 5.3 mögliche Begriffe (ODER), je Gruppe eine Zeile
    var wortfolgen = ""    // 5.4 Wortfolgen, je Zeile eine

    static func woerter(_ s: String) -> [String] { s.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) }

    /// Suchtext in LotScout-Syntax (wie das Feld: Wörter, (a, b) = eines davon, -wort = ohne, "Wortfolge")
    var text: String {
        var t = Self.woerter(alle)
        for g in gruppen { let w = Self.woerter(g); if w.count == 1 { t.append(w[0]) } else if w.count > 1 { t.append("(" + w.joined(separator: ", ") + ")") } }
        for f in wortfolgen.split(separator: "\n") { let x = f.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: ""); if !x.isEmpty { t.append("\"\(x)\"") } }
        t += Self.woerter(ohne).map { "-" + $0 }
        return t.joined(separator: " ")
    }

    /// Vorhandenen Suchtext zerlegen, damit der Assistent ihn bearbeiten kann
    init() {}
    init(_ s: String) {
        var alle: [String] = [], ohne: [String] = [], gruppen: [String] = [], folgen: [String] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c.isWhitespace { i = s.index(after: i); continue }
            let minus = c == "-"
            var j = minus ? s.index(after: i) : i
            guard j < s.endIndex else { break }
            if s[j] == "(" , let e = s[j...].firstIndex(of: ")") {
                let inhalt = String(s[s.index(after: j)..<e])
                if minus { ohne += Self.woerter(inhalt) } else { gruppen.append(Self.woerter(inhalt).joined(separator: ", ")) }
                i = s.index(after: e); continue
            }
            if s[j] == "\"", let e = s[s.index(after: j)...].firstIndex(of: "\"") {
                folgen.append(String(s[s.index(after: j)..<e])); i = s.index(after: e); continue
            }
            let start = j
            while j < s.endIndex, !s[j].isWhitespace { j = s.index(after: j) }
            let w = String(s[start..<j]).trimmingCharacters(in: CharacterSet(charactersIn: ","))
            if !w.isEmpty { if minus { ohne.append(w) } else { alle.append(w) } }
            i = j
        }
        self.alle = alle.joined(separator: " "); self.ohne = ohne.joined(separator: " ")
        self.gruppen = gruppen.isEmpty ? [""] : gruppen; self.wortfolgen = folgen.joined(separator: "\n")
    }
}

struct SuchtextAssistent: View {
    @Binding var suchtext: String
    @Environment(\.dismiss) private var schliessen
    @State private var t = SuchtextTeile()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Suchtext-Assistent").font(.headline)
            Text("Hilft, den Suchtext zu bilden, ohne die Suchsprache kennen zu müssen. Wörter mit Leerzeichen oder Komma trennen.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Alle diese Begriffe").frame(width: 170, alignment: .leading)
                    TextField("z. B. Beolab 18", text: $t.alle)
                }
                GridRow(alignment: .top) {
                    Text("Mindestens einer davon").frame(width: 170, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(t.gruppen.indices, id: \.self) { i in
                            HStack {
                                TextField("z. B. schwarz, weiß (eine Gruppe je Zeile)", text: $t.gruppen[i])
                                Button { t.gruppen.remove(at: i); if t.gruppen.isEmpty { t.gruppen = [""] } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).help("Gruppe entfernen")
                            }
                        }
                        Button("+ Weitere Gruppe") { t.gruppen.append("") }.buttonStyle(.borderless)
                    }
                }
                GridRow(alignment: .top) {
                    Text("Genaue Wortfolgen").frame(width: 170, alignment: .leading)
                    TextEditor(text: $t.wortfolgen).frame(height: 44).eingabeFlaeche()
                }
                GridRow {
                    Text("Keiner dieser Begriffe").frame(width: 170, alignment: .leading)
                    TextField("z. B. defekt Cover", text: $t.ohne)
                }
            }
            Divider()
            Text("Ergebnis:").font(.caption).foregroundColor(.secondary)
            Text(t.text.isEmpty ? "(leer)" : t.text).font(.system(.body, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { suchtext = t.text; schliessen() }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 560).onAppear { t = SuchtextTeile(suchtext) }
    }
}

// MARK: Suchmaske speichern unter (Kap. 6.3)

struct MaskeSpeichernUnterDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) private var schliessen
    @State private var ziel: Int64?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Suchmaske speichern unter").font(.headline)
            Text("Ordner wählen, in dem die aktuelle eBay-Suchmaske gespeichert wird. Eine vorhandene Suchmaske dieses Ordners wird ersetzt.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            List(selection: $ziel) {
                ForEach(z.ordnerBaum.filter { !$0.0.istSystem }, id: \.0.id) { (o, t) in
                    HStack {
                        Text(o.name).padding(.leading, CGFloat(t) * 12)
                        if o.hatSuche { Image(systemName: "binoculars").foregroundColor(.secondary).help("hat schon eine eBay-Suchmaske") }
                    }.tag(o.id)
                }
            }.frame(width: 400, height: 420)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Speichern") { if let ziel { z.speichereMaske(unter: ziel) }; schliessen() }.keyboardShortcut(.defaultAction).disabled(ziel == nil)
            }
        }.padding(16).onAppear { ziel = z.gewaehlterOrdner }
    }
}

// MARK: Suche im Browser (Kap. 4.1.12, 6.28)

enum EbayWeb {
    static let domain: [Int64: String] = [77: "www.ebay.de", 3: "www.ebay.co.uk", 16: "www.ebay.at", 193: "www.ebay.ch", 0: "www.ebay.com"]

    /// Suchadresse der eBay-Webseite für eine Suchmaske. Parameter der eBay-Webseite (nicht offiziell dokumentiert, am 15.11.2026
    /// in Chrome geprüft, siehe Projekt_Tracking): _nkw Suchtext, LH_TitleDesc Beschreibung, _sacat Kategorie, _udlo/_udhi Preis,
    /// LH_Auction/LH_BIN/LH_BO Angebotsformat, LH_ItemCondition Zustand, LH_FS versandkostenfrei, _sop Reihenfolge, Verkäufer.
    /// Rückgabe: Adresse und die Felder, die nicht übertragen wurden.
    static func adresse(_ m: Suchmaske) -> (URL?, [String]) {
        var q: [URLQueryItem] = []
        var fehlt: [String] = []
        let seite = m.ortTeile.seite
        q.append(URLQueryItem(name: "_nkw", value: m.suchtext))
        if m.inBeschreibung { q.append(URLQueryItem(name: "LH_TitleDesc", value: "1")) }
        q.append(URLQueryItem(name: "_sacat", value: m.kategorie.isEmpty ? "0" : m.kategorie))
        if m.preisMin > 0 { q.append(URLQueryItem(name: "_udlo", value: SuchmaskeAnsicht.zahlText(m.preisMin).replacingOccurrences(of: ",", with: "."))) }
        if m.preisMax > 0 { q.append(URLQueryItem(name: "_udhi", value: SuchmaskeAnsicht.zahlText(m.preisMax).replacingOccurrences(of: ",", with: "."))) }
        switch m.auktionstyp { case 1: q.append(URLQueryItem(name: "LH_Auction", value: "1")); case 2: q.append(URLQueryItem(name: "LH_BIN", value: "1")); case 3: q.append(URLQueryItem(name: "LH_BO", value: "1")); default: break }
        switch m.zustand { case 1: q.append(URLQueryItem(name: "LH_ItemCondition", value: "1000")); case 2: q.append(URLQueryItem(name: "LH_ItemCondition", value: "3000")); case 11: q.append(URLQueryItem(name: "LH_ItemCondition", value: "7000")); default: break }
        if m.versandfrei { q.append(URLQueryItem(name: "LH_FS", value: "1")) }
        q.append(URLQueryItem(name: "_sop", value: ["1": "10", "2": "15", "3": "16"][String(m.reihenfolge)] ?? "1"))
        if m.verkaeuferModus == 1, !m.verkaeufer.isEmpty {
            q += [URLQueryItem(name: "_fss", value: "1"), URLQueryItem(name: "_saslop", value: "1"), URLQueryItem(name: "_sasl", value: m.verkaeufer.joined(separator: ","))]
        }
        if m.ort != 0 { fehlt.append("Artikelstandort") }
        if m.ende > 0 { fehlt.append("Ende") }
        if !m.geboteVon.isEmpty || !m.geboteBis.isEmpty { fehlt.append("Gebote") }
        if m.verkaeufertyp != 0 { fehlt.append("Verkäufertyp") }
        if !m.naehePLZ.isEmpty { fehlt.append("Nähe") }
        if m.waehrung != 0 && m.waehrung != 7 { fehlt.append("Währung") }
        var c = URLComponents()
        c.scheme = "https"; c.host = domain[seite] ?? "www.ebay.de"; c.path = "/sch/i.html"; c.queryItems = q
        return (c.url, fehlt)
    }
}

// MARK: AppZustand

extension AppZustand {
    static let grundeinstellungSchluessel = "ls_grundeinstellung_suchmaske"

    /// Kap. 6.4: alle Textfelder leer, Auswahlfelder auf Vorgabe
    func maskeReset() { maske = Suchmaske([:]); maskeGeaendert = true; status = "Suchmaske zurückgesetzt" }

    /// Kap. 6.2: gespeicherte Suchmaske des Ordners neu laden (Änderungen verwerfen)
    func maskeLaden() {
        guard let db, let o = gewaehlterOrdner else { return }
        do { maske = Suchmaske(try db.suchmaske(ordner: o)); maskeGeaendert = false; status = "Suchmaske von \(aktuellerOrdner?.name ?? "") geladen" }
        catch { fehler = error.localizedDescription }
    }

    /// Kap. 6.6: aktuelle Maske als Benutzer-Grundeinstellung in der Datenbank (Tabelle system)
    func grundeinstellungSpeichern() {
        guard let db else { return }
        do {
            let d = try JSONEncoder().encode(maske.werte)
            try db.setzeSystemWert(Self.grundeinstellungSchluessel, String(decoding: d, as: UTF8.self))
            status = "Suchmaske als Grundeinstellung gespeichert"
        } catch { fehler = error.localizedDescription }
    }

    /// Kap. 6.5: Maske auf die Benutzer-Grundeinstellung setzen; ohne gespeicherte Grundeinstellung wie Reset
    func grundeinstellungLaden(stumm: Bool = false) {
        guard let db else { return }
        if let s = db.systemWert(Self.grundeinstellungSchluessel), let w = try? JSONDecoder().decode([String: String].self, from: Data(s.utf8)) {
            maske = Suchmaske(w); maskeGeaendert = !stumm; if !stumm { status = "Grundeinstellung der Suchmaske geladen" }
        } else if !stumm { maskeReset(); status = "Noch keine Grundeinstellung gespeichert, Suchmaske zurückgesetzt" }
    }

    /// Kap. 6.3
    func speichereMaske(unter ziel: Int64) {
        guard let db else { return }
        do {
            try db.speichereSuchmaske(ordner: ziel, maske.werte)
            if ziel == gewaehlterOrdner { maskeGeaendert = false }
            ordner = try db.ordner()
            status = "Suchmaske gespeichert in \(ordnerNamen[ziel] ?? "")"
        } catch { fehler = error.localizedDescription }
    }

    /// Kap. 4.1.12 und 6.28: aktuelle bzw. gespeicherte Suche auf der eBay-Webseite öffnen
    func sucheImBrowser(_ m: Suchmaske? = nil) {
        let (u, fehlt) = EbayWeb.adresse(m ?? maske)
        guard let u else { fehler = "Suchadresse konnte nicht gebildet werden"; return }
        NSWorkspace.shared.open(u)
        status = "Suche im Browser geöffnet" + (fehlt.isEmpty ? "" : "; auf der eBay-Webseite nicht übertragen: " + fehlt.joined(separator: ", "))
    }
    func gespeicherteSucheImBrowser(_ id: Int64? = nil) {
        guard let db, let o = id ?? gewaehlterOrdner else { return }
        guard let m = try? Suchmaske(db.suchmaske(ordner: o)), !m.leer else { status = "Ordner \(ordnerNamen[o] ?? "") hat keine gespeicherte eBay-Suchmaske"; return }
        sucheImBrowser(m)
    }

    /// Kap. 7.17: Treffer der letzten eBay-Suche wieder anzeigen
    func zeigeLetztesSuchergebnis() {
        guard let l = letztesSuchergebnis else { status = "In dieser Sitzung gab es noch keine eBay-Suche"; return }
        treffer = l.treffer; trefferDaten = l.daten; hinweise = l.hinweise; ausgeblendet = []
        markiereTreffer(); modus = .treffer; auswahl = []
        status = "Ergebnis der letzten eBay-Suche (\(l.zeit)): \(treffer.count) Treffer"
    }

    /// Kap. 6.26: Zahlen im Ordnerbaum neu berechnen
    func ordnerzahlenAktualisieren() {
        guard let db else { return }
        do { ordner = try db.ordner(); status = "Ordnerzahlen aktualisiert" } catch { fehler = error.localizedDescription }
    }

    /// Kap. 7.8: Bild der markierten Artikel nachladen (nur wenn es fehlt)
    func bildNachladen() async {
        let l = aktuelleListe.filter { auswahl.contains($0.nummer) }
        guard !l.isEmpty else { return }
        await fehlendeBilderNachladen(vorgabe: l)
    }

    /// Kap. 7.9: Beschreibung der markierten Artikel nachladen, wenn sie fehlt (auch bei beendeten, solange eBay sie noch liefert)
    func beschreibungNachladen() async {
        guard let db else { return }
        let markiert = aktuelleListe.filter { auswahl.contains($0.nummer) }
        let gespeichert = markiert.filter { !$0.ungespeichert }
        let ohne = (try? db.ohneBeschreibung(gespeichert.map(\.nummer))) ?? []
        let l = gespeichert.filter { ohne.contains($0.nummer) } + markiert.filter { $0.ungespeichert && trefferDetails[$0.nummer] == nil }
        if l.isEmpty { status = "Beschreibung nachladen: alle markierten Artikel haben schon eine Beschreibung"; return }
        await gleicheAb(nurLaufende: false, automatisch: false, vorgabe: l, beendeteZulassen: true, titel: "Beschreibung nachladen")
    }
}
