import SwiftUI
import AppKit
import SQLite3

// Artikelliste, Alle Artikel und Extras wie BayWotch (Menüs Bild 014, 017, 019, 021; Handbuch bw4doku.pdf Kap. 6.20 bis 6.27,
// 7.1, 7.4, 7.18, 7.19, 7.25, 8, 9, 10, 12.5.2). Umgesetzt 15.11.2026.

struct VerkaeuferAuftrag: Identifiable { let id = UUID(); let vorschlag: String }
struct GrosserAbgleich: Identifiable { let id = UUID(); let anzahl: Int; let titel: String; let start: () -> Void }

enum AbgleichArt {
    case ueberfaellig, unvollstaendig, angenommen, laufend
    var titel: String { [.ueberfaellig: "Überfällige abgleichen", .unvollstaendig: "Unvollständige abgleichen", .angenommen: "Angenommene Enden erneut prüfen",
                         .laufend: "Laufende abgleichen"][self]! }
}

struct TextsucheOptionen: Equatable {
    var ganzesWort = false
    var grossKlein = false
    var auchUntertitelNotiz = true
}

/// Artikelliste mit Kopieren über cmd-C (BayWotch "Artikelnummer kopieren", Strg+C, Kap. 7.25). cmd-A (Alle markieren)
/// beherrscht NSTableView von sich aus.
/// Artikel per Maus aus der Liste auf einen Ordner ziehen (Wunsch Nutzer 17.11.2026, wie BayWotch).
/// Die gezogenen Nummern merkt sich die Liste beim Start des Ziehens; der Ordner liest sie beim Loslassen.
@MainActor enum ArtikelZiehen { static var nummern: [String] = [] }

final class ListenTabelle: NSTableView {
    var kopieren: (() -> Void)?
    @objc func copy(_ sender: Any?) { kopieren?() }
    /// Rechtsklick auf eine Zeile (27.12.2026, ArtikelMenue.swift); auf leerer Fläche kein Menü
    var zeilenMenue: ((Int) -> NSMenu?)?
    private var letztesMenue: NSMenu?   // festhalten, bis die gewählte Aktion gelaufen ist
    override func menu(for event: NSEvent) -> NSMenu? {
        let z = row(at: convert(event.locationInWindow, from: nil))
        guard z >= 0 else { return nil }
        letztesMenue = zeilenMenue?(z)
        return letztesMenue
    }
}

