import AppKit
import SwiftUI

/// Kategorie-Auswahl wie BayWotch (Bilder 246, 247 vom 14.11.2026): Baum je eBay Seite aus der Tabelle kategorie,
/// Kategorie-ID anzeigen, Suche nach ID oder Text (F3 = weitersuchen), letzte Aktualisierung, Aktualisieren über die
/// eBay Taxonomy API (getCategoryTree), OK, Reset, Abbrechen.
struct KatKnoten {
    let id: Int64, eltern: Int64, name: String
    var kinder: [Int64] = []
}

enum KatSeiten {
    /// eBay Seite (Site-ID) und Marktplatz der Taxonomy API
    static let liste: [(Int64, String, String)] = [
        (77, "Deutschland [ebay.de]", "EBAY_DE"), (16, "Österreich [ebay.at]", "EBAY_AT"), (193, "Schweiz [ebay.ch]", "EBAY_CH"),
        (3, "Großbritannien [ebay.co.uk]", "EBAY_GB"), (0, "USA [ebay.com]", "EBAY_US"), (2, "Kanada [ebay.ca]", "EBAY_CA"),
        (15, "Australien [ebay.com.au]", "EBAY_AU"), (71, "Frankreich [ebay.fr]", "EBAY_FR"), (101, "Italien [ebay.it]", "EBAY_IT"),
        (186, "Spanien [ebay.es]", "EBAY_ES"), (146, "Niederlande [ebay.nl]", "EBAY_NL"), (23, "Belgien [ebay.be]", "EBAY_BE"),
        (205, "Irland [ebay.ie]", "EBAY_IE"), (212, "Polen [ebay.pl]", "EBAY_PL")]
    static func name(_ s: Int64) -> String { liste.first { $0.0 == s }?.1 ?? "Seite \(s)" }
    static func markt(_ s: Int64) -> String? { liste.first { $0.0 == s }?.2 }
}

extension Datenbank {
    func kategorieKnoten(seite: Int64) throws -> [Int64: KatKnoten] {
        var d: [Int64: KatKnoten] = [:]
        try abfrage("SELECT cat_id, COALESCE(cat_parent,-1), COALESCE(cat_desc,'') FROM kategorie WHERE cat_site_id=?", [.int(seite)]) { st in
            let id = Datenbank.zahl(st, 0) ?? 0
            d[id] = KatKnoten(id: id, eltern: Datenbank.zahl(st, 1) ?? -1, name: Datenbank.text(st, 2) ?? "")
        }
        for k in d.values where k.id != k.eltern { d[k.eltern]?.kinder.append(k.id) }
        let namen = d.mapValues(\.name)
        for k in Array(d.keys) { d[k]?.kinder.sort { (namen[$0] ?? "").localizedStandardCompare(namen[$1] ?? "") == .orderedAscending } }
        return d
    }

    /// "Letzte Aktualisierung" aus system.cat_ver_<Seite> ("Version,yyyyMMddHHmmss", von BayWotch geschrieben)
    func kategorieStand(seite: Int64) -> String? {
        var w: String?
        try? abfrage("SELECT value_text FROM system WHERE key_text=?", [.text("cat_ver_\(seite)")]) { st in w = Datenbank.text(st, 0) }
        guard let t = w?.split(separator: ",").last, t.count == 14 else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyyMMddHHmmss"
        guard let d = f.date(from: String(t)) else { return nil }
        return StatZeit.zeit.string(from: d)
    }

    /// Versionsnummer des gespeicherten Kategoriebaums (erster Teil von system.cat_ver_<Seite>)
    func kategorieVersion(seite: Int64) -> String? {
        var w: String?
        try? abfrage("SELECT value_text FROM system WHERE key_text=?", [.text("cat_ver_\(seite)")]) { st in w = Datenbank.text(st, 0) }
        return w?.split(separator: ",").first.map(String.init)
    }

