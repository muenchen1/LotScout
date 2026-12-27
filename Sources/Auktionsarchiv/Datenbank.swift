import Foundation
import SQLite3

/// Zugriff auf die Prototyp-Kopie der SQLite-Datenbank.
/// Geldbetraege liegen als ganze Zahl in 1/10000 der jeweiligen Waehrung vor.
final class Datenbank {
    private var db: OpaquePointer?
    let pfad: String
    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static let ordnerGeloescht: Int64 = 1
    static let ordnerIgnorieren: Int64 = 2

    /// Rohe Verbindung (für die SQLite Backup-Schnittstelle in Sicherung.swift)
    var verbindung: OpaquePointer? { db }

    init(pfad: String, nurLesen: Bool = false) throws {
        self.pfad = pfad
        guard FileManager.default.fileExists(atPath: pfad) else {
            throw Fehler("Datenbank nicht gefunden: \(pfad)")
        }
        if sqlite3_open_v2(pfad, &db, nurLesen ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE, nil) != SQLITE_OK {
            throw Fehler("Datenbank kann nicht geoeffnet werden")
        }
        // Kurze Sperren durch ein anderes Programm abwarten statt sofort "database is locked" (15.11.2026)
        sqlite3_busy_timeout(db, 10_000)
        if nurLesen { return }   // nur zum Prüfen und Zählen (Sicherungen), keine Schemaergänzungen
        // Datenbank bei Updates behalten (Entscheidung Nutzer 22.11.2026): Schemastand in PRAGMA user_version.
        // Neuere Datenbank als dieses Programm: nicht anfassen. Ältere: zuerst Sicherung, dann nur ergänzen (nie löschen), dann Stand setzen.
        let stand = schemaStand()
        if stand > Datenbank.schemaVersion {
            sqlite3_close(db); db = nil
            throw Fehler("Diese Datenbank wurde mit einer neueren LotScout-Fassung bearbeitet (Schemastand \(stand), dieses Programm kennt \(Datenbank.schemaVersion)). Bitte die neuere Fassung verwenden. Die Datenbank wurde nicht verändert.")
        }
        if stand < Datenbank.schemaVersion, hatArtikel() {
            try sichereVorUpdate(von: stand)
        }
        try ausfuehren("""
            CREATE TABLE IF NOT EXISTS aenderungsprotokoll (zeitpunkt TEXT NOT NULL, article_no TEXT NOT NULL, feld TEXT NOT NULL, alt TEXT, neu TEXT);
            CREATE TABLE IF NOT EXISTS ereignisprotokoll (zeitpunkt TEXT NOT NULL, art TEXT NOT NULL, text TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS api_protokoll (zeitpunkt TEXT NOT NULL, aufruf TEXT NOT NULL, status INTEGER);
            CREATE INDEX IF NOT EXISTS ix_suchmaske_ordner ON suchmaske(folder_id);
            """)
        // Neue Spalte fuer die eBay-Kaufoptionen (Auktion, Festpreis, Preisvorschlag); Fehler, wenn schon vorhanden, wird ignoriert.
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN kaufoptionen TEXT")
        try? ausfuehren("CREATE TABLE IF NOT EXISTS geloeschte_ordnernummer (id INTEGER PRIMARY KEY, zeitpunkt TEXT)")
        // Weitere Bilder und Artikelmerkmale (JSON), eigene Tabelle statt neuer Spalten in artikel.
        // Land (ISO-Code) und Kategoriepfad aus der Browse API für von der App gespeicherte Artikel (10.11.2026)
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN land_iso TEXT")
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN kategorie_pfad TEXT")
        // Versandziel als Text aus der Browse API (shipToLocations), 15.11.2026; BayWotch-Feld shipping_to bleibt unverändert
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN versand_nach TEXT")
        // Neu bei eBay (Browse API, 15.11.2026): Mindestgebot und Zahl der Bieter
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN mindestgebot_e4 INTEGER")
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN bieter INTEGER")
        try? ausfuehren("CREATE TABLE IF NOT EXISTS artikel_extra (article_no TEXT PRIMARY KEY, bilder TEXT, merkmale TEXT, geladen TEXT)")
        // Angenommenes Ende (Korrektur 15.11.2026, Prüfbericht Codex Befund C): 1 = nur angenommen (eBay liefert den Artikel nicht mehr),
        // nicht von eBay bestätigt. Beim Anlegen der Spalte die bisherigen Fälle aus dem Ereignisprotokoll nachtragen.
        if (try? ausfuehren("ALTER TABLE artikel ADD COLUMN ende_angenommen INTEGER")) != nil { markiereAngenommeneEnden() }
        // Währung von Vergleichspreis und Max-Gebot am Artikel (Korrektur 15.11.2026, Prüfbericht Codex Befund B). NULL = EUR
        // (Annahme für die aus Access übernommenen Werte, feldinfo; alle 217 Gruppen standen am 15.11.2026 auf EUR).
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN neupreis_waehrung TEXT")
        try? ausfuehren("ALTER TABLE artikel ADD COLUMN max_gebot_waehrung TEXT")
        // Ordnereigenschaft "Beim Aufräumen nicht anfassen" (20.11.2026): 1 = Ordner und Unterordner werden von
        // "Beendete, nicht verkaufte nach Gelöschte Objekte" ausgenommen
        try? ausfuehren("ALTER TABLE ordner ADD COLUMN aufraeumen_schutz INTEGER")
        // Preis- und Mengenhistorie (15.11.2026; seit 27.12.2026 alle Angebote, PreisMengenHistorie.swift)
        richtePreisMengenHistorieEin()
        // Schemastand 2 (22.11.2026, Wunsch Nutzer): Zustand einheitlich Neu (1), Gebraucht (2), Ersatzteil (11) wie die eBay-Hauptgruppen.
        // BayWotch-Codes, belegt durch Abruf laufender Artikel bei eBay: 4 = Neu: Sonstige (1500) -> Neu; 3 = Refurbished (2010/2020),
        // 6 = Zertifiziert Refurbished (2000), 7 = vom Verkäufer generalüberholt (2500), 8 = Sehr gut (4000), 9 = Gut (5000),
        // 10 = Akzeptabel (Vermutung, nicht geprüft: 6000) -> Gebraucht; 0 = ohne Angabe -> leer. Sicherung vorher (sichereVorUpdate).
        if stand < 2 {
            var n: Int64 = 0
            _ = try? abfrage("SELECT count(*) FROM artikel WHERE condition IN (0,3,4,5,6,7,8,9,10)") { st in n = sqlite3_column_int64(st, 0) }
            if n > 0 {
                try ausfuehren("UPDATE artikel SET condition = CASE WHEN condition = 4 THEN 1 WHEN condition IN (3,5,6,7,8,9,10) THEN 2 ELSE NULL END WHERE condition IN (0,3,4,5,6,7,8,9,10)")
                ereignis("Datenbank", "Zustand vereinheitlicht: \(n) Artikel mit alten BayWotch-Codes auf Neu, Gebraucht oder leer gesetzt")
            }
        }
        if stand < Datenbank.schemaVersion {
            try ausfuehren("PRAGMA user_version = \(Datenbank.schemaVersion)")
            if stand > 0 || hatArtikel() { ereignis("Datenbank", "Schemastand von \(stand) auf \(Datenbank.schemaVersion) angehoben (Tabellen und Spalten nur ergänzt; gewollte Datenänderungen stehen als eigene Ereignisse)") }
        }
    }

    /// Schemastand dieser Programmfassung. REGEL (22.11.2026): Jede Schemaänderung ist eine reine Ergänzung (neue Tabelle,
    /// neue Spalte, neuer Index; idempotent, oben in init), nie Löschen oder Umbenennen. Mit jeder Ergänzung diese Zahl um 1 erhöhen.
    /// 1 = Stand 22.11.2026 (alle Ergänzungen bis aufraeumen_schutz, Preis- und Mengenhistorie, Preisgruppen-Währungen).
    /// 2 = 22.11.2026 abends: Zustand einmalig vereinheitlicht (BayWotch-Codes 3 bis 10 auf Neu oder Gebraucht, siehe init).
    /// 3 = 27.12.2026: preis_menge_historie um gebot_e4 und gebote ergänzt (Historie für alle Angebote).
    static let schemaVersion: Int32 = 3

    func schemaStand() -> Int32 {
        var v: Int32 = 0
        _ = try? abfrage("PRAGMA user_version") { st in v = sqlite3_column_int(st, 0) }
        return v
    }
    private func hatArtikel() -> Bool {
        var n: Int64 = 0
        _ = try? abfrage("SELECT count(*) FROM artikel") { st in n = sqlite3_column_int64(st, 0) }
        return n > 0
    }
    /// Sicherung vor dem Anheben: immer im Ordner "Sicherungen" neben der Datenbankdatei (beim Nutzer Cloud-Ordner/LotScout/Sicherungen,
    /// bei neuen Nutzern Dokumente/LotScout/Sicherungen, bei Prüfkopien neben der Kopie). Korrektur 22.11.2026: zuerst über die
    /// Einstellung sicherung.ordner; ein Prüflauf ohne diese Einstellung schrieb dadurch nach Dokumente/LotScout/Sicherungen.
    private func sichereVorUpdate(von stand: Int32) throws {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmmss"
        let ordner = (pfad as NSString).deletingLastPathComponent + "/Sicherungen"
        let ziel = ordner + "/LotScout_vor_Update_Schema\(stand)_auf_\(Datenbank.schemaVersion)_\(f.string(from: Date())).sqlite"
        do { try sichern(nach: ziel) }
        catch { throw Fehler("Vor dem Update konnte keine Sicherung angelegt werden (\(error.localizedDescription)). Die Datenbank wurde nicht verändert.") }
        ereignis("Datenbank", "Sicherung vor Update angelegt: \(ziel)")
        let weg = SicherungsAufbewahrung.aufraeumen(ordner: ordner, art: .vorUpdate)
        if !weg.isEmpty { ereignis("Datenbank", "Ältere Sicherungen vor Update in den Papierkorb: " + weg.joined(separator: ", ")) }
    }
    deinit { sqlite3_close(db) }