extension Datenbank {
    /// Artikel zu einer im Programm festgelegten Bedingung (keine Benutzereingaben im SQL-Text)
    func artikel(wo: String, ordnerNamen: [Int64: String]) throws -> [Zeile] {
        var l: [Zeile] = []
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE \(wo) ORDER BY a.ends") { st in
            l.append(zeile(st, ordnerNamen: ordnerNamen))
        }
        return l
    }

    /// Überfällig (Handbuch Kap. 3.14, 4.2.2): laut Enddatum beendet, aber noch nicht als beendet abgeglichen.
    /// Unvollständig (Kap. 3.2, 3.13): nur Daten aus der Suchliste (completed_data = 0).
    /// ordnerIds nil = ganze Datenbank ohne "Gelöschte Objekte" und "Ignorieren".
    func artikelFuerAbgleich(_ art: AbgleichArt, ordnerIds: [Int64]?, ordnerNamen: [Int64: String]) throws -> [Zeile] {
        let bereich = ordnerIds.map { "a.ordner_id IN (\($0.map(String.init).joined(separator: ",")))" }
            ?? "a.ordner_id NOT IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))"
        let bedingung: String
        switch art {
        case .ueberfaellig: bedingung = "COALESCE(a.finished,0)=0 AND a.ends IS NOT NULL AND a.ends<>'' AND a.ends<'\(Datenbank.jetztText())'"
        case .unvollstaendig: bedingung = "COALESCE(a.completed_data,0)=0"
        case .angenommen: bedingung = "COALESCE(a.ende_angenommen,0)=1"
        // Laufend (15.11.2026, Wunsch Nutzer für die Preis- und Mengenhistorie): nicht beendet, nicht ungültig, Ende noch nicht vorbei
        case .laufend: bedingung = "COALESCE(a.finished,0)=0 AND COALESCE(a.invalid,0)=0 AND (a.ends IS NULL OR a.ends='' OR a.ends>='\(Datenbank.jetztText())')"
        }
        return try artikel(wo: "\(bereich) AND \(bedingung)", ordnerNamen: ordnerNamen)
    }

    /// "Neu gespeichert"-Flag umkehren (Kap. 7.4): je Artikel gesetzt, wenn es fehlt, gelöscht, wenn es da ist.
    func kehreNeuFlagUm(_ nummern: [String]) throws -> (an: Int, aus: Int) {
        var an = 0, aus = 0
        try transaktion {
            for n in nummern {
                var alt: Int64 = 0
                try abfrage("SELECT COALESCE(newly_saved,0) FROM artikel WHERE article_no=?", [.text(n)]) { st in alt = sqlite3_column_int64(st, 0) }
                try abfrage("UPDATE artikel SET newly_saved=? WHERE article_no=?", [.int(alt != 0 ? 0 : 1), .text(n)])
                if alt != 0 { aus += 1 } else { an += 1 }
            }
        }
        return (an, aus)
    }

    /// Flag zurücksetzen (Kap. 6.25, 6.27, 10). ordnerIds nil = ganze Datenbank.
    func neuFlagZuruecksetzen(ordnerIds: [Int64]?) throws -> Int {
        let bereich = ordnerIds.map { " AND ordner_id IN (\($0.map(String.init).joined(separator: ",")))" } ?? ""
        return try abfrage("UPDATE artikel SET newly_saved=0 WHERE newly_saved=1\(bereich)")
    }

    func ignorierteVerkaeuferListe() throws -> [String] {
        var l: [String] = []
        try abfrage("SELECT user_name FROM verkaeufer WHERE COALESCE(ignore_seller,0)<>0 AND user_name IS NOT NULL") { st in
            if let n = Datenbank.text(st, 0) { l.append(n) }
        }
        return l.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Verkäufer programmweit ignorieren oder wieder zulassen (verkaeufer.ignore_seller, Kap. 9). Unbekannte Namen werden
    /// als Verkäufer angelegt. Ergebnis: Zahl der geänderten Verkäufer.
    func setzeVerkaeuferIgnoriert(_ namen: [String], _ an: Bool) throws -> Int {
        var n = 0
        try transaktion {
            for name in namen {
                var ids: [Int64] = []
                try abfrage("SELECT id FROM verkaeufer WHERE user_name=? COLLATE NOCASE", [.text(name)]) { st in ids.append(sqlite3_column_int64(st, 0)) }
                if ids.isEmpty {
                    guard an else { continue }
                    ids = [try verkaeuferId(name, bewertung: nil)]
                }
                for id in ids {
                    n += try abfrage("UPDATE verkaeufer SET ignore_seller=?, update_date=? WHERE id=? AND COALESCE(ignore_seller,0)<>?",
                                     [.int(an ? 1 : 0), .text(Datenbank.jetzt), .int(id), .int(an ? 1 : 0)])
                }
            }
        }
        if n > 0 { ereignis("Verkäufer", "\(n) Verkäufer \(an ? "ignoriert" : "wieder zugelassen"): \(namen.joined(separator: ", "))") }
        return n
    }
}

extension AppZustand {
    /// Geöffneter Ordner, nach "Öffnen inklusive Unterordner" mit Unterordnern (Kap. 6.27)
    var aktuelleOrdnerIds: [Int64]? { gewaehlterOrdner.map { mitUnterordnern ? unterordner($0) : [$0] } }

    func alleMarkieren() {
        // Details bei Mehrfachauswahl (Prüfbericht Codex 22.11.2026 Abend): Die Details zeigen den zuletzt markierten Artikel.
        // War vorher einer markiert, bleibt er es; sonst der erste Artikel der Liste.
        let vorher = auswahl.count == 1 ? auswahl.first : zuletztMarkiert
        let liste = aktuelleListe.map(\.nummer)
        zuletztMarkiert = vorher.flatMap { liste.contains($0) ? $0 : nil } ?? liste.first
        auswahl = Set(liste)
        status = "\(auswahl.count) Artikel markiert"
    }

