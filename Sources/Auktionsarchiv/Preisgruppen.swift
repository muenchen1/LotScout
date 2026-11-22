import SwiftUI
import AppKit
import SQLite3

// Reiter "Preisgruppen" (Wunsch Nutzer 14.11.2026): bildet die Access-Erweiterung des Nutzers ab
// (Tabelle "Z Preis-Zuordnung", Felder Z-Artikel Gruppe, Z-Neu Preis, Z-Max Gebot, Z-%-Preis; Formulare Formular-Laufend und Formular-abgelaufen+).
// Regeln laut Nutzer 14.11.2026:
// - Preis und Max-Gebot werden aus der Gruppe nur übernommen, wenn sie beim Artikel leer sind (historische Preise bleiben stehen).
// - Belegte Preise lassen sich gezielt leeren und danach mit dem aktuellen Gruppenpreis neu füllen.
// - Ersparnis ohne Versandkosten, immer frisch berechnet.
// - Verschieben in den Ordner, der genauso heißt wie die Gruppe, wählbar nach Status (verkauft, läuft, nicht verkauft, alle).

struct Preisgruppe: Identifiable, Hashable {
    let id: Int64
    var name: String
    var preisE4: Int64?
    var maxE4: Int64?
    var anzahl: Int
    var ordnerId: Int64?
    /// Währung und Bezeichnung des aktuellen Vergleichspreises, z. B. "EUR" und "Preis 2025" (Wunsch Nutzer 14.11.2026)
    var waehrung: String = "EUR"
    var bezeichnung: String? = nil
    /// Währung und Bezeichnung des Max-Gebots (Wunsch Nutzer 14.11.2026, wie beim Vergleichspreis)
    var maxWaehrung: String = "EUR"
    var maxBezeichnung: String? = nil
    // Sortierschlüssel für die Tabelle (Wunsch Nutzer 17.11.2026); leere Beträge zählen als kleinster Wert
    var nameSort: String { name.lowercased() }
    var preisSort: Int64 { preisE4 ?? Int64.min }
    var maxSort: Int64 { maxE4 ?? Int64.min }
    var ordnerSort: Int { ordnerId == nil ? 0 : 1 }
}

/// Welche Historie: Vergleichspreis (Tabelle gruppenpreis_historie, aus Access übernommen) oder Max-Gebot (Tabelle maxgebot_historie, neu 14.11.2026)
enum PGArt: String, CaseIterable, Identifiable {
    case vergleich = "Vergleichspreis-Historie", max = "Max-Gebot-Historie"
    var id: String { rawValue }
    var tabelle: String { self == .vergleich ? "gruppenpreis_historie" : "maxgebot_historie" }
    var name: String { self == .vergleich ? "Vergleichspreis" : "Max-Gebot" }
}

struct GruppenPreisStand: Identifiable, Hashable {
    var id: String { zeitraum }
    var zeitraum: String
    var reihenfolge: Int
    var preisE4: Int64?
    /// Währung des Eintrags (Korrektur 15.11.2026, Prüfbericht Codex Befund B); nil beim Speichern = aktuelle Währung der Gruppe
    var waehrung: String? = nil
}

enum PGStatus: String, CaseIterable, Identifiable, Codable {
    case alle = "Alle", verkauft = "✔ beendet, verkauft", laeuft = "⌛ läuft", nichtVerkauft = "☹ beendet, nicht verkauft", offen = "✔! Ende vorbei, nicht abgeglichen"
    var id: String { rawValue }
    var sql: String {
        let v = "(COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0)"
        switch self {
        case .alle: return "1"
        case .verkauft: return "COALESCE(a.finished,0)<>0 AND \(v)"
        case .nichtVerkauft: return "COALESCE(a.finished,0)<>0 AND NOT \(v)"
        case .laeuft: return "COALESCE(a.finished,0)=0 AND a.ends > ?"
        case .offen: return "COALESCE(a.finished,0)=0 AND a.ends <= ?"
        }
    }
    var mitJetzt: Bool { self == .laeuft || self == .offen }
}

enum PGBelegt: String, CaseIterable, Identifiable, Codable { case egal = "egal", leer = "leer", belegt = "belegt"; var id: String { rawValue } }
enum PGGruppe: String, CaseIterable, Identifiable, Codable {
    case egal = "egal", ohne = "ohne Preisgruppe", mit = "mit Preisgruppe", gewaehlt = "links gewählte Preisgruppe"
    var id: String { rawValue }
}
enum PGModus: String, CaseIterable, Identifiable { case suchen = "Artikel suchen", bearbeiten = "Preisgruppe bearbeiten"; var id: String { rawValue } }
enum PGZiel: String, CaseIterable, Identifiable { case markiert = "markierte Artikel", alle = "alle Artikel der Liste"; var id: String { rawValue } }

/// Einstellungen von "Artikel suchen" im Reiter Preisgruppen; werden gespeichert und beim Start wiederhergestellt
/// (Wunsch Nutzer 20.11.2026, vorher bei jedem Start die Vorgaben)
struct PreisFilter: Codable, Equatable {
    static let schluessel = "preisgruppen.filter"
    static func laden() -> PreisFilter {
        guard let d = UserDefaults.standard.data(forKey: schluessel), let f = try? JSONDecoder().decode(PreisFilter.self, from: d) else { return PreisFilter() }
        return f
    }
    func speichern() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.schluessel) } }

    var ordnerId: Int64 = 6           // 00 Laufend; wird beim ersten Öffnen auf den Laufend-Ordner gesetzt
    var inklUnterordner = false
    var status: PGStatus = .verkauft
    var endeAktiv = true
    var endeVon = "7"                 // beendet vor mindestens … Tagen
    var endeBis = "14"                // beendet vor höchstens … Tagen
    var gruppe: PGGruppe = .ohne
    var preis: PGBelegt = .egal
    var max: PGBelegt = .egal
    var gebotUeberMax = false
    var ersparnisVon = ""
    var ersparnisBis = ""
}

enum PG {
    /// Betrag in Euro aus Text ("1.234,50" oder "1234.5"); leer = nil; ungültig = Fehler
    static func betrag(_ s: String) -> Result<Int64?, Error> {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "€", with: "").trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .success(nil) }
        if t.contains(",") { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        guard let d = Double(t), d >= 0 else { return .failure(NSError(domain: "LotScout", code: 1, userInfo: [NSLocalizedDescriptionKey: "Ungültiger Betrag: \(s)"])) }
        return .success(Int64((d * 10000).rounded()))
    }
    /// Schlüssel für die Bezeichnung eines Historieneintrags (ohne Leerzeichen am Rand, klein)
    static func schluessel(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
    static func text(_ e4: Int64?) -> String {
        guard let e4 else { return "" }
        let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal
        f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: Double(e4) / 10000)) ?? ""
    }
    static func prozent(_ d: Double?) -> String {
        guard let d else { return "" }
        let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal
        f.minimumFractionDigits = 1; f.maximumFractionDigits = 1
        return (f.string(from: NSNumber(value: d * 100)) ?? "") + " %"
    }
}

// MARK: Datenbank

extension Datenbank {
    /// Neue Felder für Währung und Bezeichnung des Vergleichspreises anlegen, falls noch nicht vorhanden (14.11.2026)
    func pgSchemaPruefen() throws {
        var spalten = Set<String>()
        try abfrage("PRAGMA table_info(artikelgruppe)") { st in spalten.insert(Datenbank.text(st, 1) ?? "") }
        if !spalten.contains("preis_waehrung") { try abfrage("ALTER TABLE artikelgruppe ADD COLUMN preis_waehrung TEXT"); ereignis("Datenbank", "artikelgruppe.preis_waehrung angelegt") }
        if !spalten.contains("preis_bezeichnung") { try abfrage("ALTER TABLE artikelgruppe ADD COLUMN preis_bezeichnung TEXT"); ereignis("Datenbank", "artikelgruppe.preis_bezeichnung angelegt") }
        if !spalten.contains("max_waehrung") { try abfrage("ALTER TABLE artikelgruppe ADD COLUMN max_waehrung TEXT"); ereignis("Datenbank", "artikelgruppe.max_waehrung angelegt") }
        if !spalten.contains("max_bezeichnung") { try abfrage("ALTER TABLE artikelgruppe ADD COLUMN max_bezeichnung TEXT"); ereignis("Datenbank", "artikelgruppe.max_bezeichnung angelegt") }
        var gibt = false
        try abfrage("SELECT 1 FROM sqlite_master WHERE type='table' AND name='maxgebot_historie'") { _ in gibt = true }
        if !gibt {
            try abfrage("CREATE TABLE maxgebot_historie (artikelgruppe_id INTEGER NOT NULL REFERENCES artikelgruppe(id), reihenfolge INTEGER NOT NULL, zeitraum TEXT NOT NULL, preis_e4 INTEGER NOT NULL, PRIMARY KEY (artikelgruppe_id, zeitraum))")
            ereignis("Datenbank", "Tabelle maxgebot_historie angelegt")
        }
        // Währung je Historieneintrag (15.11.2026). Beim Anlegen mit der damaligen Gruppenwährung füllen (alle Gruppen EUR, Access-Herkunft).
        for (tab, spalte) in [("gruppenpreis_historie", "preis_waehrung"), ("maxgebot_historie", "max_waehrung")] {
            var hat = false
            try abfrage("SELECT 1 FROM pragma_table_info('\(tab)') WHERE name='waehrung'") { _ in hat = true }
            if !hat {
                try abfrage("ALTER TABLE \(tab) ADD COLUMN waehrung TEXT")
                let n = try abfrage("UPDATE \(tab) SET waehrung=(SELECT COALESCE(g.\(spalte),'EUR') FROM artikelgruppe g WHERE g.id=\(tab).artikelgruppe_id)")
                ereignis("Datenbank", "\(tab).waehrung angelegt, \(n) Einträge mit der Währung ihrer Gruppe gefüllt")
            }
        }
    }

    func preisgruppen() throws -> [Preisgruppe] {
        try pgSchemaPruefen()
        var l: [Preisgruppe] = []
        try abfrage("""
            SELECT g.id, g.name, NULLIF(g.neupreis_e4,0), NULLIF(g.max_gebot_e4,0),
                   (SELECT COUNT(*) FROM artikel a WHERE a.artikelgruppe_id=g.id),
                   (SELECT MIN(o.id) FROM ordner o WHERE o.name=g.name), COALESCE(g.preis_waehrung,'EUR'), g.preis_bezeichnung,
                   COALESCE(g.max_waehrung,'EUR'), g.max_bezeichnung
            FROM artikelgruppe g ORDER BY g.name COLLATE NOCASE
            """) { st in
            l.append(Preisgruppe(id: sqlite3_column_int64(st, 0), name: Datenbank.text(st, 1) ?? "", preisE4: Datenbank.zahl(st, 2),
                                 maxE4: Datenbank.zahl(st, 3), anzahl: Int(sqlite3_column_int64(st, 4)), ordnerId: Datenbank.zahl(st, 5),
                                 waehrung: Datenbank.text(st, 6) ?? "EUR", bezeichnung: Datenbank.text(st, 7),
                                 maxWaehrung: Datenbank.text(st, 8) ?? "EUR", maxBezeichnung: Datenbank.text(st, 9)))
        }
        return l
    }