    struct Fehler: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

    func ausfuehren(_ sql: String) throws {
        var fehler: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &fehler) != SQLITE_OK {
            let text = fehler.map { String(cString: $0) } ?? "unbekannt"
            sqlite3_free(fehler)
            throw Fehler(text)
        }
    }

    enum Wert { case int(Int64), text(String), real(Double), null }
    static func t(_ s: String?) -> Wert { s.map { .text($0) } ?? .null }
    static func i(_ v: Int64?) -> Wert { v.map { .int($0) } ?? .null }

    @discardableResult
    func abfrage(_ sql: String, _ parameter: [Wert] = [], zeile: (OpaquePointer) -> Void = { _ in }) throws -> Int {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            throw Fehler(String(cString: sqlite3_errmsg(db)) + " in: " + sql.prefix(80))
        }
        defer { sqlite3_finalize(st) }
        for (n, p) in parameter.enumerated() {
            let idx = Int32(n + 1)
            switch p {
            case .int(let v): sqlite3_bind_int64(st, idx, v)
            case .text(let v): sqlite3_bind_text(st, idx, v, -1, TRANSIENT)
            case .real(let v): sqlite3_bind_double(st, idx, v)
            case .null: sqlite3_bind_null(st, idx)
            }
        }
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_ROW { zeile(st!) }
            else if rc == SQLITE_DONE { break }
            else { throw Fehler(String(cString: sqlite3_errmsg(db))) }
        }
        return Int(sqlite3_changes(db))
    }

    func transaktion(_ block: () throws -> Void) throws {
        try ausfuehren("BEGIN IMMEDIATE")
        do { try block(); try ausfuehren("COMMIT") } catch { try? ausfuehren("ROLLBACK"); throw error }
    }

    static func text(_ st: OpaquePointer, _ i: Int32) -> String? {
        guard sqlite3_column_type(st, i) != SQLITE_NULL, let c = sqlite3_column_text(st, i) else { return nil }
        return String(cString: c)
    }
    static func zahl(_ st: OpaquePointer, _ i: Int32) -> Int64? {
        sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_int64(st, i)
    }

    static var jetzt: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.timeZone = TimeZone(identifier: "Europe/Berlin")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: Date())
    }

    // MARK: Protokolle

    func ereignis(_ art: String, _ text: String) {
        _ = try? abfrage("INSERT INTO ereignisprotokoll VALUES (?,?,?)", [.text(Datenbank.jetzt), .text(art), .text(text)])
    }
    func ereignisse(limit: Int = 300) -> [(String, String, String)] {
        var l: [(String, String, String)] = []
        _ = try? abfrage("SELECT zeitpunkt, art, text FROM ereignisprotokoll ORDER BY rowid DESC LIMIT ?", [.int(Int64(limit))]) { st in
            l.append((Datenbank.text(st, 0) ?? "", Datenbank.text(st, 1) ?? "", Datenbank.text(st, 2) ?? ""))
        }
        return l
    }
    func apiAufruf(_ aufruf: String, _ status: Int) {
        _ = try? abfrage("INSERT INTO api_protokoll VALUES (?,?,?)", [.text(Datenbank.jetzt), .text(aufruf), .int(Int64(status))])
    }
    /// Fehlerhafte eBay-Abrufe heute (ohne die vom Abgleich behandelten 404 und 400 der Varianten-Angebote)
    func apiFehlerHeute() -> Int {
        var n = 0
        let tag = String(Datenbank.jetzt.prefix(10))
        _ = try? abfrage("SELECT COUNT(*) FROM ereignisprotokoll WHERE substr(zeitpunkt,1,10)=? AND art='eBay-Fehler'", [.text(tag)]) { st in n = Int(sqlite3_column_int64(st, 0)) }
        return n
    }
    /// Die letzten eBay-Abrufe (Zeit, Abruf, Status)
    func apiAufrufe(limit: Int = 500) -> [(String, String, Int)] {
        var l: [(String, String, Int)] = []
        _ = try? abfrage("SELECT zeitpunkt, aufruf, status FROM api_protokoll ORDER BY rowid DESC LIMIT ?", [.int(Int64(limit))]) { st in
            l.append((Datenbank.text(st, 0) ?? "", Datenbank.text(st, 1) ?? "", Int(sqlite3_column_int64(st, 2))))
        }
        return l
    }
    func apiAufrufeHeute() -> Int {
        var n = 0
        let tag = String(Datenbank.jetzt.prefix(10))
        _ = try? abfrage("SELECT COUNT(*) FROM api_protokoll WHERE substr(zeitpunkt,1,10)=? AND aufruf <> 'token'", [.text(tag)]) { st in n = Int(sqlite3_column_int64(st, 0)) }
        return n
    }

    // MARK: Waehrung

    func waehrungen() throws -> [Int64: Waehrung] {
        var w: [Int64: Waehrung] = [:]
        try abfrage("SELECT id, code, symbol FROM waehrung") { st in
            let id = sqlite3_column_int64(st, 0)
            w[id] = Waehrung(id: id, code: Datenbank.text(st, 1) ?? "?", symbol: Datenbank.text(st, 2) ?? "?")
        }
        return w
    }
    /// Liefert die id einer Waehrung; unbekannte Codes werden neu angelegt und protokolliert.
    func waehrungId(code: String) throws -> Int64 {
        var id: Int64?
        try abfrage("SELECT id FROM waehrung WHERE code=?", [.text(code)]) { st in id = sqlite3_column_int64(st, 0) }
        if let id { return id }
        var neu: Int64 = 100
        try abfrage("SELECT MAX(id) FROM waehrung") { st in neu = max(100, (Datenbank.zahl(st, 0) ?? 0) + 1) }
        try abfrage("INSERT INTO waehrung VALUES (?,?,?,?)", [.int(neu), .text(code), .text(code), .text("neu angelegt durch eBay-Abruf")])
        ereignis("Info", "Neue Waehrung \(code) angelegt (id \(neu))")
        return neu
    }

    // MARK: Ordner

    func ordner() throws -> [Ordner] {
        var liste: [Ordner] = []
        try abfrage("""
            SELECT o.id, o.name, o.ueberordner_id, o.anzeigen, o.ist_laufend, o.folder_function,
                   (SELECT COUNT(*) FROM artikel a WHERE a.ordner_id = o.id), COALESCE(o.expanded,0),
                   EXISTS(SELECT 1 FROM suchmaske s WHERE s.folder_id = o.id AND s.filter_name<>'ls_lokal'),
                   EXISTS(SELECT 1 FROM suchmaske s WHERE s.folder_id = o.id AND s.filter_name='ls_lokal'),
                   COALESCE(o.folder_activated,0), o.last_scan, COALESCE(o.aufraeumen_schutz,0)
            FROM ordner o
            """) { st in
            liste.append(Ordner(id: sqlite3_column_int64(st, 0), name: Datenbank.text(st, 1) ?? "",
                                ueberordnerId: Datenbank.zahl(st, 2), anzeigen: sqlite3_column_int(st, 3) != 0,
                                istLaufend: sqlite3_column_int(st, 4) != 0, funktion: Int(sqlite3_column_int(st, 5)),
                                anzahl: Int(sqlite3_column_int64(st, 6)), aufgeklappt: sqlite3_column_int(st, 7) != 0,
                                hatSuche: sqlite3_column_int(st, 8) != 0, hatLokaleSuche: sqlite3_column_int(st, 9) != 0,
                                aktiviert: sqlite3_column_int(st, 10) != 0, letzterScan: Datenbank.text(st, 11),
                                geschuetzt: sqlite3_column_int(st, 12) != 0))
        }
        return liste
    }

    func neuerOrdner(name: String, ueberordner: Int64?) throws -> Int64 {
        var id: Int64 = 0
        // Nummern nie wiederverwenden (wie ein Access-Zähler), sonst erbt ein neuer Ordner die stehengebliebene Suchmaske eines gelöschten.
        try abfrage("SELECT MAX(COALESCE((SELECT MAX(id) FROM ordner),0), COALESCE((SELECT MAX(folder_id) FROM suchmaske),0), COALESCE((SELECT MAX(id) FROM geloeschte_ordnernummer),0))+1") { st in id = sqlite3_column_int64(st, 0) }
        var ebene: Int64 = 0
        if let u = ueberordner { try abfrage("SELECT COALESCE(folder_level,0)+1 FROM ordner WHERE id=?", [.int(u)]) { st in ebene = sqlite3_column_int64(st, 0) } }
        try abfrage("""
            INSERT INTO ordner (id, name, ueberordner_id, anzeigen, ist_laufend, expanded, folder_function, folder_level,
                                folder_activated, update_date, load_pics, load_desc, search_type)
            VALUES (?,?,?,0,0,0,0,?,0,?,0,0,1)
            """, [.int(id), .text(name), .int(ueberordner ?? 0), .int(ebene), .text(Datenbank.jetzt)])
        ereignis("Ordner", "Neuer Ordner \"\(name)\" (id \(id)) angelegt")
        return id
    }

    func umbenennen(ordner id: Int64, name: String) throws {
        try abfrage("UPDATE ordner SET name=?, update_date=? WHERE id=?", [.text(name), .text(Datenbank.jetzt), .int(id)])
        ereignis("Ordner", "Ordner \(id) umbenannt in \"\(name)\"")
    }

    /// Loescht einen Ordner samt Unterordnern. Artikel kommen nach "Gelöschte Objekte" (wie BayWotch), nichts wird endgueltig geloescht.
    func loesche(ordner id: Int64) throws -> (ordner: Int, artikel: Int) {
        guard id != Datenbank.ordnerGeloescht, id != Datenbank.ordnerIgnorieren else { throw Fehler("Systemordner kann nicht gelöscht werden") }
        var alle: [Int64] = [id]; var i = 0
        while i < alle.count {
            try abfrage("SELECT id FROM ordner WHERE ueberordner_id=?", [.int(alle[i])]) { st in alle.append(sqlite3_column_int64(st, 0)) }
            i += 1
        }
        let liste = alle.map(String.init).joined(separator: ",")
        var n = 0
        try transaktion {
            n = try abfrage("UPDATE artikel SET ordner_id=\(Datenbank.ordnerGeloescht) WHERE ordner_id IN (\(liste))")
            // Wie BayWotch: Suchmaske bleibt stehen (Entscheidung Nutzer 08.11.2026 "Alles wie in Baywotch").
            try abfrage("DELETE FROM ordner WHERE id IN (\(liste))")
            try abfrage("INSERT OR IGNORE INTO geloeschte_ordnernummer (id, zeitpunkt) SELECT value, ? FROM json_each(?)", [.text(Datenbank.jetzt), .text("[" + liste + "]")])
        }
        ereignis("Ordner", "Ordner \(liste) gelöscht, \(n) Artikel nach Gelöschte Objekte verschoben")
        return (alle.count, n)
    }

    /// Ordner unter einen anderen Ordner (oder nach oben, ziel nil = 0) hängen; folder_level des Teilbaums neu setzen.
    func verschiebeOrdner(_ id: Int64, nach ziel: Int64?) throws {
        var ebene: Int64 = 0
        if let z = ziel { try abfrage("SELECT COALESCE(folder_level,0)+1 FROM ordner WHERE id=?", [.int(z)]) { st in ebene = sqlite3_column_int64(st, 0) } }
        try transaktion {
            try abfrage("UPDATE ordner SET ueberordner_id=?, folder_level=?, update_date=? WHERE id=?", [.int(ziel ?? 0), .int(ebene), .text(Datenbank.jetzt), .int(id)])
            var stufe: [(Int64, Int64)] = [(id, ebene)]
            while !stufe.isEmpty {
                var naechste: [(Int64, Int64)] = []
                for (p, e) in stufe {
                    var kinder: [Int64] = []
                    try abfrage("SELECT id FROM ordner WHERE ueberordner_id=? AND id<>?", [.int(p), .int(p)]) { st in kinder.append(sqlite3_column_int64(st, 0)) }
                    for k in kinder { try abfrage("UPDATE ordner SET folder_level=? WHERE id=?", [.int(e + 1), .int(k)]); naechste.append((k, e + 1)) }
                }
                stufe = naechste
            }
        }
        ereignis("Ordner", "Ordner \(id) verschoben unter \(ziel ?? 0)")
    }

    /// Klonen: neuer Ordner daneben mit Namen "… (Kopie)" und gleicher Suchmaske, ohne Artikel und ohne Unterordner.
    /// Vermutung, nicht geprüft: So verhält sich BayWotch "Klonen" (Menü Ordnerbaum, Bild 017).
    func klone(ordner id: Int64) throws -> Int64 {
        var name = "", parent: Int64? = nil
        try abfrage("SELECT name, ueberordner_id FROM ordner WHERE id=?", [.int(id)]) { st in name = Datenbank.text(st, 0) ?? ""; parent = Datenbank.zahl(st, 1) }
        let neu = try neuerOrdner(name: name + " (Kopie)", ueberordner: (parent ?? 0) == 0 ? nil : parent)
        try speichereSuchmaske(ordner: neu, try suchmaske(ordner: id))
        ereignis("Ordner", "Ordner \(id) geklont als \(neu)")
        return neu
    }

    func setzeBildGespeichert(_ nummer: String) throws {
        try abfrage("UPDATE artikel SET pic_saved=1, picture=1 WHERE article_no=?", [.text(nummer)])
    }

    func setzeAufgeklappt(_ id: Int64, _ an: Bool) {
        _ = try? abfrage("UPDATE ordner SET expanded=? WHERE id=?", [.int(an ? 1 : 0), .int(id)])
    }

    // MARK: Suchmaske

    func suchmaske(ordner id: Int64) throws -> [String: String] {
        var m: [String: String] = [:]
        try abfrage("SELECT filter_name, filter_value FROM suchmaske WHERE folder_id=? AND filter_name<>'ls_lokal' ORDER BY id", [.int(id)]) { st in
            if let k = Datenbank.text(st, 0) { m[k] = Datenbank.text(st, 1) ?? "" }
        }
        return m
    }

    func speichereSuchmaske(ordner id: Int64, _ werte: [String: String]) throws {
        try transaktion {
            try abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name<>'ls_lokal'", [.int(id)])
            var next: Int64 = 0
            try abfrage("SELECT COALESCE(MAX(id),0)+1 FROM suchmaske") { st in next = sqlite3_column_int64(st, 0) }
            for (k, v) in werte.sorted(by: { $0.key < $1.key }) {
                try abfrage("INSERT INTO suchmaske (id, filter_name, filter_value, folder_id) VALUES (?,?,?,?)", [.int(next), .text(k), .text(v), .int(id)])
                next += 1
            }
        }
        ereignis("Suchmaske", "Suchmaske für Ordner \(id) gespeichert (\(werte.count) Felder)")
    }

    /// eBay-Suchmaske des Ordners löschen (Wunsch Nutzer 10.11.2026); die gespeicherte Lokale Suche bleibt.
    func loescheSuchmaske(ordner id: Int64) throws {
        let n = try abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name<>'ls_lokal'", [.int(id)])
        ereignis("Suchmaske", "Suchmaske für Ordner \(id) gelöscht (\(n) Felder)")
    }

    /// Lokale Suche je Ordner (LotScout-eigen, eine Zeile filter_name 'ls_lokal' mit den Kriterien als JSON).
    func lokaleSuche(ordner id: Int64) throws -> LokaleSuche? {
        var t: String?
        try abfrage("SELECT filter_value FROM suchmaske WHERE folder_id=? AND filter_name='ls_lokal' LIMIT 1", [.int(id)]) { st in t = Datenbank.text(st, 0) }
        return t.flatMap { LokaleSuche.aus(json: $0) }
    }
    func speichereLokaleSuche(ordner id: Int64, _ k: LokaleSuche) throws {
        try transaktion {
            try abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name='ls_lokal'", [.int(id)])
            var next: Int64 = 0
            try abfrage("SELECT COALESCE(MAX(id),0)+1 FROM suchmaske") { st in next = sqlite3_column_int64(st, 0) }
            try abfrage("INSERT INTO suchmaske (id, filter_name, filter_value, folder_id) VALUES (?,'ls_lokal',?,?)", [.int(next), .text(k.json), .int(id)])
        }
        ereignis("Suchmaske", "Lokale Suche für Ordner \(id) gespeichert")
    }
    func loescheLokaleSuche(ordner id: Int64) throws {
        try abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name='ls_lokal'", [.int(id)])
        ereignis("Suchmaske", "Lokale Suche für Ordner \(id) gelöscht")
    }

    // MARK: Artikel

    static let artikelSpalten = """
        a.article_no, a.article_name, a.ends, a.current_bid, a.buyitnow_price, a.currency_id, a.bid_count,
        a.watch, a.pic_url, v.user_name, a.shipping_cost, a.finished, COALESCE(a.kaufoptionen, CASE a.auction_type WHEN 1 THEN 'AUCTION' WHEN 2 THEN 'FIXED_PRICE,SHOP' WHEN 3 THEN 'FIXED_PRICE' WHEN 4 THEN 'AUCTION,MULTI' WHEN 5 THEN 'ANZEIGE' WHEN 6 THEN 'FIXED_PRICE,UNTERLEGENE' ELSE '' END), a.ordner_id, a.update_date, a.notiz_baywotch, a.start, a.condition, (COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0), COALESCE(a.completed_data,0),
        (SELECT g.name FROM artikelgruppe g WHERE g.id=a.artikelgruppe_id), NULLIF(a.neupreis_e4,0), NULLIF(a.max_gebot_e4,0),
        COALESCE(a.newly_saved,0), a.subtitle, COALESCE(a.bold,0), COALESCE(a.highlight,0), COALESCE(a.border,0),
        a.insert_date, a.item_site_id, a.land_iso, a.countrycode, a.location, a.versand_nach, a.shipping_to, a.kategorie_pfad, a.cat_1_id,
        (a.article_desc IS NOT NULL AND a.article_desc<>''), a.pieces_per_lot, a.quant_total, a.quant_sold, COALESCE(a.outofstock,0), a.exchange_rate,
        COALESCE(a.variation,0), v.profile, v.positive_feedback, v.businesstype, COALESCE(a.paypal_accept,0), a.ean, COALESCE(a.revised,0),
        a.bestoffer_prop, a.reserve_price_set, a.reserve_price_met, a.mindestgebot_e4, a.bieter, NULLIF(a.start_price,0),
        COALESCE(a.neupreis_waehrung,'EUR'), COALESCE(a.max_gebot_waehrung,'EUR'), COALESCE((SELECT w.code FROM waehrung w WHERE w.id=a.currency_id),'EUR')
        """
    func zeile(_ st: OpaquePointer, ordnerNamen: [Int64: String]) -> Zeile {
        let oid = Datenbank.zahl(st, 13)
        var z = Zeile(nummer: Datenbank.text(st, 0) ?? "", titel: Datenbank.text(st, 1) ?? "", ende: Datenbank.text(st, 2) ?? "",
                     gebotE4: Datenbank.zahl(st, 3) ?? 0, sofortE4: Datenbank.zahl(st, 4) ?? 0, waehrungId: Datenbank.zahl(st, 5) ?? 7,
                     gebote: Int(Datenbank.zahl(st, 6) ?? 0), beobachtet: (Datenbank.zahl(st, 7) ?? 0) != 0,
                     bildURL: Datenbank.text(st, 8), verkaeufer: Datenbank.text(st, 9) ?? "", versandE4: Datenbank.zahl(st, 10),
                     beendet: (Datenbank.zahl(st, 11) ?? 0) != 0, kaufoptionen: Datenbank.text(st, 12) ?? "",
                     gespeichertIn: oid.flatMap { ordnerNamen[$0] }, aktualisiert: Datenbank.text(st, 14), istTreffer: false, notiz: Datenbank.text(st, 15), start: Datenbank.text(st, 16), zustand: Datenbank.zahl(st, 17).map { Int($0) }, verkauft: (Datenbank.zahl(st, 18) ?? 0) != 0, vollstaendig: (Datenbank.zahl(st, 19) ?? 0) != 0)
        z.gruppe = Datenbank.text(st, 20); z.preisE4 = Datenbank.zahl(st, 21); z.maxGebotE4 = Datenbank.zahl(st, 22)
        z.neuGespeichert = (Datenbank.zahl(st, 23) ?? 0) != 0; z.untertitel = Datenbank.text(st, 24)
        z.fett = (Datenbank.zahl(st, 25) ?? 0) != 0; z.hervorgehoben = (Datenbank.zahl(st, 26) ?? 0) != 0; z.rahmen = (Datenbank.zahl(st, 27) ?? 0) != 0
        var x = ZeilenExtra()
        let n = { (i: Int32) in Datenbank.zahl(st, i) }, t = { (i: Int32) in Datenbank.text(st, i) }
        x.gespeichert = t(28); x.seite = n(29); x.landISO = t(30); x.landCode = n(31); x.ort = t(32); x.versandNach = t(33); x.versandCode = n(34)
        x.kategoriePfad = t(35); x.kategorieId = n(36); x.beschreibung = (n(37) ?? 0) != 0; x.posten = n(38); x.mengeGesamt = n(39); x.mengeVerkauft = n(40)
        x.nichtVorraetig = (n(41) ?? 0) != 0; x.kurs = sqlite3_column_type(st, 42) == SQLITE_NULL ? nil : sqlite3_column_double(st, 42)
        x.variante = (n(43) ?? 0) != 0; x.vPunkte = n(44); x.vProzent = n(45); x.vTyp = n(46); x.paypal = (n(47) ?? 0) != 0; x.ean = t(48)
        x.ueberarbeitet = (n(49) ?? 0) != 0; x.preisvorschlag = n(50); x.mindestpreis = n(51); x.mindestpreisErreicht = n(52); x.mindestgebotE4 = n(53); x.bieter = n(54); x.startpreisE4 = n(55)
        z.x = x
        z.preisWaehrung = t(56) ?? "EUR"; z.maxWaehrung = t(57) ?? "EUR"; z.waehrungCode = t(58) ?? "EUR"
        return z
    }

    /// Artikel mehrerer Ordner (Öffnen inklusive Unterordner)
    func artikel(ordnerIds: [Int64], ordnerNamen: [Int64: String]) throws -> [Zeile] {
        var l: [Zeile] = []
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE a.ordner_id IN (\(ordnerIds.map(String.init).joined(separator: ","))) ORDER BY a.ends DESC") { st in l.append(zeile(st, ordnerNamen: ordnerNamen)) }
        return l
    }

    func artikel(ordnerId: Int64, ordnerNamen: [Int64: String]) throws -> [Zeile] {
        var l: [Zeile] = []
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE a.ordner_id=? ORDER BY a.ends DESC",
                    [.int(ordnerId)]) { st in l.append(zeile(st, ordnerNamen: ordnerNamen)) }
        return l
    }

    func artikel(nummern: [String], ordnerNamen: [Int64: String]) throws -> [Zeile] {
        guard !nummern.isEmpty else { return [] }
        var l: [Zeile] = []
        let ph = Array(repeating: "?", count: nummern.count).joined(separator: ",")
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE a.article_no IN (\(ph))",
                    nummern.map { .text($0) }) { st in l.append(zeile(st, ordnerNamen: ordnerNamen)) }
        return l
    }

    /// Lokale Suche über alle oder ausgewählte Ordner (BayWotch "Suche lokal"). Höchstens 5.000 Treffer.
    func lokaleSuche(_ k: LokaleSuche, ordnerIds: [Int64]?, ordnerNamen: [Int64: String], nurNummern: [String]? = nil, nurOrdnerIds: [Int64]? = nil) throws -> (zeilen: [Zeile], begrenzt: Bool) {
        var bed: [String] = [], werte: [Wert] = []
        if !k.suchtext.trimmingCharacters(in: .whitespaces).isEmpty {
            let sp = k.inBeschreibung ? ["a.article_name", "a.subtitle", "a.desc_textonly"] : ["a.article_name"]
            let (s, w) = Suchsprache.sql(k.suchtext, spalten: sp)
            if !s.isEmpty { bed.append(s); werte += w.map { .text($0) } }
        }
        let vk = k.verkaeufer.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        if !vk.isEmpty { bed.append("lower(v.user_name) IN (" + vk.map { _ in "?" }.joined(separator: ",") + ")"); werte += vk.map { .text($0) } }
        let preis = "(CASE WHEN COALESCE(a.current_bid,0)>0 THEN a.current_bid ELSE COALESCE(a.buyitnow_price,0) END)"
        if k.preisMin > 0 { bed.append("\(preis) >= ?"); werte.append(.int(Int64((k.preisMin * 10000).rounded()))) }
        if k.preisMax > 0 { bed.append("\(preis) <= ?"); werte.append(.int(Int64((k.preisMax * 10000).rounded()))) }
        if let w = k.waehrungId { bed.append("a.currency_id = ?"); werte.append(.int(w)) }
        // Typ laut Feldbeschreibung des Herstellers (Korrektur 14.11.2026, vorher 2 als "Auktion mit Sofortkauf" gedeutet):
        // 1 Auktion, 2 Shop, 3 Festpreis, 4 Multiauktion, 5 Anzeige, 6 Angebot an Unterlegene. Ohne auction_type: aus kaufoptionen.
        let typen: [(Bool, Int)] = [(k.auktion, 1), (k.shop, 2), (k.festpreis, 3), (k.multiauktion, 4), (k.anzeige, 5), (k.unterlegene, 6)]
        if typen.contains(where: { !$0.0 }) {
            let an = typen.filter(\.0).map { String($0.1) }
            var t = an.isEmpty ? [] : ["a.auction_type IN (\(an.joined(separator: ",")))"]
            var ohne: [String] = []
            if k.auktion { ohne.append("a.kaufoptionen LIKE '%AUCTION%'") }
            if k.festpreis { ohne.append("(a.kaufoptionen LIKE '%FIXED_PRICE%' AND a.kaufoptionen NOT LIKE '%AUCTION%')") }
            if !ohne.isEmpty { t.append("(a.auction_type IS NULL AND (" + ohne.joined(separator: " OR ") + "))") }
            bed.append(t.isEmpty ? "0" : "(" + t.joined(separator: " OR ") + ")")
        }
        if k.nurVollstaendig { bed.append("a.completed_data=1") }
        for (schluessel, _, sql) in LokaleSuche.ebayOptionen where k.optionen.contains(schluessel) { bed.append(sql) }
        if let n = nurNummern { bed.append(n.isEmpty ? "0" : "a.article_no IN (" + n.map { _ in "?" }.joined(separator: ",") + ")"); werte += n.map { .text($0) } }
        if let ids = nurOrdnerIds { bed.append("a.ordner_id IN (" + ids.map(String.init).joined(separator: ",") + ")") }
        if k.nurAktivierte { bed.append("a.ordner_id IN (SELECT id FROM ordner WHERE COALESCE(folder_activated,0)<>0)") }
        let fz = DateFormatter(); fz.timeZone = TimeZone(identifier: "Europe/Berlin"); fz.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for (tage, spalte) in [(k.startTage, "a.start"), (k.gespeichertTage, "a.insert_date"), (k.aktualisiertTage, "a.update_date")] where tage > 0 {
            bed.append("\(spalte) >= ?"); werte.append(.text(fz.string(from: Date().addingTimeInterval(-Double(tage) * 86400))))
        }
        if k.nichtOeffentlich { bed.append("a.private_auction=1") }
        // Preisgruppen (15.11.2026)
        switch k.pgGruppe {
        case 1: bed.append("a.artikelgruppe_id IS NULL")
        case 2: bed.append("a.artikelgruppe_id IS NOT NULL")
        case 3: bed.append("a.artikelgruppe_id = ?"); werte.append(.int(k.pgGruppeId))
        default: break
        }
        if k.pgVergleich == 1 { bed.append("COALESCE(a.neupreis_e4,0)=0") }
        if k.pgVergleich == 2 { bed.append("COALESCE(a.neupreis_e4,0)>0") }
        if k.pgMax == 1 { bed.append("COALESCE(a.max_gebot_e4,0)=0") }
        if k.pgMax == 2 { bed.append("COALESCE(a.max_gebot_e4,0)>0") }
        let (pgB, pgW) = Datenbank.pgBedingungen(ueberMax: k.pgUeberMax, ersparnisVon: k.pgErsparnisVon, ersparnisBis: k.pgErsparnisBis)
        bed += pgB; werte += pgW
        // Status
        let jetzt = Datenbank.jetzt
        let verkauftBed = "(COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0)"
        var st: [String] = []
        if k.laufend { st.append("(COALESCE(a.finished,0)=0 AND COALESCE(a.invalid,0)=0 AND (a.ends IS NULL OR a.ends > '\(jetzt)'))") }
        if k.ueberfaellig { st.append("(COALESCE(a.finished,0)=0 AND COALESCE(a.invalid,0)=0 AND a.ends <= '\(jetzt)')") }
        if k.verkauft { st.append("(a.finished=1 AND \(verkauftBed))") }
        if k.nichtVerkauft { st.append("(a.finished=1 AND NOT \(verkauftBed))") }
        if k.ungueltig { st.append("(COALESCE(a.invalid,0)<>0)") }
        if !(k.laufend && k.ueberfaellig && k.verkauft && k.nichtVerkauft && k.ungueltig) { bed.append(st.isEmpty ? "0" : "(" + st.joined(separator: " OR ") + ")") }
        if let iso = SuchListen.ortISO[k.ort], let seite = SuchListen.ortSeite[k.ort] {
            // land_iso (von LotScout gespeichert) oder BayWotch countrycode (77 Deutschland belegt; 16 und 193 Vermutung)
            bed.append("(a.land_iso = ? OR (a.land_iso IS NULL AND a.countrycode = ?))"); werte += [.text(iso), .int(seite)]
        }
        if let kat = Int64(k.kategorie.filter(\.isNumber)), kat > 0 { bed.append("a.cat_1_id = ?"); werte += [.int(kat)] }
        if k.ende > 0 {
            let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            bed.append("a.ends > ? AND a.ends <= ?"); werte += [.text(jetzt), .text(f.string(from: Date().addingTimeInterval(Double(k.ende) * 3600)))]
        }
        if k.zustand > 0 { bed.append("a.condition = ?"); werte.append(.int(Int64(k.zustand))) }
        func vonBis(_ spalte: String, _ von: String, _ bis: String, faktor: Double = 1) {
            if let v = SuchmaskeAnsicht.zahl(von), !von.isEmpty { bed.append("COALESCE(\(spalte),0) >= ?"); werte.append(.int(Int64((v * faktor).rounded()))) }
            if let v = SuchmaskeAnsicht.zahl(bis), !bis.isEmpty { bed.append("COALESCE(\(spalte),0) <= ?"); werte.append(.int(Int64((v * faktor).rounded()))) }
        }
        vonBis("a.bid_count", k.geboteVon, k.geboteBis)
        // Menge (Kopf) = verkaufte Stückzahl, Gesamtmenge (Diverse) = angebotene Stückzahl (Zuordnung 14.11.2026, Vermutung, nicht geprüft;
        // vorher war "Menge" die angebotene Stückzahl)
        vonBis("a.quant_sold", k.mengeVon, k.mengeBis)
        vonBis("a.quant_total", k.gesamtVon, k.gesamtBis)
        vonBis("a.shipping_cost", k.versandVon, k.versandBis, faktor: 10000)
        if k.versandfrei { bed.append("a.shipping_cost = 0") }
        if k.alsPosten { bed.append("COALESCE(a.pieces_per_lot,0) > 1") }
        if k.notiz == 1 { bed.append("length(COALESCE(a.notiz_baywotch,'')) > 0") }
        if k.notiz == 2 { bed.append("length(COALESCE(a.notiz_baywotch,'')) = 0") }
        if k.nurBeobachten { bed.append("a.watch=1") }
        if k.nurNeuGespeichert { bed.append("a.newly_saved=1") }
        if let ids = ordnerIds { bed.append("a.ordner_id IN (" + ids.map(String.init).joined(separator: ",") + ")") }
        if !k.ignorierenGeloeschteEinbeziehen { bed.append("a.ordner_id NOT IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))") }
        let wo = bed.isEmpty ? "1" : bed.joined(separator: " AND ")
        var l: [Zeile] = []
        try abfrage("SELECT \(Datenbank.artikelSpalten) FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE \(wo) ORDER BY a.ends DESC LIMIT 5001",
                    werte) { st in l.append(zeile(st, ordnerNamen: ordnerNamen)) }
        let begrenzt = l.count > 5000
        return (Array(l.prefix(5000)), begrenzt)
    }

    /// Welche der Nummern sind schon gespeichert, und in welchem Ordner?
    /// Gespeicherte Artikel mit gesetztem Beobachten-Flag (für die Trefferliste)
    func beobachtet(_ nummern: [String]) throws -> Set<String> {
        var m = Set<String>()
        for teil in stride(from: 0, to: nummern.count, by: 500) {
            let s = Array(nummern[teil..<min(teil + 500, nummern.count)])
            let ph = Array(repeating: "?", count: s.count).joined(separator: ",")
            try abfrage("SELECT article_no FROM artikel WHERE COALESCE(watch,0)<>0 AND article_no IN (\(ph))", s.map { .text($0) }) { st in m.insert(Datenbank.text(st, 0) ?? "") }
        }
        return m
    }

    func gespeichert(_ nummern: [String]) throws -> [String: Int64] {
        var m: [String: Int64] = [:]
        for teil in stride(from: 0, to: nummern.count, by: 500) {
            let s = Array(nummern[teil..<min(teil + 500, nummern.count)])
            let ph = Array(repeating: "?", count: s.count).joined(separator: ",")
            try abfrage("SELECT article_no, ordner_id FROM artikel WHERE article_no IN (\(ph))", s.map { .text($0) }) { st in
                m[Datenbank.text(st, 0) ?? ""] = Datenbank.zahl(st, 1) ?? 0
            }
        }
        return m
    }

    func extra(_ nummer: String) throws -> ArtikelExtra? {
        var e: ArtikelExtra?
        try abfrage("SELECT bilder, merkmale FROM artikel_extra WHERE article_no=?", [.text(nummer)]) { st in
            let dec = JSONDecoder()
            let b = Datenbank.text(st, 0).flatMap { try? dec.decode([String].self, from: Data($0.utf8)) } ?? []
            let m = Datenbank.text(st, 1).flatMap { try? dec.decode([[String]].self, from: Data($0.utf8)) } ?? []
            e = ArtikelExtra(bilder: b, merkmale: m)
        }
        return e
    }

    func speichereExtra(_ nummer: String, _ e: ArtikelExtra) throws {
        guard !e.leer else { return }
        let enc = JSONEncoder()
        let b = String(data: (try? enc.encode(e.bilder)) ?? Data("[]".utf8), encoding: .utf8)
        let m = String(data: (try? enc.encode(e.merkmale)) ?? Data("[]".utf8), encoding: .utf8)
        try abfrage("INSERT OR REPLACE INTO artikel_extra (article_no, bilder, merkmale, geladen) VALUES (?,?,?,?)",
                    [.text(nummer), Datenbank.t(b), Datenbank.t(m), .text(Datenbank.jetzt)])
    }

    /// Zusätzliche Felder für die Artikeldetails (wie BayWotch). Kategorie: aus der BayWotch-Kategorietabelle
    /// (Pfad mit "|" getrennt plus Name, Anzeige wie BayWotch "…/Apple Notebooks (DE#111422)"), sonst Pfad von eBay.
    func details(_ nummer: String) throws -> DetailDaten? {
        var d: DetailDaten?
        try abfrage("""
            SELECT a.start_price, a.quant_total, a.quant_sold, a.location, a.land_iso, a.countrycode, a.item_site_id,
                   a.cat_1_id, NULL, a.kategorie_pfad, a.pieces_per_lot, v.profile, v.positive_feedback,
                   a.versand_nach, a.shipping_to, a.origin_end, a.bold, a.highlight, a.border, a.top_search, a.top_home, a.premium,
                   a.gallery_prop, a.pic_count, a.pic_xxl, a.pic_diashow, NULL, a.design_template, a.bestoffer_prop,
                   a.kaufoptionen, (SELECT bilder FROM artikel_extra e WHERE e.article_no=a.article_no), a.reserve_price_set,
                   COALESCE(a.ende_angenommen,0)
            FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id WHERE a.article_no=?
            """, [.text(nummer)]) { st in
            var x = DetailDaten()
            x.startpreisE4 = Datenbank.zahl(st, 0)
            x.mengeGesamt = Datenbank.zahl(st, 1).map { Int($0) }
            x.mengeVerkauft = Datenbank.zahl(st, 2).map { Int($0) }
            x.ort = Datenbank.text(st, 3)
            let iso = Datenbank.text(st, 4)
            x.land = iso.flatMap { Locale(identifier: "de_DE").localizedString(forRegionCode: $0) } ?? EbaySeite.name(Datenbank.zahl(st, 5))
            let seite = Datenbank.zahl(st, 6)
            x.seite = EbaySeite.name(seite)
            let kuerzel = seite.flatMap { EbaySeite.kuerzel[$0] } ?? "DE"
            x.kategorie1 = Datenbank.zahl(st, 7).flatMap { $0 > 0 ? $0 : nil }.map { id in
                (try? self.kategorieText(id, site: seite ?? 77, kuerzel: kuerzel)) ?? Datenbank.text(st, 9)?.replacingOccurrences(of: "|", with: "/").appending(" (\(kuerzel)#\(id))") ?? "\(id)"
            }
            x.kategorie2 = Datenbank.zahl(st, 8).flatMap { $0 > 0 ? $0 : nil }.map { id in (try? self.kategorieText(id, site: seite ?? 77, kuerzel: kuerzel)) ?? "\(id)" }
            x.posten = Datenbank.zahl(st, 10).map { Int($0) }
            x.verkaeuferPunkte = Datenbank.zahl(st, 11)
            x.verkaeuferProzent = Datenbank.zahl(st, 12).map { Double($0) / 100 }
            x.versandNach = Datenbank.text(st, 13) ?? Datenbank.zahl(st, 14).flatMap(Datenbank.versandZiel)
            x.geplantesEnde = Datenbank.text(st, 15)
            x.endeAngenommen = (Datenbank.zahl(st, 32) ?? 0) != 0
            let bilderExtra = Datenbank.text(st, 30).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }
            x.verkaufsoptionen = Datenbank.verkaufsoptionen(fett: Datenbank.zahl(st, 16), hervor: Datenbank.zahl(st, 17), rahmen: Datenbank.zahl(st, 18),
                top: Datenbank.zahl(st, 19), startseite: Datenbank.zahl(st, 20), premium: Datenbank.zahl(st, 21), galerie: Datenbank.zahl(st, 22),
                bilder: Datenbank.zahl(st, 23), xxl: Datenbank.zahl(st, 24), bilderschau: Datenbank.zahl(st, 25), sofortNeu: Datenbank.zahl(st, 26),
                vorlage: Datenbank.zahl(st, 27), preisvorschlag: Datenbank.zahl(st, 28), kaufoptionen: Datenbank.text(st, 29),
                bilderApi: bilderExtra.map { $0.count + 1 }, mindestpreis: Datenbank.zahl(st, 31))
            d = x
        }
        return d
    }

    /// Kategoriename für die Suchmasken (Pfad wie in den Artikeldetails).
    func kategorieAnzeige(_ text: String) -> String? {
        guard let id = Int64(text.filter(\.isNumber)), id > 0 else { return nil }
        return (try? kategorieText(id, site: 77, kuerzel: "DE")) ?? "unbekannte Kategorie"
    }

    private func kategorieText(_ id: Int64, site: Int64, kuerzel: String) throws -> String? {
        var t: String?
        try abfrage("SELECT cat_path, cat_desc FROM kategorie WHERE cat_id=? ORDER BY (cat_site_id=?) DESC LIMIT 1", [.int(id), .int(site)]) { st in
            let pfad = (Datenbank.text(st, 0) ?? "").replacingOccurrences(of: "|", with: "/")
            let name = Datenbank.text(st, 1) ?? ""
            t = (pfad.isEmpty ? name : pfad + "/" + name) + " (\(kuerzel)#\(id))"
        }
        return t
    }

    func beschreibung(_ nummer: String) throws -> String? {
        var d: String?
        try abfrage("SELECT article_desc FROM artikel WHERE article_no=?", [.text(nummer)]) { st in d = Datenbank.text(st, 0) }
        return d
    }

    /// positive_feedback in 1/100 Prozent (BayWotch: 10000 = 100,0 %, Verkäufer veteranentreff, Bild 10.11.2026).
    @discardableResult
    func verkaeuferId(_ name: String, bewertung: Int64?, prozent: Double? = nil) throws -> Int64 {
        var id: Int64?
        let pf = prozent.map { Int64(($0 * 100).rounded()) }
        try abfrage("SELECT id FROM verkaeufer WHERE user_name=?", [.text(name)]) { st in id = sqlite3_column_int64(st, 0) }
        if let id {
            if bewertung != nil || pf != nil {
                try abfrage("UPDATE verkaeufer SET profile=COALESCE(?, profile), positive_feedback=COALESCE(?, positive_feedback), update_date=? WHERE id=?",
                            [Datenbank.i(bewertung), Datenbank.i(pf), .text(Datenbank.jetzt), .int(id)])
            }
            return id
        }
        var neu: Int64 = 0
        try abfrage("SELECT COALESCE(MAX(id),0)+1 FROM verkaeufer") { st in neu = sqlite3_column_int64(st, 0) }
        try abfrage("INSERT INTO verkaeufer (id, user_name, profile, positive_feedback, insert_date, update_date, ignore_seller) VALUES (?,?,?,?,?,?,0)",
                    [.int(neu), .text(name), Datenbank.i(bewertung), Datenbank.i(pf), .text(Datenbank.jetzt), .text(Datenbank.jetzt)])
        return neu
    }

    /// Speichert Suchtreffer in einen Ordner. Schon vorhandene Artikel werden nur verschoben (und ggf. beobachtet).
    /// auction_type wie BayWotch, abgeleitet aus den Daten (08.11.2026): 1 = Auktion (21.926 Zeilen, fast alle mit Geboten),
    /// 2 = Auktion mit Sofortkauf (334, alle mit Sofortkaufpreis und Geboten), 3 = Festpreis (15.706, alle mit Sofortkaufpreis).
    /// Vermutung, nicht vom Hersteller bestätigt. 4 und 6 kommen selten vor, Bedeutung nicht belegt.
    static func angebotsTyp(_ optionen: String) -> Int64? {
        let o = optionen.split(separator: ",").map(String.init)
        if o.contains("AUCTION") { return 1 }   // Korrektur 14.11.2026: 2 ist laut Hersteller "Shop", nicht Auktion mit Sofortkauf
        if o.contains("FIXED_PRICE") { return 3 }
        return nil
    }

    /// quelle = first_save_source wie BayWotch: 1 Stichwortsuche, 2 Verkäufersuche, 3 Artikelnummersuche, 4 Import (Teil 6)
    func speichere(_ treffer: [Treffer], inOrdner ordnerId: Int64, beobachten: Bool, quelle: Int64 = 1) throws -> (neu: Int, verschoben: Int) {
        var neu = 0, verschoben = 0
        try transaktion {
            let vorhanden = try gespeichert(treffer.map(\.nummer))
            for t in treffer {
                if vorhanden[t.nummer] != nil {
                    try abfrage("UPDATE artikel SET ordner_id=?, watch=CASE WHEN ? THEN 1 ELSE watch END, update_date=? WHERE article_no=?",
                                [.int(ordnerId), .int(beobachten ? 1 : 0), .text(Datenbank.jetzt), .text(t.nummer)])
                    verschoben += 1
                } else {
                    let vid = try t.verkaeufer.isEmpty ? nil : verkaeuferId(t.verkaeufer, bewertung: t.verkaeuferBewertung, prozent: t.verkaeuferProzent)
                    let wid = try waehrungId(code: t.waehrung)
                    try abfrage("""
                        INSERT INTO artikel (article_no, ordner_id, article_name, current_bid, buyitnow_price, currency_id, bid_count,
                            ends, start, seller_id, watch, pic_url, shipping_cost, kaufoptionen, insert_date, update_date,
                            first_save_source, finished, newly_saved, item_site_id, location, saved, auction_type, completed_data,
                            land_iso, cat_1_id, kategorie_pfad, quant_total, quant_sold, pieces_per_lot, condition, exchange_rate, exchange_currency, origin_end, versand_nach, start_price, shipping_to)
                        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,1,77,?,1,?,0,?,?,?,?,?,?,?,?,7,?,?,?,?)
                        """, [.text(t.nummer), .int(ordnerId), .text(t.titel), .int(t.gebotE4), .int(t.sofortE4), .int(wid), .int(Int64(t.gebote)),
                              Datenbank.t(t.ende), Datenbank.t(t.start), Datenbank.i(vid), .int(beobachten ? 1 : 0), Datenbank.t(t.bildURL),
                              Datenbank.i(t.versandE4), .text(t.kaufoptionen), .text(Datenbank.jetzt), .text(Datenbank.jetzt), .int(quelle), Datenbank.t(t.ort),
                              Datenbank.i(Datenbank.angebotsTyp(t.kaufoptionen)),
                              Datenbank.t(t.land), Datenbank.i(t.kategorieId.flatMap { Int64($0) }), Datenbank.t(t.kategoriePfad),
                              Datenbank.i(t.mengeGesamt.map(Int64.init)), Datenbank.i(t.verkauft.map(Int64.init)), Datenbank.i(t.posten.map(Int64.init)), Datenbank.i(t.zustandCode.map(Int64.init)), .real(t.kurs ?? 0),
                              Datenbank.t(Datenbank.geplantesEnde(t)), Datenbank.t(t.versandNach), Datenbank.i(Datenbank.ersterPreis(t)), t.nurAbholung ? .int(-3) : .null])
                    try setzeVersandArt(t)
                    try historieErsterStand(t)
                    neu += 1
                }
            }
        }
        ereignis("Speichern", "\(neu) neu, \(verschoben) verschoben in Ordner \(ordnerId)\(beobachten ? " (beobachtet)" : "")")
        return (neu, verschoben)
    }

    /// Vorhandenen Artikel mit den Daten eines Suchtreffers auffrischen (BayWotch "Neue Artikel hinzufügen": "Bereits vorhandene
    /// Artikel werden aufgefrischt", Handbuch Kap. 3.8). Nur laufende Artikel; Ordner, Notiz und Beschreibung bleiben unverändert.
    func auffrischen(_ t: Treffer) throws {
        try merkePreisMenge(t)
        let wid = try waehrungId(code: t.waehrung)
        try abfrage("""
            UPDATE artikel SET current_bid=?, buyitnow_price=?, bid_count=COALESCE(?, bid_count), ends=COALESCE(?, ends),
                   shipping_cost=COALESCE(?, shipping_cost), shipping_to=CASE WHEN \(t.nurAbholung ? 1 : 0) AND (shipping_to IS NULL OR shipping_to IN (-1,-3)) THEN -3 WHEN \(t.nurAbholung ? 0 : 1) AND shipping_to=-3 THEN NULL ELSE shipping_to END, currency_id=?, exchange_rate=CASE WHEN ? > 0 THEN ? WHEN ?='EUR' THEN 0 ELSE exchange_rate END,
                   exchange_currency=7, update_date=?
            WHERE article_no=? AND COALESCE(finished,0)=0
            """, [.int(t.gebotE4), .int(t.sofortE4), Datenbank.i(Datenbank.gebotsZahl(t).map(Int64.init)), Datenbank.t(t.ende), Datenbank.i(t.versandE4),
                  .int(wid), .real(t.kurs ?? 0), .real(t.kurs ?? 0), .text(t.waehrung), .text(Datenbank.jetzt), .text(t.nummer)])
        try setzeVersandArt(t, nurLaufende: true)
    }

    /// BayWotch-Feld shipping_cost_prop aus den eBay-Versanddaten (22.11.2026, Vergleich mit BayWotch: LotScout ließ das Feld
    /// auf dem alten Stand, z. B. 3 = versandkostenfrei bei inzwischen 15 GBP Versand, oder 0 = unbekannt bei bekanntem Versand).
    /// Werte laut Teil 6: 1 = bekannt, 3 = versandkostenfrei, 7 = Selbstabholer. Ohne Versandangabe von eBay bleibt der Wert.
    static func versandArt(_ t: Treffer) -> Int64? {
        if t.nurAbholung { return nil }
        guard let v = t.versandE4 else { return nil }
        return v == 0 ? 3 : 1
    }
    func setzeVersandArt(_ t: Treffer, nurLaufende: Bool = false) throws {
        try abfrage("UPDATE artikel SET shipping_cost_prop = CASE WHEN shipping_to = -3 THEN 7 WHEN ? IS NOT NULL THEN ? ELSE shipping_cost_prop END WHERE article_no=?"
                    + (nurLaufende ? " AND COALESCE(finished,0)=0" : ""),
                    [Datenbank.i(Datenbank.versandArt(t)), Datenbank.i(Datenbank.versandArt(t)), .text(t.nummer)])
    }

    /// Notiz eines Artikels (BayWotch note_text, bis 255 Zeichen, Handbuch Kap. 7.13). Die Access-Erweiterung des Nutzers schreibt
    /// hier ebenfalls (Preisersparnis); jede Änderung wird deshalb mit altem und neuem Wert im aenderungsprotokoll festgehalten.
    func setzeNotiz(_ nummer: String, _ text: String) throws {
        // Text unverändert speichern (die Access-Einträge beginnen mit einem Leerzeichen, z. B. " -> 0 = "); nur Leerraum = keine Notiz
        let neu = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : String(text.prefix(255))
        try transaktion {
            try abfrage("INSERT INTO aenderungsprotokoll VALUES (?,?,'notiz',(SELECT notiz_baywotch FROM artikel WHERE article_no=?),?)",
                        [.text(Datenbank.jetzt), .text(nummer), .text(nummer), neu.isEmpty ? .null : .text(neu)])
            try abfrage("UPDATE artikel SET notiz_baywotch=? WHERE article_no=?", [neu.isEmpty ? .null : .text(neu), .text(nummer)])
        }
    }

    func setzeAktiviert(_ ids: [Int64]?, _ an: Bool) throws {
        if let ids { for i in ids { try abfrage("UPDATE ordner SET folder_activated=? WHERE id=?", [.int(an ? 1 : 0), .int(i)]) } }
        else { try abfrage("UPDATE ordner SET folder_activated=? WHERE id NOT IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))", [.int(an ? 1 : 0)]) }
    }
    /// zeit: Beginn der Suche (Korrektur 15.11.2026), damit Angebote, die während eines mehrseitigen Laufs neu erscheinen, im nächsten Lauf enthalten sind.
    func setzeLetzterScan(_ id: Int64, zeit: String? = nil) throws {
        try abfrage("UPDATE ordner SET last_scan=? WHERE id=?", [.text(zeit ?? Datenbank.jetzt), .int(id)])
    }
    /// Programmweit ignorierte Verkäufer (verkaeufer.ignore_seller, Handbuch Kap. 9), klein geschrieben
    func ignorierteVerkaeufer() throws -> Set<String> {
        var s = Set<String>()
        try abfrage("SELECT user_name FROM verkaeufer WHERE COALESCE(ignore_seller,0)<>0") { st in if let n = Datenbank.text(st, 0) { s.insert(n.lowercased()) } }
        return s
    }

    func verschiebe(_ nummern: [String], nach ordnerId: Int64) throws -> Int {
        var n = 0
        try transaktion {
            for x in nummern { n += try abfrage("UPDATE artikel SET ordner_id=?, update_date=? WHERE article_no=?", [.int(ordnerId), .text(Datenbank.jetzt), .text(x)]) }
        }
        ereignis("Verschieben", "\(n) Artikel nach Ordner \(ordnerId)")
        return n
    }

    func setzeBeobachten(_ nummern: [String], _ an: Bool) throws {
        try transaktion {
            for x in nummern { try abfrage("UPDATE artikel SET watch=? WHERE article_no=?", [.int(an ? 1 : 0), .text(x)]) }
        }
    }

    /// Ergebnis eines Abgleichs uebernehmen.
    /// Wie BayWotch bei Artikeln ohne neue Daten: nur update_date setzen (Beleg: 10 Artikel im Abgleich vom 08.11.2026, nur update_date geändert).
    /// Ergänzt 14.11.2026: eBay liefert den Artikel nicht mehr, Ende über 90 Tage vorbei. Nur finished setzen; verkauft ergibt sich aus den letzten bekannten Daten.
    func alsBeendetAngenommen(_ nummer: String) throws {
        // Korrektur 15.11.2026: als Annahme kennzeichnen (ende_angenommen=1); echte eBay-Daten heben die Annahme im Abgleich wieder auf.
        try abfrage("UPDATE artikel SET finished=1, ende_angenommen=1, update_date=? WHERE article_no=?", [.text(Datenbank.jetzt), .text(nummer)])
    }
    /// Einmalig beim Anlegen der Spalte ende_angenommen: Artikel, die laut Ereignisprotokoll als beendet angenommen wurden.
    func markiereAngenommeneEnden() {
        var nummern = Set<String>()
        _ = try? abfrage("SELECT text FROM ereignisprotokoll WHERE text LIKE '%als beendet angenommen, nicht von eBay bestätigt:%'") { st in
            if let t = Datenbank.text(st, 0), let r = t.range(of: #"bestätigt: (\d+)"#, options: .regularExpression) {
                nummern.insert(String(t[r].filter(\.isNumber)))
            }
        }
        var n = 0
        for x in nummern { n += (try? abfrage("UPDATE artikel SET ende_angenommen=1 WHERE article_no=? AND COALESCE(finished,0)=1", [.text(x)])) ?? 0 }
        ereignis("Datenbank", "Spalte ende_angenommen angelegt, \(n) Artikel aus dem Ereignisprotokoll als \"Ende nur angenommen\" gekennzeichnet")
    }
    /// Ergänzt 14.11.2026: Festpreis, eBay liefert den Artikel vorübergehend nicht; Ende nach der eBay-Regel monatlich ab Start weiterschieben.
    func schiebeEnde(_ nummer: String, _ ende: String) throws {
        try transaktion {
            try abfrage("INSERT INTO aenderungsprotokoll VALUES (?,?,?,(SELECT ends FROM artikel WHERE article_no=?),?)",
                        [.text(Datenbank.jetzt), .text(nummer), .text("ende_ohne_ebay"), .text(nummer), .text(ende)])
            try abfrage("UPDATE artikel SET ends=?, update_date=? WHERE article_no=?", [.text(ende), .text(Datenbank.jetzt), .text(nummer)])
        }
    }
    /// Wie oft das Ende ohne Antwort von eBay weitergeschoben wurde (aenderungsprotokoll, feld ende_ohne_ebay).
    func endeOhneEbayGeschoben(_ nummer: String) -> Int {
        var n = 0
        // Gezählt wird nur seit der letzten echten Antwort von eBay (Eintrag ebay_wieder_erreichbar).
        _ = try? abfrage("""
            SELECT COUNT(*) FROM aenderungsprotokoll WHERE article_no=? AND feld='ende_ohne_ebay'
              AND zeitpunkt > COALESCE((SELECT MAX(zeitpunkt) FROM aenderungsprotokoll WHERE article_no=? AND feld='ebay_wieder_erreichbar'), '')
            """, [.text(nummer), .text(nummer)]) { st in n = Int(sqlite3_column_int64(st, 0)) }
        return n
    }

    func nurZeitstempel(_ nummer: String) throws {
        try abfrage("UPDATE artikel SET update_date=? WHERE article_no=?", [.text(Datenbank.jetzt), .text(nummer)])
    }

    func abgleich(_ d: ArtikelDaten) throws {
        // Alten Stand von Sofortkaufpreis und Stückzahlen festhalten, bevor er überschrieben wird (15.11.2026)
        try merkePreisMenge(d.treffer)
        try abfrage("""
            UPDATE artikel SET current_bid=?, buyitnow_price=?, bid_count=COALESCE(?, bid_count), ends=COALESCE(?, ends), start=COALESCE(start, ?), kaufoptionen=?, shipping_cost=COALESCE(?, shipping_cost), shipping_to=CASE WHEN \(d.treffer.nurAbholung ? 1 : 0) AND (shipping_to IS NULL OR shipping_to IN (-1,-3)) THEN -3 WHEN \(d.treffer.nurAbholung ? 0 : 1) AND shipping_to=-3 THEN NULL ELSE shipping_to END,
                   article_desc=COALESCE(?, article_desc), quant_sold=COALESCE(?, quant_sold), finished=CASE WHEN ? THEN 1 WHEN COALESCE(ende_angenommen,0)=1 THEN 0 ELSE finished END, ende_angenommen=0, completed_data=1, update_date=? WHERE article_no=?
            """, [.int(d.treffer.gebotE4), .int(d.treffer.sofortE4), Datenbank.i(Datenbank.gebotsZahl(d.treffer).map(Int64.init)), Datenbank.t(d.treffer.ende), Datenbank.t(d.treffer.start),
                  .text(d.treffer.kaufoptionen), Datenbank.i(d.treffer.versandE4), Datenbank.t(d.beschreibung), Datenbank.i(d.treffer.verkauft.map(Int64.init)), .int(d.treffer.beendet ? 1 : 0), .text(Datenbank.jetzt), .text(d.treffer.nummer)])
        let t = d.treffer
        try setzeVersandArt(t)
        // Währung und Kurs mit den Beträgen zusammen setzen (Korrektur 12.11.2026, Prüfbericht Codex): sonst stehen neue Beträge unter alter Währung.
        let wid = try waehrungId(code: t.waehrung)
        try abfrage("UPDATE artikel SET currency_id=?, exchange_rate=CASE WHEN ? > 0 THEN ? WHEN ?='EUR' THEN 0 ELSE exchange_rate END, exchange_currency=7 WHERE article_no=?",
                    [.int(wid), .real(t.kurs ?? 0), .real(t.kurs ?? 0), .text(t.waehrung), .text(t.nummer)])
        try abfrage("""
            UPDATE artikel SET location=COALESCE(?, location), land_iso=COALESCE(?, land_iso), cat_1_id=COALESCE(?, cat_1_id),
                   kategorie_pfad=COALESCE(?, kategorie_pfad), quant_total=COALESCE(?, quant_total), pieces_per_lot=COALESCE(?, pieces_per_lot),
                   condition=COALESCE(?, condition), versand_nach=COALESCE(?, versand_nach)
            WHERE article_no=?
            """, [Datenbank.t(t.ort), Datenbank.t(t.land), Datenbank.i(t.kategorieId.flatMap { Int64($0) }), Datenbank.t(t.kategoriePfad),
                  Datenbank.i(t.mengeGesamt.map(Int64.init)), Datenbank.i(t.posten.map(Int64.init)), Datenbank.i(t.zustandCode.map(Int64.init)), Datenbank.t(t.versandNach), .text(t.nummer)])
        if !t.verkaeufer.isEmpty { try verkaeuferId(t.verkaeufer, bewertung: t.verkaeuferBewertung, prozent: t.verkaeuferProzent) }
        // Felder nur aus getItem (15.11.2026) in die BayWotch-Felder übernehmen; Mindestpreis: ohne reservePriceMet bei Auktion kein Mindestpreis
        let auktion = t.kaufoptionen.contains("AUCTION")
        try abfrage("""
            UPDATE artikel SET subtitle=COALESCE(?, subtitle), ean=COALESCE(?, ean), paypal_accept=COALESCE(?, paypal_accept),
                   reserve_price_set=CASE WHEN ? IS NOT NULL THEN 1 WHEN ? THEN 0 ELSE reserve_price_set END,
                   reserve_price_met=CASE WHEN ? IS NOT NULL THEN ? WHEN ? THEN 0 ELSE reserve_price_met END,
                   mindestgebot_e4=?, bieter=COALESCE(?, bieter), revised=CASE WHEN ? THEN 1 ELSE revised END,
                   outofstock=?, variation=CASE WHEN ? THEN 1 ELSE variation END,
                   start_price=CASE WHEN COALESCE(start_price,0)=0 THEN ? ELSE start_price END
            WHERE article_no=?
            """, [Datenbank.t(t.untertitel), Datenbank.t(t.gtin), Datenbank.i(t.paypal.map { $0 ? 1 : 0 }),
                  Datenbank.i(t.mindestpreisErreicht.map { $0 ? 1 : 0 }), .int(auktion ? 1 : 0),
                  Datenbank.i(t.mindestpreisErreicht.map { $0 ? 1 : 0 }), Datenbank.i(t.mindestpreisErreicht.map { $0 ? 1 : 0 }), .int(auktion ? 1 : 0),
                  Datenbank.i(t.mindestgebotE4), Datenbank.i(t.bieter.map(Int64.init)), .int(t.revision != nil ? 1 : 0),
                  .int(t.nichtVorraetig ? 1 : 0), .int(t.variante ? 1 : 0), Datenbank.i(Datenbank.ersterPreis(t)), .text(t.nummer)])
        if let k = t.kontoTyp, !t.verkaeufer.isEmpty {
            try abfrage("UPDATE verkaeufer SET businesstype=? WHERE user_name=?", [.int(k), .text(t.verkaeufer)])
        }
        try speichereExtra(d.treffer.nummer, d.extra)
        // Zähler für "Ende ohne eBay weitergeschoben" zurücksetzen, wenn eBay den Artikel wieder liefert (Eintrag nur, wenn vorher geschoben wurde).
        if endeOhneEbayGeschoben(t.nummer) > 0 {
            try abfrage("INSERT INTO aenderungsprotokoll VALUES (?,?,?,?,?)", [.text(Datenbank.jetzt), .text(t.nummer), .text("ebay_wieder_erreichbar"), .null, Datenbank.t(t.ende)])
        }
        if d.treffer.beendet { ereignis("Abgleich", "Artikel beendet: \(d.treffer.nummer), Ende \(d.treffer.ende ?? "?"), verkauft \(d.treffer.verkauft.map(String.init) ?? "?")") }
    }

    /// bid_count wie BayWotch: Auktion = Zahl der Gebote; Festpreis = verkaufte Stückzahl
    /// (bei allen 27 in der Aufnahme beendeten Artikeln gilt bid_count = quant_sold für Festpreis).
    /// Liefert eBay keine verkaufte Menge (bei laufenden Festpreisangeboten häufig), bleibt der gespeicherte Wert stehen
    /// (Fehler vom 08.11.2026: vorher wurde dann 0 geschrieben).
    static func gebotsZahl(_ t: Treffer) -> Int? {
        let o = t.kaufoptionen.split(separator: ",")
        if o.contains("AUCTION") { return t.gebote }
        return t.verkauft
    }
}