    /// Kap. 7.19: markierte Zeilen verschwinden nur aus der Ansicht; nicht verschoben, ignoriert oder gelöscht.
    func blendeAuswahlAus() {
        let nr = auswahl
        guard !nr.isEmpty else { return }
        ausgeblendet.formUnion(nr)
        artikel.removeAll { nr.contains($0.nummer) }; treffer.removeAll { nr.contains($0.nummer) }; lokal.removeAll { nr.contains($0.nummer) }
        auswahl = []
        status = "\(nr.count) Artikel ausgeblendet (nicht verschoben, nicht gelöscht). Wieder sichtbar nach der nächsten Suche oder beim Öffnen des Ordners."
    }

    /// Kap. 7.25: mehrere Nummern durch Kommas getrennt, in der Reihenfolge der Liste
    func kopiereNummern() {
        let reihe = angezeigteReihenfolge()
        let l = (reihe.isEmpty ? aktuelleListe.map(\.nummer) : reihe).filter { auswahl.contains($0) }
        guard !l.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(l.joined(separator: ","), forType: .string)
        status = l.count == 1 ? "Artikelnummer \(l[0]) kopiert" : "\(l.count) Artikelnummern kopiert (durch Kommas getrennt)"
    }

    func kehreNeuFlagUm() {
        guard let db else { return }
        let nr = aktuelleListe.filter { auswahl.contains($0.nummer) && !$0.ungespeichert }.map(\.nummer)
        guard !nr.isEmpty else { status = "Nur gespeicherte Artikel haben das Flag \"Neu gespeichert\""; return }
        do {
            let r = try db.kehreNeuFlagUm(nr)
            aktualisiereZeilen(nr)
            status = "\"Neu gespeichert\" umgekehrt: \(r.an) gesetzt, \(r.aus) gelöscht"
        } catch { fehler = error.localizedDescription }
    }

    func neuFlagZuruecksetzen(alle: Bool) {
        guard let db else { return }
        let ids = alle ? nil : aktuelleOrdnerIds
        if !alle && ids == nil { return }
        do {
            let n = try db.neuFlagZuruecksetzen(ordnerIds: ids)
            neuLaden()
            status = "\(n) Neu-gespeichert-Flags zurückgesetzt" + (alle ? " (ganze Datenbank)" : " (\(aktuellerOrdner?.name ?? "")\(mitUnterordnern ? " inklusive Unterordner" : ""))")
            db.ereignis("Flags", status)
        } catch { fehler = error.localizedDescription }
    }

    // MARK: Verkäufer ignorieren (Kap. 9)

    /// Dialog mit den Verkäufern der markierten Artikel als Vorschlag (wie BayWotch Bild 044)
    func verkaeuferIgnorieren() {
        let namen = Set(aktuelleListe.filter { auswahl.contains($0.nummer) }.map(\.verkaeufer).filter { !$0.isEmpty })
        verkaeuferAuftrag = VerkaeuferAuftrag(vorschlag: namen.sorted().joined(separator: ", "))
    }

    static func verkaeuferNamen(_ text: String) -> [String] {
        var gesehen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
            .filter { gesehen.insert($0.lowercased()).inserted }
    }

    @discardableResult
    func ignoriereVerkaeufer(_ text: String) -> Int {
        guard let db else { return 0 }
        let namen = AppZustand.verkaeuferNamen(text)
        guard !namen.isEmpty else { return 0 }
        do {
            let n = try db.setzeVerkaeuferIgnoriert(namen, true)
            // Wie bei der Suche (Kap. 9): nicht gespeicherte Treffer dieser Verkäufer verschwinden aus dem Suchergebnis.
            // Gespeicherte Artikel wandern erst beim nächsten Abgleich nach "Ignorieren".
            let klein = Set(namen.map { $0.lowercased() })
            let vorher = treffer.count
            treffer.removeAll { $0.ungespeichert && klein.contains($0.verkaeufer.lowercased()) }
            auswahl.subtract(auswahl.filter { nr in !aktuelleListe.contains { $0.nummer == nr } })
            status = "\(n) Verkäufer ignoriert" + (vorher > treffer.count ? ", \(vorher - treffer.count) nicht gespeicherte Treffer ausgeblendet" : "")
                + ". Gespeicherte Artikel kommen beim nächsten Abgleich nach \"Ignorieren\"."
            return n
        } catch { fehler = error.localizedDescription; return 0 }
    }