    func preisHistorie(_ gruppe: Int64, art: PGArt = .vergleich) throws -> [GruppenPreisStand] {
        if art == .max { try pgSchemaPruefen() }
        var l: [GruppenPreisStand] = []
        try pgSchemaPruefen()
        try abfrage("SELECT zeitraum, reihenfolge, preis_e4, waehrung FROM \(art.tabelle) WHERE artikelgruppe_id=? ORDER BY reihenfolge", [.int(gruppe)]) { st in
            l.append(GruppenPreisStand(zeitraum: Datenbank.text(st, 0) ?? "", reihenfolge: Int(sqlite3_column_int64(st, 1)), preisE4: Datenbank.zahl(st, 2), waehrung: Datenbank.text(st, 3)))
        }
        return l
    }

    /// Alle Zeiträume, die in der Historie vorkommen (Spalten der früheren Tabelle Z Preis-Zuordnung), neueste zuerst
    func preisZeitraeume() throws -> [String] {
        var l: [String] = []
        try abfrage("SELECT zeitraum FROM gruppenpreis_historie GROUP BY zeitraum ORDER BY MIN(reihenfolge)") { st in l.append(Datenbank.text(st, 0) ?? "") }
        return l
    }

    func neuePreisgruppe(_ name: String) throws -> Int64 {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { throw NSError(domain: "LotScout", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bitte einen Namen eingeben"]) }
        var gibt = false
        try abfrage("SELECT 1 FROM artikelgruppe WHERE name=? COLLATE NOCASE", [.text(n)]) { _ in gibt = true }
        if gibt { throw NSError(domain: "LotScout", code: 3, userInfo: [NSLocalizedDescriptionKey: "Die Preisgruppe \"\(n)\" gibt es schon"]) }
        var id: Int64 = 0
        try abfrage("SELECT COALESCE(MAX(id),0)+1 FROM artikelgruppe") { st in id = sqlite3_column_int64(st, 0) }
        try abfrage("INSERT INTO artikelgruppe (id, name) VALUES (?,?)", [.int(id), .text(n)])
        ereignis("Preisgruppen", "Preisgruppe \"\(n)\" angelegt")
        return id
    }

    /// Gruppe speichern: Name, aktueller Preis, Max-Gebot und die Historie (leerer Wert löscht den Zeitraum der Gruppe)
    /// maxHistorie nil = Max-Gebot-Historie unverändert lassen
    func speicherePreisgruppe(_ g: Preisgruppe, historie: [GruppenPreisStand], maxHistorie: [GruppenPreisStand]? = nil) throws {
        let n = g.name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { throw NSError(domain: "LotScout", code: 2, userInfo: [NSLocalizedDescriptionKey: "Der Name darf nicht leer sein"]) }
        var anders = false
        try abfrage("SELECT 1 FROM artikelgruppe WHERE name=? COLLATE NOCASE AND id<>?", [.text(n), .int(g.id)]) { _ in anders = true }
        if anders { throw NSError(domain: "LotScout", code: 3, userInfo: [NSLocalizedDescriptionKey: "Die Preisgruppe \"\(n)\" gibt es schon"]) }
        try pgSchemaPruefen()
        // Historie prüfen: jede Bezeichnung nur einmal, Bezeichnung nötig, wenn ein Betrag da ist
        for (art, liste) in [(PGArt.vergleich, historie), (PGArt.max, maxHistorie ?? [])] {
            var gesehen = Set<String>()
            for h in liste where h.preisE4 != nil {
                let t = h.zeitraum.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { throw NSError(domain: "LotScout", code: 6, userInfo: [NSLocalizedDescriptionKey: "In der \(art.rawValue) fehlt bei einem Betrag die Bezeichnung"]) }
                guard gesehen.insert(t.lowercased()).inserted else { throw NSError(domain: "LotScout", code: 7, userInfo: [NSLocalizedDescriptionKey: "Die Bezeichnung \"\(t)\" steht in der \(art.rawValue) zweimal"]) }
            }
        }
        var alt = ""
        try abfrage("SELECT name || ' | ' || COALESCE(neupreis_e4,'') || ' ' || COALESCE(preis_waehrung,'EUR') || ' ' || COALESCE(preis_bezeichnung,'') || ' | ' || COALESCE(max_gebot_e4,'') FROM artikelgruppe WHERE id=?", [.int(g.id)]) { st in alt = Datenbank.text(st, 0) ?? "" }
        try transaktion {
            func ohneLeer(_ t: String?) -> Datenbank.Wert { Datenbank.t(t.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }) }
            try abfrage("UPDATE artikelgruppe SET name=?, neupreis_e4=?, max_gebot_e4=?, preis_waehrung=?, preis_bezeichnung=?, max_waehrung=?, max_bezeichnung=? WHERE id=?",
                        [.text(n), Datenbank.i(g.preisE4), Datenbank.i(g.maxE4), .text(g.waehrung), ohneLeer(g.bezeichnung), .text(g.maxWaehrung), ohneLeer(g.maxBezeichnung), .int(g.id)])
            for (art, liste) in [(PGArt.vergleich, Optional(historie)), (PGArt.max, maxHistorie)] {
                guard let liste else { continue }
                try abfrage("DELETE FROM \(art.tabelle) WHERE artikelgruppe_id=?", [.int(g.id)])
                var i: Int64 = 0
                let gw = art == .vergleich ? g.waehrung : g.maxWaehrung
                for h in liste { if let p = h.preisE4 { try abfrage("INSERT INTO \(art.tabelle) (artikelgruppe_id, reihenfolge, zeitraum, preis_e4, waehrung) VALUES (?,?,?,?,?)", [.int(g.id), .int(i), .text(h.zeitraum.trimmingCharacters(in: .whitespaces)), .int(p), .text(h.waehrung ?? gw)]); i += 1 } }
            }
        }
        ereignis("Preisgruppen", "Preisgruppe \(g.id) gespeichert: vorher \(alt), jetzt \(n) | \(g.preisE4.map(String.init) ?? "") \(g.waehrung) \(g.bezeichnung ?? "") | \(g.maxE4.map(String.init) ?? "") \(g.maxWaehrung) \(g.maxBezeichnung ?? "") (Beträge in 1/10.000), Vergleichspreis-Historie \(historie.filter { $0.preisE4 != nil }.count) Einträge" + (maxHistorie.map { ", Max-Gebot-Historie \($0.filter { $0.preisE4 != nil }.count) Einträge" } ?? ""))
    }

    /// Gruppe löschen. Hat sie noch Artikel, wird bei diesen nur das Gruppenfeld geleert (Wunsch Nutzer 14.11.2026);
    /// Preis und Max-Gebot der Artikel bleiben. Ohne gruppeLeeren wird eine Gruppe mit Artikeln nicht gelöscht.
    @discardableResult
    func loeschePreisgruppe(_ id: Int64, gruppeLeeren: Bool = false) throws -> Int {
        var nummern: [String] = [], name = ""
        try abfrage("SELECT article_no FROM artikel WHERE artikelgruppe_id=?", [.int(id)]) { st in nummern.append(Datenbank.text(st, 0) ?? "") }
        guard nummern.isEmpty || gruppeLeeren else { throw NSError(domain: "LotScout", code: 4, userInfo: [NSLocalizedDescriptionKey: "Die Preisgruppe hat noch \(nummern.count) Artikel und wird daher nicht gelöscht"]) }
        try abfrage("SELECT name FROM artikelgruppe WHERE id=?", [.int(id)]) { st in name = Datenbank.text(st, 0) ?? "" }
        try transaktion {
            for x in nummern {
                try abfrage("UPDATE artikel SET artikelgruppe_id=NULL WHERE article_no=?", [.text(x)])
                try protokolliere(x, "gruppe", name, nil)
            }
            try pgSchemaPruefen()
            try abfrage("DELETE FROM gruppenpreis_historie WHERE artikelgruppe_id=?", [.int(id)])
            try abfrage("DELETE FROM maxgebot_historie WHERE artikelgruppe_id=?", [.int(id)])
            try abfrage("DELETE FROM artikelgruppe WHERE id=?", [.int(id)])
        }
        ereignis("Preisgruppen", "Preisgruppe \"\(name)\" gelöscht" + (nummern.isEmpty ? "" : ", Feld Preisgruppe bei \(nummern.count) Artikeln geleert"))
        return nummern.count
    }

    /// Zusammenführen: alle Artikel der Gruppe von in die Gruppe nach übernehmen (Preis und Max-Gebot nur wenn leer),
    /// Zeiträume der Historie, die nach noch nicht hat, mit übernehmen, danach die Gruppe von löschen.
    /// Rückgabe: (Artikel umgehängt, Preis gefüllt, Max-Gebot gefüllt, Historie übernommen)
    func fuehreGruppenZusammen(von: Int64, nach: Int64) throws -> (Int, Int, Int, Int) {
        guard von != nach else { throw NSError(domain: "LotScout", code: 5, userInfo: [NSLocalizedDescriptionKey: "Bitte eine andere Zielgruppe wählen"]) }
        var nummern: [String] = []
        try abfrage("SELECT article_no FROM artikel WHERE artikelgruppe_id=?", [.int(von)]) { st in nummern.append(Datenbank.text(st, 0) ?? "") }
        let r = try setzeGruppe(nummern, gruppe: nach)
        var h = 0
        try pgSchemaPruefen()
        try transaktion {
            for art in PGArt.allCases {
                let ziel = try preisHistorie(nach, art: art)
                var naechste = (ziel.map(\.reihenfolge).max() ?? -1) + 1
                for e in try preisHistorie(von, art: art) where !ziel.contains(where: { $0.zeitraum == e.zeitraum }) {
                    if let p = e.preisE4 { try abfrage("INSERT INTO \(art.tabelle) (artikelgruppe_id, reihenfolge, zeitraum, preis_e4, waehrung) VALUES (?,?,?,?,?)", [.int(nach), .int(Int64(naechste)), .text(e.zeitraum), .int(p), .text(e.waehrung ?? "EUR")]); naechste += 1; h += 1 }
                }
            }
        }
        var vonName = "", nachName = ""
        try abfrage("SELECT (SELECT name FROM artikelgruppe WHERE id=?), (SELECT name FROM artikelgruppe WHERE id=?)", [.int(von), .int(nach)]) { st in vonName = Datenbank.text(st, 0) ?? ""; nachName = Datenbank.text(st, 1) ?? "" }
        try loeschePreisgruppe(von)
        ereignis("Preisgruppen", "Preisgruppe \"\(vonName)\" mit \"\(nachName)\" zusammengeführt: \(r.0) Artikel umgehängt, Vergleichspreis bei \(r.1), Max-Gebot bei \(r.2) übernommen, \(h) Historie-Einträge übernommen")
        return (r.0, r.1, r.2, h)
    }

    /// Jahreswechsel: den aktuellen Preis jeder Gruppe als neuen Zeitraum vorne in die Historie schreiben.
    /// Gibt es den Zeitraum bei einer Gruppe schon, wird nur dessen Preis ersetzt.
    func preiseInHistorie(_ zeitraum: String) throws -> Int {
        var n = 0
        try transaktion {
            try pgSchemaPruefen()
            var gruppen: [(Int64, Int64, String)] = []
            try abfrage("SELECT id, neupreis_e4, COALESCE(preis_waehrung,'EUR') FROM artikelgruppe WHERE COALESCE(neupreis_e4,0)>0") { st in gruppen.append((sqlite3_column_int64(st, 0), sqlite3_column_int64(st, 1), Datenbank.text(st, 2) ?? "EUR")) }
            for (id, p, gw) in gruppen {
                var gibt = false
                try abfrage("SELECT 1 FROM gruppenpreis_historie WHERE artikelgruppe_id=? AND zeitraum=?", [.int(id), .text(zeitraum)]) { _ in gibt = true }
                if gibt { try abfrage("UPDATE gruppenpreis_historie SET preis_e4=?, waehrung=? WHERE artikelgruppe_id=? AND zeitraum=?", [.int(p), .text(gw), .int(id), .text(zeitraum)]) }
                else {
                    try abfrage("UPDATE gruppenpreis_historie SET reihenfolge=reihenfolge+1 WHERE artikelgruppe_id=?", [.int(id)])
                    try abfrage("INSERT INTO gruppenpreis_historie (artikelgruppe_id, reihenfolge, zeitraum, preis_e4, waehrung) VALUES (?,0,?,?,?)", [.int(id), .text(zeitraum), .int(p), .text(gw)])
                }
                n += 1
            }
        }
        ereignis("Preisgruppen", "Aktuelle Vergleichspreise von \(n) Preisgruppen als \"\(zeitraum)\" in die Historie geschrieben")
        return n
    }

    private func protokolliere(_ nummer: String, _ feld: String, _ alt: String?, _ neu: String?) throws {
        guard alt != neu else { return }
        try abfrage("INSERT INTO aenderungsprotokoll VALUES (?,?,?,?,?)", [.text(Datenbank.jetzt), .text(nummer), .text(feld), Datenbank.t(alt), Datenbank.t(neu)])
    }
    private func artikelWerte(_ nummer: String) throws -> (gruppe: Int64?, gruppenName: String?, preis: Int64?, max: Int64?, ordner: Int64?)? {
        var r: (Int64?, String?, Int64?, Int64?, Int64?)?
        try abfrage("SELECT a.artikelgruppe_id, (SELECT name FROM artikelgruppe WHERE id=a.artikelgruppe_id), NULLIF(a.neupreis_e4,0), NULLIF(a.max_gebot_e4,0), a.ordner_id FROM artikel a WHERE a.article_no=?", [.text(nummer)]) { st in
            r = (Datenbank.zahl(st, 0), Datenbank.text(st, 1), Datenbank.zahl(st, 2), Datenbank.zahl(st, 3), Datenbank.zahl(st, 4))
        }
        return r.map { (gruppe: $0.0, gruppenName: $0.1, preis: $0.2, max: $0.3, ordner: $0.4) }
    }

    /// Gruppe zuweisen (nil = Gruppe entfernen). Danach Preis und Max-Gebot aus der Gruppe übernehmen, aber nur wenn leer.
    /// Rückgabe: (Gruppe geändert, Preis gefüllt, Max-Gebot gefüllt)
    func setzeGruppe(_ nummern: [String], gruppe: Int64?) throws -> (Int, Int, Int) {
        var g = 0, p = 0, m = 0
        var gName: String?
        if let gruppe { try abfrage("SELECT name FROM artikelgruppe WHERE id=?", [.int(gruppe)]) { st in gName = Datenbank.text(st, 0) } }
        try transaktion {
            for x in nummern {
                guard let w = try artikelWerte(x) else { continue }
                if w.gruppe != gruppe {
                    try abfrage("UPDATE artikel SET artikelgruppe_id=? WHERE article_no=?", [Datenbank.i(gruppe), .text(x)])
                    try protokolliere(x, "gruppe", w.gruppenName, gName); g += 1
                }
            }
        }
        if gruppe != nil { let r = try preiseAusGruppe(nummern); p = r.0; m = r.1 }
        ereignis("Preisgruppen", gName.map { "Preisgruppe \"\($0)\" bei \(g) Artikeln gesetzt, Vergleichspreis bei \(p), Max-Gebot bei \(m) Artikeln übernommen" } ?? "Preisgruppe bei \(g) Artikeln entfernt")
        return (g, p, m)
    }

    /// Preis und Max-Gebot aus der Gruppe übernehmen, nur wenn beim Artikel leer (wie Access-Abfragen 7 und 9 "nur wenn LEER")
    func preiseAusGruppe(_ nummern: [String]) throws -> (Int, Int) {
        var p = 0, m = 0
        try transaktion {
            for x in nummern {
                guard let w = try artikelWerte(x), let gid = w.gruppe else { continue }
                var gp: Int64?, gm: Int64?, gpw = "EUR", gmw = "EUR"
                try abfrage("SELECT NULLIF(neupreis_e4,0), NULLIF(max_gebot_e4,0), COALESCE(preis_waehrung,'EUR'), COALESCE(max_waehrung,'EUR') FROM artikelgruppe WHERE id=?", [.int(gid)]) { st in
                    gp = Datenbank.zahl(st, 0); gm = Datenbank.zahl(st, 1); gpw = Datenbank.text(st, 2) ?? "EUR"; gmw = Datenbank.text(st, 3) ?? "EUR" }
                // Korrektur 15.11.2026: Währung mit übernehmen (vorher nur die Zahl)
                if w.preis == nil, let gp {
                    try abfrage("UPDATE artikel SET neupreis_e4=?, neupreis_waehrung=? WHERE article_no=?", [.int(gp), .text(gpw), .text(x)]); try protokolliere(x, "preis", nil, PG.text(gp) + " " + gpw); p += 1
                }
                if w.max == nil, let gm {
                    try abfrage("UPDATE artikel SET max_gebot_e4=?, max_gebot_waehrung=? WHERE article_no=?", [.int(gm), .text(gmw), .text(x)]); try protokolliere(x, "max_gebot", nil, PG.text(gm) + " " + gmw); m += 1
                }
            }
        }
        return (p, m)
    }

    /// Preis und/oder Max-Gebot beim Artikel leeren (danach lassen sie sich mit dem aktuellen Gruppenwert neu füllen)
    func leerePreise(_ nummern: [String], preis: Bool, max: Bool) throws -> Int {
        var n = 0
        try transaktion {
            for x in nummern {
                guard let w = try artikelWerte(x) else { continue }
                var geaendert = false
                if preis, w.preis != nil { try abfrage("UPDATE artikel SET neupreis_e4=NULL, neupreis_waehrung=NULL WHERE article_no=?", [.text(x)]); try protokolliere(x, "preis", PG.text(w.preis), nil); geaendert = true }
                if max, w.max != nil { try abfrage("UPDATE artikel SET max_gebot_e4=NULL, max_gebot_waehrung=NULL WHERE article_no=?", [.text(x)]); try protokolliere(x, "max_gebot", PG.text(w.max), nil); geaendert = true }
                if geaendert { n += 1 }
            }
        }
        ereignis("Preisgruppen", "\(preis ? "Vergleichspreis" : "")\(preis && max ? " und " : "")\(max ? "Max-Gebot" : "") bei \(n) Artikeln geleert")
        return n
    }

    /// Preis oder Max-Gebot von Hand setzen (Doppelklick in der Artikelliste); nil = leeren
    func setzeBetrag(_ nummern: [String], feld: String, wert: Int64?, waehrung: String = "EUR") throws -> Int {
        let spalte = feld == "preis" ? "neupreis_e4" : "max_gebot_e4"
        let wspalte = feld == "preis" ? "neupreis_waehrung" : "max_gebot_waehrung"
        var n = 0
        try transaktion {
            for x in nummern {
                guard let w = try artikelWerte(x) else { continue }
                let alt = feld == "preis" ? w.preis : w.max
                var altW = "EUR"
                try abfrage("SELECT COALESCE(\(wspalte),'EUR') FROM artikel WHERE article_no=?", [.text(x)]) { st in altW = Datenbank.text(st, 0) ?? "EUR" }
                if alt != wert || (wert != nil && altW != waehrung) {
                    try abfrage("UPDATE artikel SET \(spalte)=?, \(wspalte)=? WHERE article_no=?", [Datenbank.i(wert), wert == nil ? .null : .text(waehrung), .text(x)])
                    try protokolliere(x, feld, alt.map { PG.text($0) + " " + altW }, wert.map { PG.text($0) + " " + waehrung }); n += 1
                }
            }
        }
        ereignis("Preisgruppen", "\(feld == "preis" ? "Vergleichspreis" : "Max-Gebot") von Hand bei \(n) Artikeln gesetzt")
        return n
    }

    /// Artikel in den Ordner verschieben, der genauso heißt wie ihre Gruppe (Access-Abfrage "Neu - Folder verschieben").
    /// status filtert, welche Artikel verschoben werden. Rückgabe: (verschoben, ohne passenden Ordner, Status passte nicht oder lag schon dort)
    func verschiebeInGruppenordner(_ nummern: [String], status: PGStatus) throws -> (Int, [String], Int) {
        var n = 0, uebrig = 0
        var ohne = Set<String>()
        let jetzt = Datenbank.jetzt
        try transaktion {
            for x in nummern {
                var gruppe: String?, ziel: Int64?, ist: Int64?, passt = false
                try abfrage("""
                    SELECT g.name, (SELECT MIN(o.id) FROM ordner o WHERE o.name=g.name), a.ordner_id, (\(status.sql))
                    FROM artikel a JOIN artikelgruppe g ON g.id=a.artikelgruppe_id WHERE a.article_no=?
                    """, (status.mitJetzt ? [.text(jetzt)] : []) + [.text(x)]) { st in
                    gruppe = Datenbank.text(st, 0); ziel = Datenbank.zahl(st, 1); ist = Datenbank.zahl(st, 2); passt = sqlite3_column_int64(st, 3) != 0
                }
                guard let gruppe else { uebrig += 1; continue }
                guard passt else { uebrig += 1; continue }
                guard let ziel else { ohne.insert(gruppe); uebrig += 1; continue }
                if ist == ziel { uebrig += 1; continue }
                try abfrage("UPDATE artikel SET ordner_id=?, update_date=? WHERE article_no=?", [.int(ziel), .text(jetzt), .text(x)])
                try protokolliere(x, "ordner", ist.map(String.init), String(ziel)); n += 1
            }
        }
        ereignis("Preisgruppen", "\(n) Artikel in den Ordner ihrer Preisgruppe verschoben (Status \(status.rawValue))" + (ohne.isEmpty ? "" : ", ohne gleichnamigen Ordner: " + ohne.sorted().joined(separator: ", ")))
        return (n, ohne.sorted(), uebrig)
    }

    /// SQL-Bedingungen "Gebot über Max-Gebot" und Ersparnis von/bis (Reiter Preisgruppen und Lokale Suche, 15.11.2026).
    /// Korrektur 15.11.2026 (Befund B): gleiche Währung direkt, sonst beide nach EUR (Artikelwährung über exchange_rate);
    /// ohne passenden Kurs NULL, der Artikel fällt dann aus dem Filter (wie "Währung?" in der Liste).
    static func pgBedingungen(ueberMax: Bool, ersparnisVon: String, ersparnisBis: String) -> ([String], [Wert]) {
        var bed: [String] = [], w: [Wert] = []
        let aktuell = "(CASE WHEN COALESCE(a.current_bid,0)>0 THEN a.current_bid ELSE COALESCE(a.buyitnow_price,0) END)"
        let aw = "COALESCE((SELECT w.code FROM waehrung w WHERE w.id=a.currency_id),'EUR')"
        func eur(_ betrag: String, _ code: String) -> String { "(CASE WHEN \(code)='EUR' THEN \(betrag)*1.0 WHEN \(code)=\(aw) AND a.exchange_rate>0 THEN \(betrag)*a.exchange_rate END)" }
        func paar(_ spalte: String, _ wspalte: String) -> (String, String) {
            let c = "COALESCE(a.\(wspalte),'EUR')"
            return ("(CASE WHEN \(c)=\(aw) THEN a.\(spalte)*1.0 ELSE \(eur("a." + spalte, c)) END)", "(CASE WHEN \(c)=\(aw) THEN \(aktuell)*1.0 ELSE \(eur(aktuell, aw)) END)")
        }
        let (mx, am) = paar("max_gebot_e4", "max_gebot_waehrung"), (pr, ap) = paar("neupreis_e4", "neupreis_waehrung")
        if ueberMax { bed.append("COALESCE(a.max_gebot_e4,0)>0 AND \(am) > \(mx)") }
        let ers = "((\(pr) - \(ap)) * 100.0 / NULLIF(\(pr),0))"
        func zahl(_ s: String) -> Double? { Double(s.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
        if let v = zahl(ersparnisVon) { bed.append("COALESCE(a.neupreis_e4,0)>0 AND \(ers) >= ?"); w.append(.real(v)) }
        if let b = zahl(ersparnisBis) { bed.append("COALESCE(a.neupreis_e4,0)>0 AND \(ers) <= ?"); w.append(.real(b)) }
        return (bed, w)
    }

    /// Artikel nach den Kriterien des Reiters Preisgruppen (höchstens 5.000)
    func preisFilter(_ f: PreisFilter, ordnerIds: [Int64]?, gewaehlteGruppe: Int64?, ordnerNamen: [Int64: String]) throws -> (zeilen: [Zeile], begrenzt: Bool) {
        var bed: [String] = [], w: [Wert] = []
        if let ordnerIds, !ordnerIds.isEmpty { bed.append("a.ordner_id IN (\(ordnerIds.map(String.init).joined(separator: ",")))") }
        if f.status != .alle { bed.append("(\(f.status.sql))"); if f.status.mitJetzt { w.append(.text(Datenbank.jetzt)) } }
        if f.endeAktiv {
            let fmt = DateFormatter(); fmt.timeZone = TimeZone(identifier: "Europe/Berlin"); fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
            if let von = Int(f.endeVon.trimmingCharacters(in: .whitespaces)) { bed.append("a.ends <= ?"); w.append(.text(fmt.string(from: Date().addingTimeInterval(-Double(von) * 86400)))) }
            if let bis = Int(f.endeBis.trimmingCharacters(in: .whitespaces)) { bed.append("a.ends >= ?"); w.append(.text(fmt.string(from: Date().addingTimeInterval(-Double(bis) * 86400)))) }
        }
        switch f.gruppe {
        case .egal: break
        case .ohne: bed.append("a.artikelgruppe_id IS NULL")
        case .mit: bed.append("a.artikelgruppe_id IS NOT NULL")
        case .gewaehlt: bed.append("a.artikelgruppe_id = ?"); w.append(.int(gewaehlteGruppe ?? -1))
        }
        switch f.preis { case .egal: break; case .leer: bed.append("COALESCE(a.neupreis_e4,0)=0"); case .belegt: bed.append("COALESCE(a.neupreis_e4,0)>0") }
        switch f.max { case .egal: break; case .leer: bed.append("COALESCE(a.max_gebot_e4,0)=0"); case .belegt: bed.append("COALESCE(a.max_gebot_e4,0)>0") }
        let (b2, w2) = Datenbank.pgBedingungen(ueberMax: f.gebotUeberMax, ersparnisVon: f.ersparnisVon, ersparnisBis: f.ersparnisBis)
        bed += b2; w += w2
        let wo = bed.isEmpty ? "1" : bed.joined(separator: " AND ")
        var l: [Zeile] = []
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE \(wo) ORDER BY a.ends DESC LIMIT 5001", w) { st in l.append(zeile(st, ordnerNamen: ordnerNamen)) }
        let begrenzt = l.count > 5000
        return (Array(l.prefix(5000)), begrenzt)
    }
}

// MARK: Ablauf

struct GruppenAuftrag: Identifiable { let id = UUID(); let nummern: [String] }
struct BetragAuftrag: Identifiable { let id = UUID(); let nummern: [String]; let feld: String; let wert: Int64?; var waehrung: String = "EUR" }

extension AppZustand {
    func ladePreisgruppen() {
        guard let db else { return }
        do { preisgruppen = try db.preisgruppen() } catch { fehler = error.localizedDescription }
    }

    /// Gespeicherte Artikel, auf die eine Aktion wirkt: markierte oder alle der angezeigten Liste (Suchtreffer ohne Speicherung zählen nicht)
    func pgNummern(_ ziel: PGZiel? = nil) -> [String] {
        let l = aktuelleListe.filter { !$0.ungespeichert }
        return (ziel ?? pgZiel) == .alle ? l.map(\.nummer) : l.filter { auswahl.contains($0.nummer) }.map(\.nummer)
    }

    func pgFiltern() {
        guard let db else { return }
        let f = preisFilter
        let ids: [Int64]? = f.ordnerId > 0 ? (f.inklUnterordner ? unterordner(f.ordnerId) : [f.ordnerId]) : nil
        do {
            let r = try db.preisFilter(f, ordnerIds: ids, gewaehlteGruppe: gewaehlteGruppe, ordnerNamen: ordnerNamen)
            lokal = r.zeilen; letzteLokaleSuche = nil; modus = .lokal; auswahl = []
            status = "Preisgruppen: \(r.zeilen.count) Artikel gefunden" + (r.begrenzt ? " (auf 5.000 begrenzt)" : "")
        } catch { fehler = error.localizedDescription }
    }

    private func nachAenderung(_ nummern: [String], _ meldung: String) {
        aktualisiereZeilen(nummern); ladePreisgruppen(); status = meldung
    }

    func pgGruppeSetzen(_ nummern: [String], gruppe: Int64?) {
        guard let db, !nummern.isEmpty else { status = "Keine gespeicherten Artikel ausgewählt"; return }
        do {
            let (g, p, m) = try db.setzeGruppe(nummern, gruppe: gruppe)
            nachAenderung(nummern, gruppe == nil ? "Preisgruppe bei \(g) Artikeln entfernt" : "Preisgruppe bei \(g) Artikeln gesetzt, Vergleichspreis bei \(p) und Max-Gebot bei \(m) Artikeln aus der Preisgruppe übernommen (nur wo leer)")
        } catch { fehler = error.localizedDescription }
    }
    func pgPreiseUebernehmen() {
        let n = pgNummern()
        guard let db, !n.isEmpty else { status = "Keine gespeicherten Artikel ausgewählt"; return }
        do { let (p, m) = try db.preiseAusGruppe(n); nachAenderung(n, "Aus der Preisgruppe übernommen: Vergleichspreis bei \(p), Max-Gebot bei \(m) Artikeln (nur wo leer)") }
        catch { fehler = error.localizedDescription }
    }
    func pgLeeren(preis: Bool, max: Bool) {
        let n = pgNummern()
        guard let db, !n.isEmpty else { status = "Keine gespeicherten Artikel ausgewählt"; return }
        do { let k = try db.leerePreise(n, preis: preis, max: max); nachAenderung(n, "\(preis ? "Vergleichspreis" : "")\(preis && max ? " und " : "")\(max ? "Max-Gebot" : "") bei \(k) Artikeln geleert") }
        catch { fehler = error.localizedDescription }
    }
    func pgVerschieben(_ st: PGStatus) {
        let n = pgNummern()
        guard let db, !n.isEmpty else { status = "Keine gespeicherten Artikel ausgewählt"; return }
        do {
            let (k, ohne, rest) = try db.verschiebeInGruppenordner(n, status: st)
            neuLaden(); ladePreisgruppen()
            status = "\(k) Artikel in den Ordner ihrer Preisgruppe verschoben, \(rest) nicht (anderer Status, ohne Preisgruppe, schon dort oder kein Ordner)" + (ohne.isEmpty ? "" : ". Kein gleichnamiger Ordner für: " + ohne.joined(separator: ", "))
        } catch { fehler = error.localizedDescription }
    }
    /// Alle Artikel einer Gruppe anzeigen, egal welcher Ordner, Status oder Preis (ein Klick, Wunsch Nutzer 14.11.2026)
    func pgArtikelDerGruppe(_ id: Int64) {
        guard let db else { return }
        var f = PreisFilter(); f.ordnerId = 0; f.status = .alle; f.endeAktiv = false; f.gruppe = .gewaehlt
        do {
            let r = try db.preisFilter(f, ordnerIds: nil, gewaehlteGruppe: id, ordnerNamen: ordnerNamen)
            lokal = r.zeilen; letzteLokaleSuche = nil; modus = .lokal; auswahl = []
            let name = preisgruppen.first { $0.id == id }?.name ?? ""
            status = "Preisgruppe \"\(name)\": \(r.zeilen.count) Artikel" + (r.begrenzt ? " (auf 5.000 begrenzt)" : "")
        } catch { fehler = error.localizedDescription }
    }
    func pgGruppeLoeschen(_ id: Int64) {
        guard let db else { return }
        let nummern = lokal.map(\.nummer)
        do {
            let n = try db.loeschePreisgruppe(id, gruppeLeeren: true)
            if gewaehlteGruppe == id { gewaehlteGruppe = nil }
            ladePreisgruppen(); aktualisiereZeilen(nummern)
            status = "Preisgruppe gelöscht" + (n > 0 ? ", Feld Preisgruppe bei \(n) Artikeln geleert" : "")
        } catch { fehler = error.localizedDescription }
    }
    func pgZusammenfuehren(von: Int64, nach: Int64) {
        guard let db else { return }
        let vonName = preisgruppen.first { $0.id == von }?.name ?? "", nachName = preisgruppen.first { $0.id == nach }?.name ?? ""
        do {
            let (n, p, m, h) = try db.fuehreGruppenZusammen(von: von, nach: nach)
            ladePreisgruppen(); gewaehlteGruppe = nach
            pgArtikelDerGruppe(nach)
            status = "\"\(vonName)\" mit \"\(nachName)\" zusammengeführt: \(n) Artikel umgehängt, Vergleichspreis bei \(p) und Max-Gebot bei \(m) Artikeln übernommen (nur wo leer)" + (h > 0 ? ", \(h) Historie-Einträge übernommen" : "") + ". \"\(vonName)\" ist gelöscht."
        } catch { fehler = error.localizedDescription }
    }

    func pgPreiseInHistorie(_ zeitraum: String) {
        guard let db else { return }
        do { let n = try db.preiseInHistorie(zeitraum); ladePreisgruppen(); status = "Aktuelle Vergleichspreise von \(n) Preisgruppen als \"\(zeitraum)\" in die Historie geschrieben" }
        catch { fehler = error.localizedDescription }
    }

    /// Doppelklick in der Artikelliste (Spalten Gruppe, Preis, Max-Gebot): gilt für alle markierten Zeilen, wenn die angeklickte dazugehört
    func zielBeiDoppelklick(_ nummer: String) -> [String]? {
        let l = aktuelleListe
        let ziel = auswahl.contains(nummer) && auswahl.count > 1 ? l.filter { auswahl.contains($0.nummer) } : l.filter { $0.nummer == nummer }
        let gesp = ziel.filter { !$0.ungespeichert }.map(\.nummer)
        if gesp.isEmpty { status = "Preisgruppen gehen nur bei gespeicherten Artikeln. Bitte den Treffer zuerst speichern."; return nil }
        return gesp
    }
    func gruppeWaehlen(_ nummer: String) {
        guard let n = zielBeiDoppelklick(nummer) else { return }
        if preisgruppen.isEmpty { ladePreisgruppen() }
        gruppenAuftrag = GruppenAuftrag(nummern: n)
    }
    func betragBearbeiten(_ nummer: String, feld: String) {
        guard let n = zielBeiDoppelklick(nummer) else { return }
        let a = aktuelleListe.first { $0.nummer == nummer }
        betragAuftrag = BetragAuftrag(nummern: n, feld: feld, wert: feld == "preis" ? a?.preisE4 : a?.maxGebotE4, waehrung: (feld == "preis" ? a?.preisWaehrung : a?.maxWaehrung) ?? "EUR")
    }
    func speichereBetrag(_ auftrag: BetragAuftrag, _ wert: Int64?, waehrung: String = "EUR") {
        guard let db else { return }
        do { let k = try db.setzeBetrag(auftrag.nummern, feld: auftrag.feld, wert: wert, waehrung: waehrung)
             nachAenderung(auftrag.nummern, "\(auftrag.feld == "preis" ? "Vergleichspreis" : "Max-Gebot") bei \(k) Artikeln geändert") }
        catch { fehler = error.localizedDescription }
    }
}

// MARK: Reiter Preisgruppen

struct PreisgruppenAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @State private var suche = ""
    @State private var name = ""
    @State private var preis = ""
    @State private var maxGebot = ""
    @State private var historie: [(String, Int, String)] = []    // Bezeichnung, Reihenfolge, Betragstext
    @State private var waehrung = "EUR"
    @State private var bezeichnung = ""
    @State private var maxWaehrung = "EUR"
    @State private var maxBezeichnung = ""
    @State private var maxHistorie: [(String, Int, String)] = []
    /// Gespeicherte Währung je Historieneintrag (Schlüssel: Bezeichnung klein), 15.11.2026
    @State private var histWaehrung: [PGArt: [String: String]] = [:]
    @State private var histArt: PGArt = .vergleich
    @State private var preisFrage = false
    @State private var frageArt: PGArt = .vergleich
    @State private var entschieden = Set<PGArt>()
    @State private var wartend: (Preisgruppe, [GruppenPreisStand], [GruppenPreisStand])?
    @State private var neuName = ""
    @State private var neuOffen = false
    @State private var jahrOffen = false
    @State private var jahrText = "Preis \(Calendar(identifier: .gregorian).component(.year, from: Date()))"
    @State private var rueckfrage: Rueckfrage?
    @State private var filterGesetzt = false
    @State private var zielOffen = false
    /// Sortierung der Gruppenliste (Wunsch Nutzer 17.11.2026): Klick auf Spaltenkopf sortiert nach dieser Spalte,
    /// Zahlen zuerst absteigend, Name zuerst A bis Z; erneuter Klick dreht um; mit gedrückter Wahltaste (alt)
    /// kommt die Spalte als weiteres Sortierkriterium dazu
    @State private var sortierung: [KeyPathComparator<Preisgruppe>] = [KeyPathComparator(\Preisgruppe.nameSort)]
    @State private var selbstGesetzt: [KeyPathComparator<Preisgruppe>]? = nil

    enum Rueckfrage: Identifiable {
        case leeren(Bool, Bool), verschieben, entfernen, loeschen(Int64, String, Int), jahr(String), zusammen(Int64, Int64)
        var id: String { "\(self)" }
    }

    var gewaehlt: Preisgruppe? { z.preisgruppen.first { $0.id == z.gewaehlteGruppe } }
    var gefiltert: [Preisgruppe] {
        let s = suche.trimmingCharacters(in: .whitespaces)
        let l = s.isEmpty ? z.preisgruppen : z.preisgruppen.filter { $0.name.localizedCaseInsensitiveContains(s) }
        return l.sorted(using: sortierung + [KeyPathComparator(\Preisgruppe.nameSort)])
    }
    static func ersteRichtung(_ k: PartialKeyPath<Preisgruppe>) -> SortOrder { k == \Preisgruppe.nameSort ? .forward : .reverse }
    static func spaltenName(_ k: PartialKeyPath<Preisgruppe>) -> String {
        switch k {
        case \Preisgruppe.nameSort: return "Preisgruppe"
        case \Preisgruppe.preisSort: return "Vergleichspreis"
        case \Preisgruppe.maxSort: return "Max-Gebot"
        case \Preisgruppe.anzahl: return "Art."
        default: return "Ordner"
        }
    }
    /// Neue Sortierung aus dem Klick bestimmen. alt: bisherige Sortierung, neu: was die Tabelle nach dem Klick meldet
    static func neueSortierung(alt: [KeyPathComparator<Preisgruppe>], neu: [KeyPathComparator<Preisgruppe>], mitAlt: Bool) -> [KeyPathComparator<Preisgruppe>] {
        guard let geklickt = neu.first else { return alt }
        let k = geklickt.keyPath
        func frisch() -> KeyPathComparator<Preisgruppe> { var c = geklickt; c.order = ersteRichtung(k); return c }
        func gedreht(_ c: KeyPathComparator<Preisgruppe>) -> KeyPathComparator<Preisgruppe> { var d = c; d.order = c.order == .forward ? .reverse : .forward; return d }
        if let erster = alt.first, erster.keyPath == k {
            return [gedreht(erster)] + (mitAlt ? Array(alt.dropFirst()) : [])
        }
        if mitAlt, !alt.isEmpty {
            var l = alt
            if let i = l.firstIndex(where: { $0.keyPath == k }) { l[i] = gedreht(l[i]) } else { l.append(frisch()) }
            return l
        }
        return [frisch()]
    }
    var sortierText: String {
        sortierung.map { Self.spaltenName($0.keyPath) + ($0.order == .forward ? " ↑" : " ↓") }.joined(separator: ", dann ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Preisgruppen pflegen, Artikeln eine Preisgruppe geben und Artikel nach Preisgruppe, Vergleichspreis und Status suchen. Die Ergebnisse erscheinen unten unter \"Lokale Treffer\".")
                .font(.caption).foregroundColor(.secondary)
            // Aufbau wie Lokale Suche (Wunsch Nutzer 14.11.2026): links immer die Gruppenliste, rechts entweder
            // "Artikel suchen" (Suche und Aktionen) oder "Gruppe bearbeiten", aktiv umgeschaltet
            HStack(alignment: .top, spacing: 16) {
                gruppenSpalte.frame(width: 410)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Picker("", selection: $z.pgModus) { ForEach(PGModus.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                    switch z.pgModus {
                    case .suchen: ScrollView { suchenBereich.padding(.trailing, 10) }   // drei Schritte sind höher als vorher
                    case .bearbeiten: bearbeitenBereich
                    }
                }.frame(minWidth: 560, alignment: .leading)
            }
        }
        .onAppear {
            if z.preisgruppen.isEmpty { z.ladePreisgruppen() }
            if !filterGesetzt, let l = z.ordner.first(where: { $0.istLaufend }) {
                // Vorgabe 6 oder ein gespeicherter Ordner, den es nicht mehr gibt: Laufend-Ordner (0 = alle Ordner bleibt)
                let f = z.preisFilter.ordnerId
                if f == 6 && !z.ordner.contains(where: { $0.id == 6 }) || (f != 0 && f != 6 && !z.ordner.contains(where: { $0.id == f })) { z.preisFilter.ordnerId = l.id }
                filterGesetzt = true
            }
            uebernehme()
        }
        .onChange(of: z.gewaehlteGruppe) { _, _ in uebernehme() }
        .sheet(isPresented: $zielOffen) {
            if let g = gewaehlt {
                ZielgruppeDialog(quelle: g) { ziel in zielOffen = false; DispatchQueue.main.async { rueckfrage = .zusammen(g.id, ziel) } }.environmentObject(z)
            }
        }
        .alert("Neue Preisgruppe", isPresented: $neuOffen) {
            TextField("Name", text: $neuName)
            Button("Abbrechen", role: .cancel) { }
            Button("Anlegen") { legeAn(neuName) }
        } message: { Text("Name der neuen Preisgruppe. Für das Verschieben muss ein Ordner genauso heißen.") }
        .alert("Vergleichspreise in die Historie", isPresented: $jahrOffen) {
            TextField("Zeitraum", text: $jahrText)
            Button("Abbrechen", role: .cancel) { }
            Button("Weiter") { rueckfrage = .jahr(jahrText.trimmingCharacters(in: .whitespaces)) }
        } message: { Text("Der aktuelle Vergleichspreis jeder Preisgruppe wird unter diesem Namen vorne in die Historie geschrieben, zum Beispiel einmal im Jahr.") }
        .alert(item: $rueckfrage) { r in
            switch r {
            case let .leeren(p, m):
                return Alert(title: Text("\(p ? "Vergleichspreis" : "")\(p && m ? " und " : "")\(m ? "Max-Gebot" : "") leeren?"),
                             message: Text("Betrifft \(z.pgNummern().count) Artikel (\(z.pgZiel.rawValue)). Jede Änderung steht mit altem Wert im Änderungsprotokoll."),
                             primaryButton: .destructive(Text("Leeren")) { z.pgLeeren(preis: p, max: m) }, secondaryButton: .cancel(Text("Abbrechen")))
            case .verschieben:
                return Alert(title: Text("In den Ordner der Preisgruppe verschieben?"),
                             message: Text("Geprüft werden \(z.pgNummern().count) Artikel (\(z.pgZiel.rawValue)). Verschoben werden die Artikel, deren Preisgruppe genauso heißt wie ein Ordner. Welche Artikel in der Liste stehen, bestimmt Schritt 1 (Suche)."),
                             primaryButton: .default(Text("Verschieben")) { z.pgVerschieben(.alle) }, secondaryButton: .cancel(Text("Abbrechen")))
            case .entfernen:
                return Alert(title: Text("Preisgruppe entfernen?"), message: Text("Betrifft \(z.pgNummern().count) Artikel (\(z.pgZiel.rawValue)). Vergleichspreis und Max-Gebot bleiben stehen."),
                             primaryButton: .destructive(Text("Entfernen")) { z.pgGruppeSetzen(z.pgNummern(), gruppe: nil) }, secondaryButton: .cancel(Text("Abbrechen")))
            case let .loeschen(id, n, k):
                return Alert(title: Text("Preisgruppe \"\(n)\" löschen?"),
                             message: Text((k == 0 ? "Die Preisgruppe hat keine Artikel." : "Bei \(k) Artikeln wird das Feld Preisgruppe geleert, ihr Vergleichspreis und Max-Gebot bleiben.") + " Vergleichspreis-Historie und Max-Gebot-Historie der Preisgruppe werden mit gelöscht. Jede Änderung steht im Änderungsprotokoll."),
                             primaryButton: .destructive(Text("Löschen")) { z.pgGruppeLoeschen(id) }, secondaryButton: .cancel(Text("Abbrechen")))
            case let .zusammen(von, nach):
                let v = z.preisgruppen.first { $0.id == von }, n = z.preisgruppen.first { $0.id == nach }
                return Alert(title: Text("\"\(v?.name ?? "")\" mit \"\(n?.name ?? "")\" zusammenführen?"),
                             message: Text("\(v?.anzahl ?? 0) Artikel bekommen die Preisgruppe \"\(n?.name ?? "")\". Vergleichspreis und Max-Gebot werden nur übernommen, wo sie leer sind. Fehlende Jahre der Vergleichspreis-Historie werden übernommen. Danach wird \"\(v?.name ?? "")\" gelöscht."),
                             primaryButton: .destructive(Text("Zusammenführen")) { z.pgZusammenfuehren(von: von, nach: nach) }, secondaryButton: .cancel(Text("Abbrechen")))
            case let .jahr(t):
                return Alert(title: Text("Vergleichspreise als \"\(t)\" in die Historie schreiben?"),
                             message: Text("Betrifft \(z.preisgruppen.filter { ($0.preisE4 ?? 0) > 0 }.count) Preisgruppen mit Vergleichspreis. Gibt es \"\(t)\" bei einer Preisgruppe schon, wird nur dieser Wert ersetzt."),
                             primaryButton: .default(Text("Schreiben")) { if !t.isEmpty { z.pgPreiseInHistorie(t); uebernehme() } }, secondaryButton: .cancel(Text("Abbrechen")))
            }
        }
    }

    // Spalte 1: Gruppenliste
    var gruppenSpalte: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Preisgruppen").font(.headline)
                TextField("Preisgruppe suchen", text: $suche).frame(width: 180)
                Spacer()
                Text("\(gefiltert.count) von \(z.preisgruppen.count)").font(.caption).foregroundColor(.secondary)
            }
            Table(gefiltert, selection: $z.gewaehlteGruppe, sortOrder: $sortierung) {
                TableColumn("Preisgruppe", value: \Preisgruppe.nameSort) { (g: Preisgruppe) in Text(g.name).help(g.name) }.width(min: 70, ideal: 86, max: 200)
                TableColumn("Vergleichspreis", value: \Preisgruppe.preisSort) { (g: Preisgruppe) in Text(PG.text(g.preisE4) + (g.preisE4 != nil && g.waehrung != "EUR" ? " " + g.waehrung : "")).frame(maxWidth: .infinity, alignment: .trailing) }.width(96)
                TableColumn("Max-Gebot", value: \Preisgruppe.maxSort) { (g: Preisgruppe) in Text(PG.text(g.maxE4)).frame(maxWidth: .infinity, alignment: .trailing) }.width(66)
                TableColumn("Art.", value: \Preisgruppe.anzahl) { (g: Preisgruppe) in Text("\(g.anzahl)").frame(maxWidth: .infinity, alignment: .trailing) }.width(40)
                TableColumn("Ordner", value: \Preisgruppe.ordnerSort) { (g: Preisgruppe) in Text(g.ordnerId == nil ? "" : "✓").frame(maxWidth: .infinity, alignment: .center).help(g.ordnerId == nil ? "kein Ordner mit gleichem Namen" : "Ordner mit gleichem Namen vorhanden") }.width(44)
            }
            .contextMenu(forSelectionType: Int64.self) { _ in } primaryAction: { ids in if let id = ids.first { z.pgArtikelDerGruppe(id) } }
            .onChange(of: sortierung) { alt, neu in
                if let s = selbstGesetzt, s == neu { selbstGesetzt = nil; return }
                let r = Self.neueSortierung(alt: alt, neu: neu, mitAlt: NSEvent.modifierFlags.contains(.option))
                if r != neu { selbstGesetzt = r; sortierung = r }
            }
            .frame(height: 250)
            Text("Sortiert nach \(sortierText). Klick auf Spaltenkopf sortiert, nochmal Klick dreht um, mit Wahltaste (alt) weitere Spalte dazu.")
                .font(.caption2).foregroundColor(.secondary).lineLimit(2)
            HStack(spacing: 6) {
                Button { if let g = gewaehlt { z.pgArtikelDerGruppe(g.id) } } label: { Label("Artikel anzeigen", systemImage: "list.bullet") }
                    .disabled(gewaehlt == nil).help("Alle Artikel dieser Preisgruppe unten anzeigen, egal welcher Ordner oder Status (auch per Doppelklick auf die Preisgruppe)")
                Button("Zusammenführen…") { zielOffen = true }.disabled(gewaehlt == nil)
                    .help("Alle Artikel dieser Preisgruppe in eine andere Preisgruppe übernehmen und diese Preisgruppe danach löschen")
            }
            HStack(spacing: 6) {
                Button("Neue Preisgruppe…") { neuName = suche; neuOffen = true }
                Button("Löschen…") { if let g = gewaehlt { rueckfrage = .loeschen(g.id, g.name, g.anzahl) } }
                    .disabled(gewaehlt == nil).help("Preisgruppe löschen; bei ihren Artikeln wird das Feld Preisgruppe geleert")
                Spacer()
                Button("Alle archivieren…") { jahrOffen = true }.help("Aktuelle Vergleichspreise aller Preisgruppen unter einer Bezeichnung (z. B. Preis 2026) in die Vergleichspreis-Historie schreiben")
            }
        }
    }

    // Rechts, Modus "Gruppe bearbeiten": Felder links, Preis-Historie in zwei Spalten rechts, ohne Scrollen
    var bearbeitenBereich: some View {
        Group {
            if let g = gewaehlt {
                VStack(alignment: .leading, spacing: 10) {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            Text("Name")
                            HStack(spacing: 8) {
                                TextField("Name", text: $name).frame(width: 220)
                                Spacer(minLength: 12)
                                Button("Verwerfen") { uebernehme() }
                                Button("Speichern") { speichere(g) }.keyboardShortcut("s", modifiers: .command)
                            }
                        }
                        GridRow { Text("Vergleichspreis"); betragZeile(.vergleich, betrag: $preis, waehrung: $waehrung, bezeichnung: $bezeichnung) }
                        GridRow { Text("Max-Gebot"); betragZeile(.max, betrag: $maxGebot, waehrung: $maxWaehrung, bezeichnung: $maxBezeichnung) }
                        GridRow {
                            Text("Artikel")
                            HStack(spacing: 18) {
                                Text("\(g.anzahl)")
                                Text("Ordner:").foregroundColor(.secondary)
                                Text(g.ordnerId.flatMap { id in z.ordner.first { $0.id == id }?.name } ?? "kein Ordner mit gleichem Namen")
                                    .foregroundColor(g.ordnerId == nil ? .orange : .primary)
                                    .help("Verschieben in den Ordner der Preisgruppe geht nur, wenn ein Ordner genauso heißt")
                            }
                        }
                    }
                    Divider()
                    Picker("", selection: $histArt) { ForEach(PGArt.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 360)
                    let liste = histArt == .vergleich ? historie : maxHistorie
                    if liste.isEmpty {
                        // Aktuellen Wert auch bei leerer Historie zeigen (Rückfrage Nutzer 17.11.2026, Beosound5 Max-Gebot 1.727,50)
                        let aktuell = histArt == .vergleich ? g.preisE4 : g.maxE4
                        if aktuell != nil {
                            Text("Aktueller \(histArt.name): \(PG.text(aktuell)) \(histArt == .vergleich ? g.waehrung : g.maxWaehrung). Er steht oben im Feld \(histArt.name) und wird dort geändert, danach Speichern.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text((histArt == .max ? "BayWotch kannte nur einen Max-Gebot-Wert ohne Historie. " : "") + "Noch keine Einträge. \"+ Eintrag hinzufügen\" in der Zeile \(histArt.name) übernimmt Betrag und Bezeichnung als neuen Eintrag.")
                            .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                            ForEach(Array(stride(from: 0, to: liste.count, by: 3)), id: \.self) { i in
                                GridRow {
                                    historieZelle(i)
                                    if i + 1 < liste.count { historieZelle(i + 1) } else { leer3 }
                                    if i + 2 < liste.count { historieZelle(i + 2) } else { leer3 }
                                }
                            }
                        }
                    }
                }
                .confirmationDialog("\(frageArt.name) ändern", isPresented: $preisFrage, titleVisibility: .visible) {
                    Button("Archivieren") { bestaetige(.archivieren) }
                    Button("Überschreiben") { bestaetige(.ueberschreiben) }
                    Button("Löschen", role: .destructive) { bestaetige(.loeschen) }
                    Button("Abbrechen", role: .cancel) { wartend = nil; entschieden = [] }
                } message: { Text(preisFrageText(g)) }
            } else {
                Text("Links eine Preisgruppe wählen.").foregroundColor(.secondary).padding(.top, 6)
            }
        }
    }
    @ViewBuilder private var leer3: some View {
        Color.clear.frame(width: 1, height: 1); Color.clear.frame(width: 1, height: 1); Color.clear.frame(width: 1, height: 1)
    }
    /// Zeile Betrag, Währung, Bezeichnung und "+ Eintrag hinzufügen" (übernimmt Betrag und Bezeichnung als neuen Eintrag oben in die Historie)
    private func betragZeile(_ art: PGArt, betrag: Binding<String>, waehrung: Binding<String>, bezeichnung: Binding<String>) -> some View {
        HStack(spacing: 6) {
            TextField("leer", text: betrag).frame(width: 100)
            Picker("Währung", selection: waehrung) { ForEach(waehrungsCodes(waehrung.wrappedValue), id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 76)
            TextField(art == .vergleich ? "z. B. Preis 2025" : "z. B. Max 2025", text: bezeichnung).frame(width: 130)
                .help("Bezeichnung; unter diesem Namen kommt der Wert beim Archivieren oder mit \"+ Eintrag hinzufügen\" in die \(art.rawValue)")
            Button { eintragHinzufuegen(art, betrag.wrappedValue, bezeichnung.wrappedValue) } label: { Label("Eintrag hinzufügen", systemImage: "plus") }
                .help("Betrag und Bezeichnung dieser Zeile als neuen Eintrag oben in die \(art.rawValue) übernehmen (wirksam mit Speichern)")
        }
    }
    private func eintragHinzufuegen(_ art: PGArt, _ betrag: String, _ titel: String) {
        histArt = art
        let t = titel.trimmingCharacters(in: .whitespaces)
        var l = art == .vergleich ? historie : maxHistorie
        if !t.isEmpty, let i = l.firstIndex(where: { $0.0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(t) == .orderedSame }) {
            l[i].2 = betrag
            z.status = "\"\(t)\" steht schon in der \(art.rawValue); Betrag dort ersetzt (wirksam mit Speichern)"
        } else {
            l.insert((t, -1, betrag), at: 0)
            z.status = "Eintrag oben in der \(art.rawValue) hinzugefügt (wirksam mit Speichern)"
        }
        if art == .vergleich { historie = l } else { maxHistorie = l }
    }
    @ViewBuilder private func historieZelle(_ i: Int) -> some View {
        let art = histArt
        TextField("Bezeichnung", text: Binding(get: { liste(art).indices.contains(i) ? liste(art)[i].0 : "" }, set: { setze(art, i) { $0.0 = $1 }($0) })).frame(width: 96)
        TextField("leer", text: Binding(get: { liste(art).indices.contains(i) ? liste(art)[i].2 : "" }, set: { setze(art, i) { $0.2 = $1 }($0) })).frame(width: 72)
        // Währung des Eintrags (gespeichert oder, bei neuen Einträgen, die aktuelle der Gruppe)
        Text(liste(art).indices.contains(i) ? (histWaehrung[art]?[PG.schluessel(liste(art)[i].0)] ?? (art == .vergleich ? waehrung : maxWaehrung)) : "")
            .font(.caption).foregroundColor(.secondary).frame(width: 30, alignment: .leading)
        Button { if art == .vergleich { if historie.indices.contains(i) { historie.remove(at: i) } } else if maxHistorie.indices.contains(i) { maxHistorie.remove(at: i) } } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless).help("Eintrag entfernen (wirksam mit Speichern)")
    }
    private func liste(_ art: PGArt) -> [(String, Int, String)] { art == .vergleich ? historie : maxHistorie }
    private func setze(_ art: PGArt, _ i: Int, _ f: @escaping (inout (String, Int, String), String) -> Void) -> (String) -> Void {
        { wert in
            if art == .vergleich { if historie.indices.contains(i) { f(&historie[i], wert) } }
            else if maxHistorie.indices.contains(i) { f(&maxHistorie[i], wert) }
        }
    }
    func waehrungsCodes(_ aktuell: String) -> [String] {
        let l = Set(z.waehrungen.values.map(\.code) + ["EUR", aktuell])
        return ["EUR"] + l.filter { $0 != "EUR" }.sorted()
    }

    // Rechts, Modus "Artikel suchen". Neu aufgebaut 20.11.2026 (Wunsch Nutzer, Bild 319): drei Schritte
    // 1 Welche Artikel suchen? 2 Für welche Artikel gilt die Aktion? 3 Was soll passieren?
    private func schritt(_ n: Int, _ titel: String) -> some View {
        HStack(spacing: 8) {
            Text("\(n)").font(.headline).foregroundColor(.white).frame(width: 22, height: 22).background(Circle().fill(Color.accentColor))
            Text(titel).font(.headline)
        }
    }
    private func kasten<I: View>(_ titel: String, @ViewBuilder _ inhalt: () -> I) -> some View {
        GroupBox(label: Text(titel).font(.subheadline.bold())) { inhalt().frame(maxWidth: .infinity, alignment: .leading).padding(4) }
    }
    var suchenBereich: some View {
        let markiert = z.pgNummern(.markiert).count, alle = z.pgNummern(.alle).count
        return VStack(alignment: .leading, spacing: 10) {
            schritt(1, "Welche Artikel suchen?")
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    kasten("Wo") {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Ordner", selection: $z.preisFilter.ordnerId) {
                                Text("alle Ordner").tag(Int64(0))
                                ForEach(z.ordnerBaum, id: \.0.id) { (o, t) in Text(String(repeating: "   ", count: t) + o.name).tag(o.id) }
                            }.labelsHidden().frame(width: 230)
                            Toggle("inklusive Unterordner", isOn: $z.preisFilter.inklUnterordner).toggleStyle(.checkbox)
                        }
                    }
                    kasten("Status und Zeitraum") {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Status", selection: $z.preisFilter.status) { ForEach(PGStatus.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 230)
                            HStack(spacing: 4) {
                                Toggle("beendet vor", isOn: $z.preisFilter.endeAktiv).toggleStyle(.checkbox)
                                Group {
                                    TextField("", text: $z.preisFilter.endeVon).frame(width: 36); Text("bis")
                                    TextField("", text: $z.preisFilter.endeBis).frame(width: 36); Text("Tagen").foregroundColor(.secondary)
                                }.disabled(!z.preisFilter.endeAktiv)
                            }
                        }
                    }
                }.frame(width: 270)
                kasten("Preisgruppe") {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        GridRow {
                            Text("Preisgruppe")
                            Picker("Preisgruppe", selection: $z.preisFilter.gruppe) { ForEach(PGGruppe.allCases) { Text($0 == .gewaehlt ? "links gewählte" + (gewaehlt.map { " (\($0.name))" } ?? "") : $0.rawValue).tag($0) } }
                                .labelsHidden().frame(width: 190)
                        }
                        GridRow { Text("Vergleichspreis"); Picker("Vergleichspreis", selection: $z.preisFilter.preis) { ForEach(PGBelegt.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 100) }
                        GridRow { Text("Max-Gebot"); Picker("Max-Gebot", selection: $z.preisFilter.max) { ForEach(PGBelegt.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 100) }
                        GridRow {
                            Text("Ersparnis")
                            HStack(spacing: 4) {
                                TextField("von", text: $z.preisFilter.ersparnisVon).frame(width: 46); Text("bis")
                                TextField("bis", text: $z.preisFilter.ersparnisBis).frame(width: 46); Text("%").foregroundColor(.secondary)
                            }
                        }
                        GridRow { Text(""); Toggle("Gebot über Max-Gebot", isOn: $z.preisFilter.gebotUeberMax).toggleStyle(.checkbox) }
                    }
                }
            }
            HStack(spacing: 8) {
                Button { z.pgFiltern() } label: { Label("Artikel anzeigen", systemImage: "magnifyingglass") }
                    .controlSize(.large).keyboardShortcut(.defaultAction)
                Button("Zurücksetzen") {
                    var f = PreisFilter(); f.ordnerId = z.ordner.first(where: { $0.istLaufend })?.id ?? 6; z.preisFilter = f
                }.help("Vorgabe: 00 Laufend, verkauft, beendet vor 7 bis 14 Tagen, ohne Preisgruppe")
                if z.modus == .lokal { Text("\(z.lokal.count) Artikel unten in \"Lokale Treffer\"").foregroundColor(.secondary) }
            }
            Divider()
            schritt(2, "Für welche Artikel gilt die Aktion?")
            HStack(spacing: 10) {
                Picker("", selection: $z.pgZiel) {
                    Text("markierte (\(markiert))").tag(PGZiel.markiert)
                    Text("alle in der Liste (\(alle))").tag(PGZiel.alle)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                Text("gespeicherte Artikel der Liste unten").font(.caption).foregroundColor(.secondary)
            }
            Divider()
            schritt(3, "Was soll passieren?")
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Preisgruppe").foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        if let g = gewaehlt {
                            Button("Preisgruppe \"\(g.name)\" zuweisen") { z.pgGruppeSetzen(z.pgNummern(), gruppe: g.id) }
                                .help("Die links in der Liste gewählte Preisgruppe zuweisen. Vergleichspreis und Max-Gebot werden nur übernommen, wo sie beim Artikel leer sind")
                            Text("(links gewählt)").font(.caption).foregroundColor(.secondary)
                        } else {
                            Button("Preisgruppe zuweisen") {}.disabled(true)
                            Text("Links eine Preisgruppe wählen").font(.caption).foregroundColor(.orange)
                        }
                        Button("Preisgruppe entfernen …") { rueckfrage = .entfernen }
                    }
                }
                GridRow {
                    Text("Preise").foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        Button("Preise aus der Preisgruppe übernehmen (nur leere Felder)") { z.pgPreiseUebernehmen() }
                            .help("Vergleichspreis und Max-Gebot der Preisgruppe eintragen, nur wo sie beim Artikel leer sind")
                        Menu("Preise leeren …") {
                            Button("Vergleichspreis leeren") { rueckfrage = .leeren(true, false) }
                            Button("Max-Gebot leeren") { rueckfrage = .leeren(false, true) }
                            Button("Vergleichspreis und Max-Gebot leeren") { rueckfrage = .leeren(true, true) }
                        }.fixedSize()
                    }
                }
                GridRow {
                    Text("Ordner").foregroundColor(.secondary)
                    Button("In den Ordner der Preisgruppe verschieben …") { rueckfrage = .verschieben }
                        .help("Artikel in den Ordner verschieben, der genauso heißt wie ihre Preisgruppe")
                }
            }
        }
    }

    private func uebernehme() {
        guard let g = gewaehlt, let db = z.db else {
            name = ""; preis = ""; maxGebot = ""; historie = []; maxHistorie = []; bezeichnung = ""; maxBezeichnung = ""; waehrung = "EUR"; maxWaehrung = "EUR"; return
        }
        name = g.name; preis = PG.text(g.preisE4); maxGebot = PG.text(g.maxE4)
        waehrung = g.waehrung; bezeichnung = g.bezeichnung ?? ""; maxWaehrung = g.maxWaehrung; maxBezeichnung = g.maxBezeichnung ?? ""
        let hv = (try? db.preisHistorie(g.id)) ?? [], hm = (try? db.preisHistorie(g.id, art: .max)) ?? []
        historie = hv.map { ($0.zeitraum, $0.reihenfolge, PG.text($0.preisE4)) }
        maxHistorie = hm.map { ($0.zeitraum, $0.reihenfolge, PG.text($0.preisE4)) }
        func karte(_ l: [GruppenPreisStand]) -> [String: String] { Dictionary(l.compactMap { e in e.waehrung.map { (PG.schluessel(e.zeitraum), $0) } }, uniquingKeysWith: { a, _ in a }) }
        histWaehrung = [.vergleich: karte(hv), .max: karte(hm)]
    }
    enum PreisWahl { case ueberschreiben, archivieren, loeschen }
    private func standardBezeichnung(_ art: PGArt) -> String { (art == .vergleich ? "Preis " : "Max ") + "\(Calendar(identifier: .gregorian).component(.year, from: Date()))" }
    private func altWerte(_ g: Preisgruppe, _ art: PGArt) -> (Int64?, String, String?) {
        art == .vergleich ? (g.preisE4, g.waehrung, g.bezeichnung) : (g.maxE4, g.maxWaehrung, g.maxBezeichnung)
    }
    private func preisFrageText(_ g: Preisgruppe) -> String {
        let (a, w, b) = altWerte(g, frageArt)
        let alt = PG.text(a) + " " + w + ((b ?? "").isEmpty ? "" : " (" + b! + ")")
        let n = wartend.map { frageArt == .vergleich ? ($0.0.preisE4, $0.0.waehrung) : ($0.0.maxE4, $0.0.maxWaehrung) }
        let neu = n.flatMap { $0.0 }.map { PG.text($0) + " " + n!.1 } ?? "leer"
        let archivName = (b ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? standardBezeichnung(frageArt) : b!
        return "Bisher \(alt), neu \(neu).\n\n"
            + "Archivieren: der bisherige Wert kommt als \"\(archivName)\" in die \(frageArt.rawValue), der neue gilt.\n"
            + "Überschreiben: der neue Wert ersetzt den bisherigen, nichts wird archiviert.\n"
            + "Löschen: der \(frageArt.name) wird geleert, der neue Wert verworfen."
    }

    private func speichere(_ g: Preisgruppe) {
        var n = g
        n.name = name; n.waehrung = waehrung; n.bezeichnung = bezeichnung; n.maxWaehrung = maxWaehrung; n.maxBezeichnung = maxBezeichnung
        switch PG.betrag(preis) { case .success(let v): n.preisE4 = v; case .failure(let e): z.fehler = e.localizedDescription; return }
        switch PG.betrag(maxGebot) { case .success(let v): n.maxE4 = v; case .failure(let e): z.fehler = e.localizedDescription; return }
        // Bestehende Einträge behalten ihre gespeicherte Währung, neue bekommen beim Speichern die aktuelle Währung der Gruppe
        func stand(_ l: [(String, Int, String)], _ art: PGArt) -> [GruppenPreisStand]? {
            var h: [GruppenPreisStand] = []
            for (i, e) in l.enumerated() {
                if e.0.trimmingCharacters(in: .whitespaces).isEmpty && e.2.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                switch PG.betrag(e.2) {
                case .success(let v): h.append(GruppenPreisStand(zeitraum: e.0, reihenfolge: i, preisE4: v, waehrung: histWaehrung[art]?[PG.schluessel(e.0)]))
                case .failure(let e): z.fehler = e.localizedDescription; return nil }
            }
            return h
        }
        guard let h = stand(historie, .vergleich), let mh = stand(maxHistorie, .max) else { return }
        wartend = (n, h, mh); entschieden = []
        weiter()
    }
    /// Nacheinander fragen: erst Vergleichspreis, dann Max-Gebot, jeweils nur wenn vorher ein Wert da war und er sich ändert
    private func weiter() {
        guard let (n, h, mh) = wartend, let g = gewaehlt else { return }
        for art in PGArt.allCases where !entschieden.contains(art) {
            let alt = art == .vergleich ? g.preisE4 : g.maxE4
            let neu = art == .vergleich ? n.preisE4 : n.maxE4
            if alt != nil && neu != alt { frageArt = art; preisFrage = true; return }
        }
        wartend = nil; entschieden = []
        schreibe(n, h, mh)
    }
    private func bestaetige(_ w: PreisWahl) {
        guard var (n, h, mh) = wartend, let g = gewaehlt else { return }
        let art = frageArt
        let (altBetrag, altWaehrung, altTitel) = altWerte(g, art)
        switch w {
        case .ueberschreiben: break
        case .loeschen:
            if art == .vergleich { n.preisE4 = nil; n.bezeichnung = nil } else { n.maxE4 = nil; n.maxBezeichnung = nil }
        case .archivieren:
            let titel = (altTitel ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? standardBezeichnung(art) : altTitel!.trimmingCharacters(in: .whitespaces)
            var l = art == .vergleich ? h : mh
            // Archivieren mit der bisherigen Währung (15.11.2026), auch wenn die Gruppe jetzt eine andere hat
            if let i = l.firstIndex(where: { $0.zeitraum.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(titel) == .orderedSame }) { l[i].preisE4 = altBetrag; l[i].waehrung = altWaehrung }
            else { l.insert(GruppenPreisStand(zeitraum: titel, reihenfolge: -1, preisE4: altBetrag, waehrung: altWaehrung), at: 0) }
            if art == .vergleich { h = l } else { mh = l }
            // gleiche Bezeichnung für den neuen Wert wäre missverständlich: dann leeren, damit eine neue eingetragen wird
            let neuTitel = (art == .vergleich ? n.bezeichnung : n.maxBezeichnung) ?? ""
            if neuTitel.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(titel) == .orderedSame {
                if art == .vergleich { n.bezeichnung = nil } else { n.maxBezeichnung = nil }
            }
        }
        wartend = (n, h, mh); entschieden.insert(art)
        DispatchQueue.main.async { weiter() }
    }
    private func schreibe(_ n: Preisgruppe, _ h: [GruppenPreisStand], _ mh: [GruppenPreisStand]) {
        guard let db = z.db else { return }
        do { try db.speicherePreisgruppe(n, historie: h, maxHistorie: mh); z.ladePreisgruppen(); uebernehme(); z.status = "Preisgruppe \"\(n.name)\" gespeichert" }
        catch { z.fehler = error.localizedDescription }
    }
    private func legeAn(_ n: String) {
        guard let db = z.db else { return }
        do { let id = try db.neuePreisgruppe(n); z.ladePreisgruppen(); suche = ""; z.gewaehlteGruppe = id; z.status = "Preisgruppe \"\(n)\" angelegt" }
        catch { z.fehler = error.localizedDescription }
    }
}

// MARK: Dialoge aus der Artikelliste

struct GruppenDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let auftrag: GruppenAuftrag
    @State private var suche = ""
    @State private var auswahl: Int64?
    @FocusState private var fokus: Bool
    var gefiltert: [Preisgruppe] {
        let s = suche.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? z.preisgruppen : z.preisgruppen.filter { $0.name.localizedCaseInsensitiveContains(s) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preisgruppe wählen").font(.headline)
            Text(auftrag.nummern.count == 1 ? "für Artikel \(auftrag.nummern[0])" : "für \(auftrag.nummern.count) markierte Artikel").font(.callout).foregroundColor(.secondary)
            TextField("Preisgruppe suchen", text: $suche).focused($fokus)
            List(gefiltert, selection: $auswahl) { g in
                HStack { Text(g.name); Spacer(); Text(PG.text(g.preisE4)).foregroundColor(.secondary) }.tag(g.id)
            }
            .contextMenu(forSelectionType: Int64.self) { _ in } primaryAction: { ids in if let id = ids.first { setze(id) } }
            .frame(height: 300)
            let s = suche.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty && !z.preisgruppen.contains(where: { $0.name.caseInsensitiveCompare(s) == .orderedSame }) {
                Button("\"\(s)\" als neue Preisgruppe anlegen und zuweisen") {
                    guard let db = z.db else { return }
                    do { let id = try db.neuePreisgruppe(s); z.ladePreisgruppen(); setze(id) } catch { z.fehler = error.localizedDescription }
                }
            }
            Text("Vergleichspreis und Max-Gebot werden aus der Preisgruppe nur übernommen, wenn sie beim Artikel leer sind.").font(.caption).foregroundColor(.secondary)
            HStack {
                Button("Preisgruppe entfernen") { z.pgGruppeSetzen(auftrag.nummern, gruppe: nil); dismiss() }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zuweisen") { if let a = auswahl { setze(a) } }.keyboardShortcut(.defaultAction).disabled(auswahl == nil)
            }
        }
        .padding().frame(width: 440)
        .onAppear { fokus = true; if auftrag.nummern.count == 1, let g = z.aktuelleListe.first(where: { $0.nummer == auftrag.nummern[0] })?.gruppe { auswahl = z.preisgruppen.first { $0.name == g }?.id } }
    }
    private func setze(_ id: Int64) { z.pgGruppeSetzen(auftrag.nummern, gruppe: id); dismiss() }
}