    /// Gespeicherte Suchmasken (eBay Suche "cat" und Lokale Suche "ls_lokal"), deren Kategorie im Kategoriebaum fehlt.
    /// Geprüft wird nur gegen eBay Seiten, deren Baum geladen ist. Ergebnis: Ordner, Kategorie, Maske.
    func kategorieMaskenFehler() throws -> [(Int64, String, String)] {
        var geladen = Set<Int64>(), vorhanden = Set<String>()
        try abfrage("SELECT cat_site_id, cat_id FROM kategorie") { st in
            let s = Datenbank.zahl(st, 0) ?? 0; geladen.insert(s); vorhanden.insert("\(s)#\(Datenbank.zahl(st, 1) ?? 0)")
        }
        var r: [(Int64, String, String)] = []
        try abfrage("SELECT folder_id, filter_name, filter_value FROM suchmaske WHERE filter_name IN ('cat','ls_lokal') ORDER BY folder_id") { st in
            let o = Datenbank.zahl(st, 0) ?? 0, n = Datenbank.text(st, 1) ?? "", w = Datenbank.text(st, 2) ?? ""
            var id = "", seite: Int64 = 77
            if n == "cat" {
                let t = w.split(separator: ","); id = t.first.map(String.init) ?? ""; seite = t.count > 1 ? Int64(t[1]) ?? 77 : 77
            } else if let j = (try? JSONSerialization.jsonObject(with: Data(w.utf8))) as? [String: Any] {
                id = ((j["kategorie"] as? String) ?? "").filter(\.isNumber)
            }
            guard let k = Int64(id), k > 0, geladen.contains(seite), !vorhanden.contains("\(seite)#\(k)") else { return }
            r.append((o, id, n == "cat" ? "eBay Suche" : "Lokale Suche"))
        }
        return r
    }

    /// Ersetzt die Kategorien einer eBay Seite (Spalten wie BayWotch tblCategory: Ebene, Pfad, Nested-Set-Nummern).
    func ersetzeKategorien(seite: Int64, version: String, wurzelName: String, knoten: [(Int64, Int64, String)]) throws {
        var kinder: [Int64: [(Int64, String)]] = [:]
        for (id, eltern, name) in knoten { kinder[eltern, default: []].append((id, name)) }
        var maxId: Int64 = 0
        try abfrage("SELECT COALESCE(MAX(id),0) FROM kategorie") { st in maxId = Datenbank.zahl(st, 0) ?? 0 }
        try transaktion {
            try abfrage("DELETE FROM kategorie WHERE cat_site_id=?", [.int(seite)])
            var nr = 0
            var naechsteId = maxId
            func schreibe(_ id: Int64, _ eltern: Int64, _ name: String, _ ebene: Int, _ pfad: [String]) throws {
                nr += 1; let links = nr
                let k = kinder[id] ?? []
                // Nested-Set: rechte Nummer erst nach den Kindern bekannt, daher erst Kinder schreiben und dann diesen Knoten
                var unter: [() throws -> Void] = []
                for (cid, cname) in k { unter.append { try schreibe(cid, id, cname, ebene + 1, id == 0 ? [] : pfad + [name]) } }
                for u in unter { try u() }
                nr += 1
                naechsteId += 1
                try abfrage("""
                    INSERT INTO kategorie (id, cat_id, cat_parent, cat_desc, cat_level, cat_site_id, cat_nest_l, cat_nest_r, cat_has_child, cat_path)
                    VALUES (?,?,?,?,?,?,?,?,?,?)
                    """, [.int(naechsteId), .int(id), .int(eltern), .text(name), .int(Int64(ebene)), .int(seite), .int(Int64(links)), .int(Int64(nr)),
                          .int(k.isEmpty ? 0 : 1), .text(pfad.joined(separator: "|"))])
            }
            try schreibe(0, -1, wurzelName, 0, [])
            let stempel: String = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyyMMddHHmmss"; return f.string(from: Date()) }()
            try abfrage("DELETE FROM system WHERE key_text=?", [.text("cat_ver_\(seite)")])
            try abfrage("INSERT INTO system (key_text, value_text) VALUES (?,?)", [.text("cat_ver_\(seite)"), .text(version + "," + stempel)])
        }
    }
}

extension EbayClient {
    /// Nur die Versionsnummer des aktuellen Kategoriebaums (ein kleiner Abruf, für die wöchentliche Prüfung)
    func kategorieVersion(markt: String) async throws -> String {
        let (c, j) = try await rohHolen(URL(string: "https://api.ebay.com/commerce/taxonomy/v1/get_default_category_tree_id?marketplace_id=\(markt)")!, aufruf: "taxonomy_tree_id")
        guard c == 200, let v = j["categoryTreeVersion"] as? String else { throw Datenbank.Fehler("Version des Kategoriebaums nicht erhalten (HTTP \(c))") }
        return v
    }