    func entferneIgnorierteVerkaeufer(_ namen: [String]) {
        guard let db, !namen.isEmpty else { return }
        do { let n = try db.setzeVerkaeuferIgnoriert(namen, false); status = "\(n) Verkäufer wieder zugelassen" }
        catch { fehler = error.localizedDescription }
    }

    // MARK: Abgleich für viele Artikel

    /// Überfällige oder unvollständige Artikel des geöffneten Ordners (alle = false) oder der ganzen Datenbank abgleichen.
    /// Einstellung "Einmal täglich beim Start alle laufenden Artikel abgleichen" (15.11.2026, Wunsch Nutzer für die Preis- und Mengenhistorie).
    /// Läuft höchstens einmal je Kalendertag (Europe/Berlin); der Tag wird beim Start gemerkt, auch wenn der Nutzer mit Stop abbricht.
    /// Nicht in Testinstanzen (Startargument -datenbank).
    static let schluesselTaeglich = "abgleich.taeglichLaufende", schluesselTaeglichZuletzt = "abgleich.taeglichZuletzt"
    static func heuteText() -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
    }
    func taeglicherAbgleichLaufende() async {
        let ud = UserDefaults.standard
        // Prüflauf: -taeglichtest erlaubt den Lauf in einer Testinstanz und merkt den Tag nicht (Einstellungen des Nutzers bleiben unberührt)
        let test = CommandLine.arguments.contains("-taeglichtest") && Pfade.testErlaubt
        guard ud.bool(forKey: AppZustand.schluesselTaeglich), !CommandLine.arguments.contains("-datenbank") || test, db != nil else { return }
        let heute = AppZustand.heuteText()
        guard ud.string(forKey: AppZustand.schluesselTaeglichZuletzt) != heute else { return }
        try? await Task.sleep(nanoseconds: 5_000_000_000)   // erst das Fenster und den Startordner aufbauen
        var warten = 0
        while laeuft && warten < 600 { try? await Task.sleep(nanoseconds: 1_000_000_000); warten += 1 }   // anderen Abgleich abwarten (höchstens 10 Minuten)
        guard !laeuft else { db?.ereignis("Warnung", "Täglicher Abgleich der laufenden Artikel nicht gestartet: ein anderer Vorgang lief noch"); return }
        if !test { ud.set(heute, forKey: AppZustand.schluesselTaeglichZuletzt) }
        db?.ereignis("Info", "Täglicher Abgleich aller laufenden Artikel gestartet (Einstellung)")
        await abgleichNach(.laufend, alle: true, bestaetigt: true)
    }

    func abgleichNach(_ art: AbgleichArt, alle: Bool, bestaetigt: Bool = false) async {
        guard let db, !laeuft else { return }
        let ids = alle ? nil : aktuelleOrdnerIds
        if !alle && ids == nil { status = "Bitte zuerst einen Ordner öffnen"; return }
        do {
            let l = try db.artikelFuerAbgleich(art, ordnerIds: ids, ordnerNamen: ordnerNamen)
            let titel = art.titel + (alle ? " (alle)" : "")
            if l.isEmpty { status = "\(titel): keine Artikel"; return }
            // Unvollständige auch dann abgleichen, wenn sie schon beendet sind: eBay liefert beendete Angebote noch bis zu 90 Tage (Kap. 3.14)
            await gleicheAb(nurLaufende: false, automatisch: false, vorgabe: l, beendeteZulassen: art != .ueberfaellig, bestaetigt: bestaetigt, titel: titel)
        } catch { fehler = error.localizedDescription }
    }

    /// Kap. 10: alle fehlenden Bilder, ganze Datenbank ohne "Gelöschte Objekte" und "Ignorieren"
    func alleFehlendenBilder() async {
        guard !laeuft else { return }
        do {
            let l = try fehlendeBilderZeilen(ordnerIds: nil)
            if l.isEmpty { status = "Keine fehlenden Bilder"; return }
            await fehlendeBilderNachladen(vorgabe: l)
        } catch { fehler = error.localizedDescription }
    }

    /// Artikel mit Bildadresse, deren Bild fehlt. ordnerIds nil = ganze Datenbank ohne "Gelöschte Objekte" und "Ignorieren".
    /// Erst nur die Nummern lesen und gegen die vorhandenen Bilder prüfen (über 35.000 Artikel mit Bildadresse);
    /// volle Zeilen nur für die fehlenden laden. Vorher hing die Oberfläche beim ersten Test (15.11.2026) spürbar.
    func fehlendeBilderNummern(ordnerIds: [Int64]?) throws -> [String] {
        guard let db else { return [] }
        status = "Fehlende Bilder suchen …"
        let bereich = ordnerIds.map { "ordner_id IN (\($0.map(String.init).joined(separator: ",")))" }
            ?? "ordner_id NOT IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))"
        var fehlend: [String] = []
        try db.abfrage("SELECT article_no FROM artikel WHERE pic_url LIKE 'http%' AND \(bereich)") { st in
            if let n = Datenbank.text(st, 0), !bilder.vorhanden(n) { fehlend.append(n) }
        }
        return fehlend
    }
    func fehlendeBilderZeilen(ordnerIds: [Int64]?) throws -> [Zeile] {
        guard let db else { return [] }
        let fehlend = try fehlendeBilderNummern(ordnerIds: ordnerIds)
        var l: [Zeile] = []
        for teil in stride(from: 0, to: fehlend.count, by: 500) {
            l += try db.artikel(nummern: Array(fehlend[teil..<min(teil + 500, fehlend.count)]), ordnerNamen: ordnerNamen)
        }
        return l
    }

    // MARK: Textsuche (Kap. 7.18)

    func passt(_ a: Zeile, _ begriff: String, _ o: TextsucheOptionen) -> Bool {
        let felder = [a.titel] + (o.auchUntertitelNotiz ? [a.untertitel ?? "", a.notiz ?? ""] : [])
        if o.ganzesWort {
            let muster = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: begriff) + "(?![\\p{L}\\p{N}])"
            guard let r = try? NSRegularExpression(pattern: muster, options: o.grossKlein ? [] : [.caseInsensitive]) else { return false }
            return felder.contains { r.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        }
        return felder.contains { $0.range(of: begriff, options: o.grossKlein ? [] : [.caseInsensitive]) != nil }
    }

    /// Nächsten passenden Artikel nach der aktuellen Markierung suchen (in der angezeigten Sortierung, am Ende wieder von oben)
    func textsucheWeiter() {
        let b = textsucheBegriff.trimmingCharacters(in: .whitespaces)
        guard !b.isEmpty else { return }
        let nachNummer = Dictionary(aktuelleListe.map { ($0.nummer, $0) }, uniquingKeysWith: { a, _ in a })
        var reihe = angezeigteReihenfolge().filter { nachNummer[$0] != nil }
        if reihe.isEmpty { reihe = aktuelleListe.map(\.nummer) }
        guard !reihe.isEmpty else { return }
        let start = (reihe.lastIndex { auswahl.contains($0) } ?? -1) + 1
        for k in 0..<reihe.count {
            let nr = reihe[(start + k) % reihe.count]
            if let a = nachNummer[nr], passt(a, b, textsucheOptionen) {
                auswahl = [nr]; rollenZu = nr
                status = "Textsuche \"\(b)\": \(a.titel.prefix(80))" + ((start + k) >= reihe.count ? " (wieder von oben)" : "")
                return
            }
        }
        status = "Textsuche \"\(b)\": nicht gefunden"
    }

    // MARK: Aufgaben-Stapel (Kap. 8)

    /// bereich: 0 komplette Datenbank, 1 aktueller Ordner, 2 aktueller Ordner mit Unterordnern
    /// Reihenfolge: Flags, neue Artikel, überfällige, laufende, unvollständige, fehlende Bilder (laufende und Bilder seit 20.11.2026,
    /// Wunsch Nutzer: alle Abgleiche in einem Lauf). Überfällige und laufende überschneiden sich nicht (Ende vorbei bzw. noch nicht).
    func fuehreAufgabenAus(flags: Bool, neue: Bool, ueberfaellig: Bool, laufend: Bool = false, unvollstaendig: Bool, bilderNachladen: Bool = false,
                           nichtVerkaufte: Bool = false, bereich: Int) async {
        guard let db, !laeuft else { return }
        let ids: [Int64]? = bereich == 0 ? nil : gewaehlterOrdner.map { bereich == 2 ? unterordner($0) : [$0] }
        if bereich != 0 && ids == nil { fehler = "Für die Auswahl \"aktueller Ordner\" bitte zuerst einen Ordner wählen"; return }
        stapelAbbruch = false
        var bericht: [String] = []
        let beginn = Date()
        if flags {
            do { bericht.append("\(try db.neuFlagZuruecksetzen(ordnerIds: ids)) Flags zurückgesetzt"); neuLaden() }
            catch { fehler = error.localizedDescription; return }
        }
        if neue && !stapelAbbruch { await neueArtikelAlleAktivierten(nurIn: ids.map(Set.init)); bericht.append(status) }
        for (an, art) in [(ueberfaellig, AbgleichArt.ueberfaellig), (laufend, .laufend), (unvollstaendig, .unvollstaendig)] where an && !stapelAbbruch {
            do {
                let l = try db.artikelFuerAbgleich(art, ordnerIds: ids, ordnerNamen: ordnerNamen)
                if l.isEmpty { bericht.append("\(art.titel): keine Artikel"); continue }
                // Der Stapel wurde ausdrücklich gestartet; keine zweite Rückfrage bei mehr als 500 Artikeln
                await gleicheAb(nurLaufende: false, automatisch: false, vorgabe: l, beendeteZulassen: art == .unvollstaendig, bestaetigt: true, titel: art.titel)
                bericht.append(status)
            } catch { fehler = error.localizedDescription; break }
        }
        if bilderNachladen && !stapelAbbruch && !abbruch {
            do {
                let l = try fehlendeBilderZeilen(ordnerIds: ids)
                if l.isEmpty { bericht.append("Fehlende Bilder: keine") }
                else { await fehlendeBilderNachladen(vorgabe: l); bericht.append(status) }
            } catch { fehler = error.localizedDescription }
        }
        // Zuletzt, nach den Abgleichen (Status dann aktuell): beendete, nicht verkaufte nach Gelöschte Objekte (20.11.2026)
        if nichtVerkaufte && !stapelAbbruch && !abbruch {
            do {
                let n = try db.verschiebeNichtVerkaufte(ausgenommen: aufraeumGeschuetzt, nurIn: ids, ordnerNamen: ordnerNamen)
                bericht.append("\(n) beendete, nicht verkaufte nach Gelöschte Objekte"); auswahl = []; neuLaden()
            } catch { fehler = error.localizedDescription }
        }
        let dauer = String(format: "%.0f", Date().timeIntervalSince(beginn))
        status = "Aufgaben\(stapelAbbruch ? " angehalten" : " fertig") (\(dauer) s): " + bericht.joined(separator: " | ")
        db.ereignis("Aufgaben", status)
        stapelAbbruch = false
    }
}