struct BetragDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let auftrag: BetragAuftrag
    @State private var text = ""
    @State private var waehrung = "EUR"
    @FocusState private var fokus: Bool
    var titel: String { auftrag.feld == "preis" ? "Vergleichspreis" : "Max-Gebot" }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titel).font(.headline)
            Text(auftrag.nummern.count == 1 ? "für Artikel \(auftrag.nummern[0])" : "für \(auftrag.nummern.count) markierte Artikel").font(.callout).foregroundColor(.secondary)
            HStack {
                TextField("leer", text: $text).frame(width: 120).focused($fokus)
                // Währung des Betrags (15.11.2026); vorher fest "€"
                Picker("", selection: $waehrung) { ForEach(["EUR"] + Set(z.waehrungen.values.map(\.code) + [auftrag.waehrung]).filter { $0 != "EUR" }.sorted(), id: \.self) { Text($0).tag($0) } }
                    .labelsHidden().frame(width: 80)
            }
            Text("Leer lassen und Speichern leert das Feld. Jede Änderung steht im Änderungsprotokoll.").font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern") {
                    switch PG.betrag(text) {
                    case .success(let v): z.speichereBetrag(auftrag, v, waehrung: waehrung); dismiss()
                    case .failure(let e): z.fehler = e.localizedDescription
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding().frame(width: 320)
        .onAppear { text = PG.text(auftrag.wert); waehrung = auftrag.waehrung; fokus = true }
    }
}