    /// Kategoriebaum eines Marktplatzes über die Taxonomy API (getDefaultCategoryTreeId und getCategoryTree).
    /// Liefert Version und Knoten (Kategorie-ID, Eltern-ID, Name); die oberste Ebene hängt an 0.
    func kategorieBaum(markt: String) async throws -> (String, [(Int64, Int64, String)]) {
        let (c1, j1) = try await rohHolen(URL(string: "https://api.ebay.com/commerce/taxonomy/v1/get_default_category_tree_id?marketplace_id=\(markt)")!, aufruf: "taxonomy_tree_id")
        guard c1 == 200, let baum = j1["categoryTreeId"] as? String else { throw Datenbank.Fehler("Kategoriebaum-ID nicht erhalten (HTTP \(c1))") }
        let (c2, j2) = try await rohHolen(URL(string: "https://api.ebay.com/commerce/taxonomy/v1/category_tree/\(baum)")!, aufruf: "taxonomy_category_tree")
        guard c2 == 200, let wurzel = j2["rootCategoryNode"] as? [String: Any] else { throw Datenbank.Fehler("Kategoriebaum nicht erhalten (HTTP \(c2))") }
        var r: [(Int64, Int64, String)] = []
        func lauf(_ n: [String: Any], eltern: Int64) {
            for k in (n["childCategoryTreeNodes"] as? [[String: Any]]) ?? [] {
                let cat = k["category"] as? [String: Any] ?? [:]
                guard let id = Int64(cat["categoryId"] as? String ?? "") else { continue }
                r.append((id, eltern, cat["categoryName"] as? String ?? ""))
                lauf(k, eltern: id)
            }
        }
        lauf(wurzel, eltern: 0)
        return ((j2["categoryTreeVersion"] as? String) ?? "", r)
    }
}