// MARK: Dialoge

/// Wie BayWotch "Verkäufer ignorieren" (Bild 044)
struct VerkaeuferDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) private var schliessen
    let auftrag: VerkaeuferAuftrag
    @State private var text = ""
    @State private var liste: [String] = []
    @State private var markiert = Set<String>()
    @FocusState private var fokus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Verkäufer ignorieren").font(.headline)
            Text("Gib hier die unerwünschten Verkäufernamen ein und klicke \"Hinzufügen\", um die Verkäufer zu ignorieren. Mehrere Namen werden mit Komma oder Leerzeichen getrennt.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                TextEditor(text: $text).font(.body).focused($fokus).frame(height: 54).eingabeFlaeche(fokus: fokus)
                Button("Hinzufügen") { z.ignoriereVerkaeufer(text); text = ""; laden() }
                    .frame(width: 120).disabled(AppZustand.verkaeuferNamen(text).isEmpty)
            }
            Text("Ignorierte Verkäufer: \(liste.count)").font(.callout)
            HStack(alignment: .top) {
                List(liste, id: \.self, selection: $markiert) { Text($0) }
                    .frame(minHeight: 220).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                VStack(spacing: 8) {
                    Button("Entfernen") { z.entferneIgnorierteVerkaeufer(Array(markiert)); markiert = []; laden() }.disabled(markiert.isEmpty)
                    Spacer().frame(height: 30)
                    Button("Alle markieren") { markiert = Set(liste) }.disabled(liste.isEmpty)
                    Button("Exportieren …") { exportieren() }.disabled(liste.isEmpty)
                    Spacer()
                    Button("Schließen") { schliessen() }.keyboardShortcut(.cancelAction)
                }.frame(width: 120).buttonStyle(.bordered)
            }
            Text("Treffer dieser Verkäufer erscheinen nicht mehr in der eBay-Suche. Gespeicherte Artikel kommen beim nächsten Abgleich in den Ordner \"Ignorieren\".")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 520)
        .onAppear { text = auftrag.vorschlag; laden() }
    }

    private func laden() { liste = (try? z.db?.ignorierteVerkaeuferListe()) ?? [] }

    /// Kap. 9: Textdatei mit einem Verkäufernamen pro Zeile
    private func exportieren() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Ignorierte_Verkaeufer.txt"
        p.allowedContentTypes = [.plainText]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try (liste.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8); z.status = "\(liste.count) Verkäufer exportiert: \(url.lastPathComponent)" }
        catch { z.fehler = error.localizedDescription }
    }
}