/// Zielgruppe für "Zusammenführen mit…" wählen
struct ZielgruppeDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let quelle: Preisgruppe
    let gewaehlt: (Int64) -> Void
    @State private var suche = ""
    @State private var auswahl: Int64?
    var gefiltert: [Preisgruppe] {
        let s = suche.trimmingCharacters(in: .whitespaces)
        let l = z.preisgruppen.filter { $0.id != quelle.id }
        return s.isEmpty ? l : l.filter { $0.name.localizedCaseInsensitiveContains(s) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Zusammenführen").font(.headline)
            Text("Die \(quelle.anzahl) Artikel von \"\(quelle.name)\" kommen in die Preisgruppe:").font(.callout).foregroundColor(.secondary)
            TextField("Preisgruppe suchen", text: $suche)
            List(gefiltert, selection: $auswahl) { g in
                HStack { Text(g.name); Spacer(); Text(PG.text(g.preisE4)).foregroundColor(.secondary); Text("\(g.anzahl)").foregroundColor(.secondary).frame(width: 40, alignment: .trailing) }.tag(g.id)
            }
            .contextMenu(forSelectionType: Int64.self) { _ in } primaryAction: { ids in if let id = ids.first { gewaehlt(id) } }
            .frame(height: 280)
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Weiter") { if let a = auswahl { gewaehlt(a) } }.keyboardShortcut(.defaultAction).disabled(auswahl == nil)
            }
        }
        .padding().frame(width: 440)
        .onAppear { suche = String(quelle.name.prefix(6)) }
    }
}