struct KategorieDialog: View {
    @EnvironmentObject var z: AppZustand
    @Binding var kategorie: String
    @Binding var offen: Bool
    @State private var seite: Int64 = 77
    @State private var knoten: [Int64: KatKnoten] = [:]
    @State private var offenSet: Set<Int64> = [0]
    @State private var auswahl: Int64 = 0
    @State private var zeigeId = true
    @State private var suchtext = ""
    @State private var meldung = ""
    @State private var stand: String?
    @State private var laedt = false
    @State private var springe: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Bitte wähle die gewünschte Kategorie aus:"); Spacer(); Text("Anzahl Kategorien: \(EUR.n(knoten.count))") }
            HStack {
                Text("eBay Seite:")
                Picker("", selection: $seite) { ForEach(KatSeiten.liste, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden().frame(width: 240)
                Spacer()
                Toggle("Kategorie-ID anzeigen", isOn: $zeigeId).toggleStyle(.checkbox)
            }
            Text(pfadText(auswahl)).font(.callout).lineLimit(1).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 2).background(Color.secondary.opacity(0.18))
            ScrollViewReader { sv in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if knoten.isEmpty {
                            Text("Kategoriestruktur nicht geladen. Mit \"Aktualisieren\" von eBay laden.").foregroundColor(.secondary).padding(8)
                        }
                        ForEach(sichtbar(), id: \.0) { id, ebene in zeile(id, ebene) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: springe) { _, ziel in if let ziel { sv.scrollTo(ziel, anchor: .center); springe = nil } }
            }
            .frame(height: 340)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.4)))
            HStack {
                Text("Kategorie-ID oder Suchtext:").fixedSize()
                TextField("", text: $suchtext).frame(width: 200).onSubmit { suche() }
                Button { suche() } label: { Label("Suche (F3)", systemImage: "magnifyingglass") }
                    .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF3FunctionKey)!)), modifiers: [])
                    .help("Nächste Kategorie mit dieser ID oder diesem Text suchen")
            }
            if !meldung.isEmpty { Text(meldung).font(.caption).foregroundColor(.secondary) }
            Text("Letzte Aktualisierung: " + (stand ?? "nicht bekannt")).font(.callout)
            HStack {
                Button { Task { await aktualisieren() } } label: { Label(laedt ? "Lädt…" : "Aktualisieren", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(laedt).help("Kategoriebaum dieser eBay Seite neu von eBay laden")
                Spacer()
                Button("OK") { uebernehmen() }.keyboardShortcut(.defaultAction).frame(width: 90)
                Button("Reset") { waehle(0) }.help("Auswahl auf \"Alle\" zurücksetzen")
                Button("Abbrechen") { offen = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding().frame(width: 560)
        .onAppear { laden(); if let k = Int64(kategorie.filter(\.isNumber)), k > 0 { waehle(k) } }
        .onChange(of: seite) { _, _ in laden(); waehle(0) }
    }

    func zeile(_ id: Int64, _ ebene: Int) -> some View {
        let k = knoten[id]
        let hatKinder = !(k?.kinder.isEmpty ?? true)
        return HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(ebene) * 16, height: 1)
            Button { if offenSet.contains(id) { offenSet.remove(id) } else { offenSet.insert(id) } } label: {
                Image(systemName: offenSet.contains(id) ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 12)
            }.buttonStyle(.plain).opacity(hatKinder ? 1 : 0).disabled(!hatKinder)
                .help(offenSet.contains(id) ? "Zuklappen" : "Aufklappen")
            Button { waehle(id, scrollen: false) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder").foregroundColor(Color(red: 0.85, green: 0.65, blue: 0.2))
                    Text((k?.name ?? "") + (zeigeId ? " (#\(id))" : "")).lineLimit(1)
                }
                .padding(.horizontal, 3).padding(.vertical, 1)
                .background(auswahl == id ? Color.accentColor.opacity(0.35) : Color.clear)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { waehle(id, scrollen: false); uebernehmen() })
        }.font(.callout).id(id)
    }

    /// Sichtbare Zeilen: Baum ab "Alle", nur aufgeklappte Äste
    func sichtbar() -> [(Int64, Int)] {
        var r: [(Int64, Int)] = []
        func lauf(_ id: Int64, _ e: Int) {
            guard knoten[id] != nil else { return }
            r.append((id, e))
            if offenSet.contains(id) { for c in knoten[id]!.kinder { lauf(c, e + 1) } }
        }
        lauf(0, 0)
        return r
    }

    func pfadText(_ id: Int64) -> String {
        var teile: [String] = []; var x: Int64? = id
        while let i = x, let k = knoten[i] { teile.insert(k.name + (zeigeId ? " (#\(i))" : ""), at: 0); x = k.eltern >= 0 && k.eltern != i ? k.eltern : nil }
        return teile.isEmpty ? "Alle" : teile.joined(separator: " / ")
    }

    func laden() {
        knoten = (try? z.db?.kategorieKnoten(seite: seite)) ?? [:]
        stand = z.db?.kategorieStand(seite: seite)
        offenSet = [0]
    }

    func waehle(_ id: Int64, scrollen: Bool = true) {
        guard knoten[id] != nil else { meldung = "Kategorie \(id) auf dieser eBay Seite nicht vorhanden"; return }
        auswahl = id; meldung = ""
        var x = knoten[id]?.eltern
        while let e = x, e >= 0, knoten[e] != nil { offenSet.insert(e); x = knoten[e]?.eltern }
        if scrollen { springe = id }
    }

    /// Suche ab der aktuellen Auswahl in Baumreihenfolge; Zahl = Kategorie-ID, sonst Teil des Namens
    func suche() {
        let t = suchtext.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if let id = Int64(t) { if knoten[id] != nil { waehle(id) } else { meldung = "ID \(id) nicht gefunden" }; return }
        var reihe: [Int64] = []
        func lauf(_ id: Int64) { reihe.append(id); for c in knoten[id]?.kinder ?? [] { lauf(c) } }
        lauf(0)
        let start = (reihe.firstIndex(of: auswahl) ?? -1) + 1
        let folge = reihe[start...] + reihe[..<min(start, reihe.count)]
        if let treffer = folge.first(where: { knoten[$0]?.name.localizedCaseInsensitiveContains(t) ?? false }) { waehle(treffer) }
        else { meldung = "\"\(t)\" nicht gefunden" }
    }

    func uebernehmen() {
        kategorie = auswahl == 0 ? "" : String(auswahl)
        offen = false
    }

    func aktualisieren() async {
        guard let markt = KatSeiten.markt(seite), let db = z.db else { return }
        laedt = true; meldung = "Kategoriebaum wird von eBay geladen…"
        defer { laedt = false }
        do {
            let (version, l) = try await z.ebay.kategorieBaum(markt: markt)
            let land = KatSeiten.name(seite).components(separatedBy: " [").first ?? ""
            try db.ersetzeKategorien(seite: seite, version: version, wurzelName: "Alle (eBay \(land))", knoten: l)
            z.ereignisMitAbrufen("Kategorien", "Kategoriebaum \(markt) aktualisiert: \(l.count) Kategorien, Version \(version)")
            laden(); waehle(auswahl == 0 || knoten[auswahl] == nil ? 0 : auswahl)
            meldung = "\(EUR.n(l.count)) Kategorien geladen"
            z.pruefeKategorieMasken()
        } catch { meldung = "Fehler: \(error.localizedDescription)" }
    }
}