/// Wie BayWotch "Textsuche" (Kap. 7.18): Volltext in den Zeilen der Artikelliste
struct TextsucheDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) private var schliessen
    @FocusState private var fokus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Textsuche in der Artikelliste").font(.headline)
            TextField("Suchtext", text: $z.textsucheBegriff).textFieldStyle(.roundedBorder).focused($fokus).frame(width: 340)
                .onSubmit { z.textsucheWeiter() }
            Toggle("Nur ganzes Wort suchen", isOn: $z.textsucheOptionen.ganzesWort)
            Toggle("Groß-/Kleinschreibung beachten", isOn: $z.textsucheOptionen.grossKlein)
            Toggle("Auch in Untertitel und Notiz suchen", isOn: $z.textsucheOptionen.auchUntertitelNotiz)
            HStack {
                Text(z.status.hasPrefix("Textsuche") ? z.status : "").font(.caption).foregroundColor(.secondary).lineLimit(2)
                Spacer()
                Button("Schließen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Weitersuchen") { z.textsucheWeiter() }.keyboardShortcut(.defaultAction).disabled(z.textsucheBegriff.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .toggleStyle(.checkbox).padding(16).frame(width: 420)
        .onAppear { fokus = true }
    }
}

/// Wie BayWotch "Aufgaben ausführen" (Bild 061, Kap. 8): angehakte Aufgaben laufen nach "Start" der Reihe nach
struct AufgabenDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) private var schliessen
    @AppStorage("aufgaben.flags") private var flags = true
    @AppStorage("aufgaben.neue") private var neue = true
    @AppStorage("aufgaben.ueberfaellig") private var ueberfaellig = true
    @AppStorage("aufgaben.unvollstaendig") private var unvollstaendig = true
    @AppStorage("aufgaben.laufend") private var laufend = true
    @AppStorage("aufgaben.bilder") private var bilderNachladen = true
    @AppStorage("aufgaben.nichtVerkaufte") private var nichtVerkaufte = false
    @AppStorage("aufgaben.bereich") private var bereich = 0
    @State private var zahlen: (flags: Int, aktiv: Int, ueber: Int, unvoll: Int, lauf: Int, bilder: Int, nv: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(z.aufgabenVorgabe == nil ? "Mehrere Aufgaben ausführen" : "Alles abgleichen").font(.headline)
            Text("Die angehakten Aufgaben laufen nach \"Start\" nacheinander in dieser Reihenfolge. Stop in der Statusleiste hält an.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Toggle("\"Neu gespeichert\"-Flag zurücksetzen" + anzahl(zahlen?.flags), isOn: $flags)
                Toggle("Neue Artikel in aktivierten Ordnern hinzufügen" + (zahlen.map { " (\($0.aktiv) aktivierte Ordner mit eBay-Suche)" } ?? ""), isOn: $neue)
                Toggle("Überfällige Artikel abgleichen" + anzahl(zahlen?.ueber), isOn: $ueberfaellig)
                Toggle("Laufende Artikel abgleichen" + anzahl(zahlen?.lauf), isOn: $laufend)
                Toggle("Unvollständige Artikel abgleichen" + anzahl(zahlen?.unvoll), isOn: $unvollstaendig)
                Toggle("Fehlende Bilder nachladen" + anzahl(zahlen?.bilder), isOn: $bilderNachladen)
                Toggle("Beendete, nicht verkaufte Artikel nach Gelöschte Objekte verschieben" + anzahl(zahlen?.nv), isOn: $nichtVerkaufte)
                    .help("Zuletzt, nach den Abgleichen. Ausgenommen: Ordner mit \"Beim Aufräumen nicht anfassen\" samt Unterordnern und Artikel mit nur angenommenem Ende. Die Zahl ist der Stand vor den Abgleichen.")
            }.padding(.leading, 4)
            Divider()
            Text("Auswahl").font(.subheadline.bold())
            Picker("", selection: $bereich) {
                Text("Komplette Datenbank (ohne Gelöschte Objekte und Ignorieren)").tag(0)
                Text("Aktueller Ordner" + (z.aktuellerOrdner.map { ": \($0.name)" } ?? " (keiner gewählt)")).tag(1)
                Text("Aktueller Ordner mit Unterordnern").tag(2)
            }.pickerStyle(.radioGroup).labelsHidden()
            Text("Jeder abzugleichende Artikel ist ein eBay-Abruf. eBay-Abrufe heute bisher: \(z.apiHeute).")
                .font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Start") {
                    let (a, b, c, d, e, f, g, h) = (flags, neue, ueberfaellig, unvollstaendig, bereich, laufend, bilderNachladen, nichtVerkaufte)
                    schliessen()
                    Task { await z.fuehreAufgabenAus(flags: a, neue: b, ueberfaellig: c, laufend: f, unvollstaendig: d, bilderNachladen: g, nichtVerkaufte: h, bereich: e) }
                }.keyboardShortcut(.defaultAction)
                    .disabled(!(flags || neue || ueberfaellig || laufend || unvollstaendig || bilderNachladen || nichtVerkaufte) || (bereich != 0 && z.gewaehlterOrdner == nil))
            }
        }
        .toggleStyle(.checkbox).padding(16).frame(width: 520)
        .onAppear {
            // "Alles abgleichen …": die vier Abgleiche angehakt, Flags und neue Artikel nicht, Bereich aus dem Menü
            if let v = z.aufgabenVorgabe { flags = false; neue = false; ueberfaellig = true; laufend = true; unvollstaendig = true; bilderNachladen = true; nichtVerkaufte = false; bereich = v }
            zaehlen()
        }
        .onChange(of: bereich) { _ in zaehlen() }
    }

    private func anzahl(_ n: Int?) -> String { n.map { " (\($0) Artikel)" } ?? "" }

    private func zaehlen() {
        guard let db = z.db else { return }
        let ids: [Int64]? = bereich == 0 ? nil : z.gewaehlterOrdner.map { bereich == 2 ? z.unterordner($0) : [$0] }
        if bereich != 0 && ids == nil { zahlen = nil; return }
        let menge = ids.map(Set.init)
        var f = 0
        _ = try? db.abfrage("SELECT COUNT(*) FROM artikel WHERE newly_saved=1" + (ids.map { " AND ordner_id IN (\($0.map(String.init).joined(separator: ",")))" } ?? "")) { st in f = Int(sqlite3_column_int64(st, 0)) }
        let aktiv = z.ordner.filter { $0.aktiviert && !$0.istSystem && $0.hatSuche && (menge?.contains($0.id) ?? true) }.count
        let u = (try? db.artikelFuerAbgleich(.ueberfaellig, ordnerIds: ids, ordnerNamen: [:]).count) ?? 0
        let v = (try? db.artikelFuerAbgleich(.unvollstaendig, ordnerIds: ids, ordnerNamen: [:]).count) ?? 0
        let l = (try? db.artikelFuerAbgleich(.laufend, ordnerIds: ids, ordnerNamen: [:]).count) ?? 0
        let b = (try? z.fehlendeBilderNummern(ordnerIds: ids).count) ?? 0
        let nv = (try? db.nichtVerkaufteVorschau(ausgenommen: z.aufraeumGeschuetzt, nurIn: ids).jeOrdner.reduce(0) { $0 + $1.1 }) ?? 0
        z.status = ""
        zahlen = (f, aktiv, u, v, l, b, nv)
    }
}
