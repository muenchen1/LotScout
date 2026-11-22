import Foundation
import SQLite3
import AppKit
import SwiftUI

/// Datenbank sichern, prüfen, komprimieren, reparieren und wiederherstellen (15.11.2026, Voraussetzung für den Parallelbetrieb).
/// Gesichert wird nur die Datenbankdatei (wie BayWotch "Datenbank sichern"); Bilder (pics, pics_neu) und Einstellungen nicht.
extension Datenbank {
    /// Konsistente Kopie der geöffneten Datenbank (VACUUM INTO, dabei komprimiert), danach Prüfung der Kopie.
    func sichern(nach ziel: String) throws {
        if FileManager.default.fileExists(atPath: ziel) { throw Fehler("Die Datei gibt es schon: \(ziel)") }
        try FileManager.default.createDirectory(atPath: (ziel as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = try abfrage("VACUUM INTO ?", [.text(ziel)])
        let probe = try Datenbank.pruefeDatei(ziel)
        guard probe.ok else { try? FileManager.default.removeItem(atPath: ziel); throw Fehler("Sicherung fehlerhaft: \(probe.meldung)") }
        let soll = try zeilenJeTabelle(), ist = try Datenbank.zeilenJeTabelle(datei: ziel)
        guard soll == ist else { try? FileManager.default.removeItem(atPath: ziel); throw Fehler("Sicherung unvollständig: Zeilenzahlen weichen ab") }
    }

    /// PRAGMA integrity_check der geöffneten Datenbank
    func pruefen() -> (ok: Bool, meldung: String) {
        var zeilen: [String] = []
        _ = try? abfrage("PRAGMA integrity_check(20)") { st in zeilen.append(Datenbank.text(st, 0) ?? "") }
        return (zeilen == ["ok"], zeilen.joined(separator: "\n"))
    }

    func komprimieren() throws { try ausfuehren("VACUUM") }

    /// Reparatur, Teil 1 (15.11.2026, nach Prüfbericht Codex Abend überarbeitet): Kopie des jetzigen Stands, daraus mit
    /// "sqlite3 .recover" alle lesbaren Daten in eine neue Datei. Tabellen lost_and_found (Inhalte, deren Tabelle SQLite nicht
    /// mehr ermitteln konnte) werden NICHT verworfen, sondern in eine eigene Datei <reste> kopiert und erst dann aus der neuen
    /// Datei entfernt. Ergebnis wird geprüft (integrity_check und Pflichtschema), aber noch nicht übernommen: Der Aufrufer
    /// zeigt die Zahlen und übernimmt erst nach Bestätigung mit wiederherstellen(aus:). integrity_check belegt keine Vollständigkeit.
    func reparaturVorbereiten(ordner: String, vorher: String, neu: String, reste: String) throws -> (zahlen: [String: Int64], resteZeilen: Int64) {
        try FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: pfad, toPath: vorher)
        let sh = Process(); sh.launchPath = "/bin/sh"
        sh.arguments = ["-c", "/usr/bin/sqlite3 \"$1\" .recover | /usr/bin/sqlite3 \"$2\"", "reparatur", vorher, neu]
        sh.standardError = FileHandle.nullDevice
        try sh.run(); sh.waitUntilExit()
        guard FileManager.default.fileExists(atPath: neu) else { throw Fehler("Reparatur ohne Ergebnis. Bitte eine Sicherung wiederherstellen.") }
        var resteZeilen: Int64 = 0
        do {
            let d = try Datenbank(pfad: neu, nurLesen: true)
            var tabellen: [String] = []
            _ = try d.abfrage("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'lost_and_found%'") { st in tabellen.append(Datenbank.text(st, 0) ?? "") }
            if !tabellen.isEmpty {
                var w: OpaquePointer?
                guard sqlite3_open_v2(neu, &w, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { sqlite3_close(w); throw Fehler("Reparaturdatei nicht beschreibbar") }
                defer { sqlite3_close(w) }
                func exec(_ sql: String) throws { if sqlite3_exec(w, sql, nil, nil, nil) != SQLITE_OK { throw Fehler(String(cString: sqlite3_errmsg(w))) } }
                try exec("ATTACH DATABASE '\(reste.replacingOccurrences(of: "'", with: "''"))' AS reste")
                for t in tabellen {
                    _ = try d.abfrage("SELECT count(*) FROM \"\(t)\"") { st in resteZeilen += Datenbank.zahl(st, 0) ?? 0 }
                    try exec("CREATE TABLE reste.\"\(t)\" AS SELECT * FROM main.\"\(t)\"")
                    try exec("DROP TABLE main.\"\(t)\"")
                }
                try exec("DETACH DATABASE reste")
            }
        }
        let p = try Datenbank.pruefeDatei(neu)
        guard p.ok else { throw Fehler("Reparatur ohne Erfolg: \(p.meldung). Bitte eine Sicherung wiederherstellen.") }
        return (try Datenbank.zeilenJeTabelle(datei: neu), resteZeilen)
    }

    /// Reparatur in einem Schritt (nur für den Prüflauf): vorbereiten und übernehmen.
    func reparieren(ordner: String, vorher: String, neu: String) throws -> String {
        let reste = (neu as NSString).deletingPathExtension + "_reste.sqlite"
        let r = try reparaturVorbereiten(ordner: ordner, vorher: vorher, neu: neu, reste: reste)
        try wiederherstellen(aus: neu)
        let r2 = pruefen()
        guard r2.ok else { throw Fehler("Reparatur ohne Erfolg: \(r2.meldung). Bitte eine Sicherung wiederherstellen.") }
        return "Gerettet: \(r.zahlen["artikel"] ?? 0) Artikel, \(r.zahlen["ordner"] ?? 0) Ordner; Reste ohne Zuordnung: \(r.resteZeilen) Zeilen, gesondert erhalten in \(r.resteZeilen > 0 ? reste : "-"). Stand vor der Reparatur: \(vorher)"
    }

    /// Ersetzt den Inhalt der geöffneten Datenbank durch die Datei (SQLite Backup-Schnittstelle, Seite für Seite).
    /// Vorher wird die Datei geprüft: lesbar, integrity_check ok, LotScout-Tabellen vorhanden.
    func wiederherstellen(aus quelle: String) throws {
        let p = try Datenbank.pruefeDatei(quelle)
        guard p.ok else { throw Fehler("Die Sicherung ist nicht in Ordnung: \(p.meldung)") }
        var src: OpaquePointer?
        guard sqlite3_open_v2(quelle, &src, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(src); throw Fehler("Sicherung kann nicht geöffnet werden") }
        defer { sqlite3_close(src) }
        guard let b = sqlite3_backup_init(verbindung, "main", src, "main") else { throw Fehler("Wiederherstellen nicht möglich: \(String(cString: sqlite3_errmsg(verbindung)))") }
        let rc = sqlite3_backup_step(b, -1)
        sqlite3_backup_finish(b)
        guard rc == SQLITE_DONE else { throw Fehler("Wiederherstellen abgebrochen (SQLite \(rc)): \(String(cString: sqlite3_errmsg(verbindung)))") }
    }

    /// Prüft eine Datei: SQLite, integrity_check ok, Tabellen artikel, ordner und suchmaske vorhanden.
    static func pruefeDatei(_ datei: String) throws -> (ok: Bool, meldung: String) {
        guard FileManager.default.fileExists(atPath: datei) else { return (false, "Datei fehlt") }
        var d: OpaquePointer?
        guard sqlite3_open_v2(datei, &d, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(d); return (false, "keine SQLite-Datei") }
        defer { sqlite3_close(d) }
        func werte(_ sql: String) -> [String]? {
            var st: OpaquePointer?; var l: [String] = []
            guard sqlite3_prepare_v2(d, sql, -1, &st, nil) == SQLITE_OK else { sqlite3_finalize(st); return nil }
            while sqlite3_step(st) == SQLITE_ROW { l.append(sqlite3_column_text(st, 0).map { String(cString: $0) } ?? "") }
            sqlite3_finalize(st); return l
        }
        guard let tabellen = werte("SELECT name FROM sqlite_master WHERE type='table'") else { return (false, "keine SQLite-Datei") }
        let fehlt = ["artikel", "ordner", "suchmaske"].filter { !tabellen.contains($0) }
        if !fehlt.isEmpty { return (false, "keine LotScout-Datenbank (es fehlt: \(fehlt.joined(separator: ", ")))") }
        // Schemastand (Prüfbericht Codex 22.11.2026 Abend): Eine Sicherung aus einer neueren LotScout-Fassung wird abgelehnt,
        // bevor irgendetwas ersetzt wird (gilt für Datenbank- und Gesamtwiederherstellung und Reparatur, alle prüfen hier).
        let stand = Int32(werte("PRAGMA user_version")?.first ?? "0") ?? 0
        if stand > Datenbank.schemaVersion {
            return (false, "Sie stammt aus einer neueren LotScout-Fassung (Schemastand \(stand), dieses Programm kennt \(Datenbank.schemaVersion)). Bitte die neuere Fassung verwenden. Es wurde nichts verändert.")
        }
        // Pflichtschema (15.11.2026, Prüfbericht Codex Abend): alle Tabellen und Kernspalten aus dem Umzug. Spalten und Tabellen,
        // die LotScout beim Start selbst nachrüstet, dürfen in älteren Sicherungen fehlen.
        var mangel: [String] = []
        for (t, spalten) in Datenbank.pflichtSchema.sorted(by: { $0.key < $1.key }) {
            guard tabellen.contains(t) else { mangel.append("Tabelle \(t)"); continue }
            let da = Set(werte("SELECT name FROM pragma_table_info('\(t)')") ?? [])
            mangel += spalten.filter { !da.contains($0) }.map { "\(t).\($0)" }
        }
        if !mangel.isEmpty { return (false, "Aufbau passt nicht zu LotScout (es fehlt: \(mangel.prefix(12).joined(separator: ", "))\(mangel.count > 12 ? " …" : ""))") }
        let ic = werte("PRAGMA integrity_check(20)") ?? ["nicht lesbar"]
        return (ic == ["ok"], ic.joined(separator: "\n"))
    }

    static let pflichtSchema: [String: [String]] = [
        "artikel": ["article_no", "ordner_id", "artikelgruppe_id", "neupreis_e4", "max_gebot_e4", "notiz_baywotch", "article_name", "current_bid",
                    "buyitnow_price", "currency_id", "exchange_rate", "ends", "finished", "invalid", "bid_count", "quant_sold", "update_date"],
        "ordner": ["id", "name", "ueberordner_id"],
        "suchmaske": ["folder_id", "filter_name", "filter_value"],
        "artikelgruppe": ["id", "name", "neupreis_e4", "max_gebot_e4"],
        "gruppenpreis_historie": [], "waehrung": ["id", "code"], "verkaeufer": [], "kategorie": [], "transaktion": [], "menge": [], "feldinfo": [],
    ]

    /// Zeilenzahl je Tabelle (für den Vergleich Original und Sicherung)
    func zeilenJeTabelle() throws -> [String: Int64] {
        var t: [String] = []
        _ = try abfrage("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name") { st in t.append(Datenbank.text(st, 0) ?? "") }
        var m: [String: Int64] = [:]
        for n in t { _ = try abfrage("SELECT count(*) FROM \"\(n)\"") { st in m[n] = Datenbank.zahl(st, 0) ?? 0 } }
        return m
    }
    static func zeilenJeTabelle(datei: String) throws -> [String: Int64] {
        let d = try Datenbank(pfad: datei, nurLesen: true)
        return try d.zeilenJeTabelle()
    }

    /// Prüfsumme über den Inhalt jeder Tabelle (für den Prüflauf; Reihenfolge nach rowid)
    func inhaltsSumme() throws -> [String: String] {
        var t: [String] = []
        _ = try abfrage("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name") { st in t.append(Datenbank.text(st, 0) ?? "") }
        var m: [String: String] = [:]
        for n in t {
            var h: UInt64 = 1469598103934665603, zeilen = 0
            _ = try abfrage("SELECT * FROM \"\(n)\" ORDER BY rowid") { st in
                zeilen += 1
                for i in 0..<sqlite3_column_count(st) {
                    let s = sqlite3_column_text(st, i).map { String(cString: $0) } ?? "∅"
                    for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
                    h = (h ^ 0x1f) &* 1099511628211
                }
            }
            m[n] = "\(zeilen):\(String(h, radix: 16))"
        }
        return m
    }
}

extension AppZustand {
    static var sicherungsOrdner: String { UserDefaults.standard.string(forKey: "sicherung.ordner") ?? Pfade.lotscout + "/Sicherungen" }

    func sicherungsName(_ zusatz: String = "") -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyyMMdd_HHmmss"
        return "LotScout_Sicherung_\(f.string(from: Date()))\(zusatz).sqlite"
    }

    /// Neueste Sicherungsdatei im Sicherungsordner (auch in Gesamtsicherungs-Ordnern)
    static func letzteSicherung() -> String? {
        let fm = FileManager.default, o = sicherungsOrdner
        guard let e = fm.enumerator(atPath: o) else { return nil }
        var beste: (String, Date)?
        for case let p as String in e where p.hasSuffix(".sqlite") && !p.contains("_repariert") && !p.contains("_Reste") {
            let voll = o + "/" + p
            if let d = (try? fm.attributesOfItem(atPath: voll))?[.modificationDate] as? Date, beste == nil || d > beste!.1 { beste = (voll, d) }
        }
        return beste?.0
    }

    /// Menü Datenbank > Datenbank sichern …
    func datenbankSichern() {
        guard let db else { return }
        let p = NSSavePanel()
        try? FileManager.default.createDirectory(atPath: AppZustand.sicherungsOrdner, withIntermediateDirectories: true)
        p.directoryURL = URL(fileURLWithPath: AppZustand.sicherungsOrdner)
        p.nameFieldStringValue = (sicherungsName() as NSString).deletingPathExtension   // Endung hängt der Dialog selbst an (sonst .sqlite.sqlite, gefunden 15.11.2026)
        p.allowedContentTypes = [.init(filenameExtension: "sqlite")!]
        p.message = "Gesichert wird die Datenbank. Bilder (pics, pics_neu) und Einstellungen sind nicht enthalten."
        guard p.runModal() == .OK, let url = p.url else { return }
        status = "Datenbank wird gesichert …"
        do {
            try db.sichern(nach: url.path)
            let mb = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0) / 1_000_000
            db.ereignis("Info", "Datenbank gesichert nach \(url.path) (\(mb) MB, geprüft)")
            UserDefaults.standard.set(Datenbank.jetzt, forKey: "sicherung.zuletzt")
            let weg = SicherungsAufbewahrung.aufraeumen(ordner: url.deletingLastPathComponent().path, art: .datenbank)
            if !weg.isEmpty { db.ereignis("Info", "Ältere Datenbanksicherungen in den Papierkorb: " + weg.joined(separator: ", ")) }
            status = "Datenbank gesichert: \(url.lastPathComponent) (\(mb) MB, geprüft)" + (weg.isEmpty ? "" : ", \(weg.count) ältere in den Papierkorb")
        } catch { fehler = error.localizedDescription; status = "" }
    }

    /// Menü Datenbank > Datenbank prüfen und reparieren …
    func datenbankPruefen() {
        guard let db else { return }
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist (oder Stop)"; return }   // Prüfbericht Codex 15.11. Abend
        status = "Datenbank wird geprüft …"
        let r = db.pruefen()
        if r.ok {
            db.ereignis("Info", "Datenbank geprüft: in Ordnung")
            status = "Datenbank geprüft: in Ordnung"
            let a = NSAlert(); a.messageText = "Datenbank in Ordnung"; a.informativeText = "Die Prüfung (integrity_check) hat keine Fehler gefunden."; a.runModal()
            return
        }
        db.ereignis("Fehler", "Datenbankprüfung: \(r.meldung)")
        let a = NSAlert(); a.alertStyle = .critical; a.messageText = "Die Datenbank hat Fehler"
        a.informativeText = "\(r.meldung.prefix(600))\n\nReparieren legt zuerst eine Kopie des jetzigen Stands an, rettet alle lesbaren Daten in eine neue Datenbank und prüft das Ergebnis. Dabei können beschädigte Teile fehlen; die letzte Sicherung ist dann der sicherere Weg."
        a.addButton(withTitle: "Reparieren"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { status = ""; return }
        do {
            let neu = AppZustand.sicherungsOrdner + "/" + sicherungsName("_repariert")
            let alt = AppZustand.sicherungsOrdner + "/" + sicherungsName("_vor_Reparatur")
            let reste = AppZustand.sicherungsOrdner + "/" + sicherungsName("_Reste_ohne_Zuordnung")
            status = "Datenbank wird repariert …"
            let r = try db.reparaturVorbereiten(ordner: AppZustand.sicherungsOrdner, vorher: alt, neu: neu, reste: reste)
            // Vor der Übernahme die geretteten Zahlen neben die letzte Sicherung stellen (integrity_check belegt keine Vollständigkeit)
            let letzte = AppZustand.letzteSicherung()
            let vergleich = letzte.flatMap { try? Datenbank.zeilenJeTabelle(datei: $0) }
            func z(_ m: [String: Int64]?, _ t: String) -> String { m?[t].map(String.init) ?? "-" }
            var text = "Gerettet in einer neuen Datei (noch nicht übernommen):\n"
            for t in ["artikel", "ordner", "artikelgruppe", "preis_menge_historie", "suchmaske"] {
                text += "\(t): \(z(r.zahlen, t))" + (vergleich != nil ? "   (letzte Sicherung: \(z(vergleich, t)))" : "") + "\n"
            }
            text += "\nReste ohne Zuordnung: \(r.resteZeilen) Zeilen" + (r.resteZeilen > 0 ? ", gesondert erhalten in \((reste as NSString).lastPathComponent)" : "")
            text += "\nStand vor der Reparatur: \((alt as NSString).lastPathComponent)"
            text += letzte.map { "\nLetzte Sicherung: \(($0 as NSString).lastPathComponent)" } ?? "\nKeine Sicherung im Sicherungsordner gefunden."
            let b = NSAlert(); b.messageText = "Reparatur übernehmen?"; b.informativeText = text + "\n\nFehlen Daten, ist die letzte Sicherung der sicherere Weg."
            b.addButton(withTitle: "Übernehmen"); b.addButton(withTitle: "Nicht übernehmen")
            guard b.runModal() == .alertFirstButtonReturn else {
                db.ereignis("Warnung", "Reparatur vorbereitet, aber nicht übernommen: \(neu)"); status = "Reparatur nicht übernommen"; return
            }
            try db.wiederherstellen(aus: neu)
            let r2 = db.pruefen()
            guard r2.ok else { throw Datenbank.Fehler("Reparatur ohne Erfolg: \(r2.meldung). Bitte eine Sicherung wiederherstellen.") }
            db.ereignis("Warnung", "Datenbank repariert und übernommen. \(text.replacingOccurrences(of: "\n", with: "; "))")
            neustarten(grund: "Datenbank repariert. LotScout startet neu.")
        } catch { fehler = error.localizedDescription; status = "" }
    }

    /// Menü Datenbank > Datenbank komprimieren
    func datenbankKomprimieren() {
        guard let db else { return }
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist (oder Stop)"; return }   // Prüfbericht Codex 15.11. Abend
        let vorher = (try? FileManager.default.attributesOfItem(atPath: db.pfad)[.size] as? Int64) ?? 0
        status = "Datenbank wird komprimiert …"
        do {
            try db.komprimieren()
            let nachher = (try? FileManager.default.attributesOfItem(atPath: db.pfad)[.size] as? Int64) ?? 0
            db.ereignis("Info", "Datenbank komprimiert: \(vorher / 1_000_000) MB auf \(nachher / 1_000_000) MB")
            status = "Datenbank komprimiert: \(vorher / 1_000_000) MB auf \(nachher / 1_000_000) MB"
        } catch { fehler = error.localizedDescription; status = "" }
    }

    /// Menü Datenbank > Sicherung wiederherstellen …
    func sicherungWiederherstellen() {
        guard let db else { return }
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist (oder Stop)"; return }   // Prüfbericht Codex 15.11. Abend
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: AppZustand.sicherungsOrdner)
        p.allowedContentTypes = [.init(filenameExtension: "sqlite")!]
        p.message = "Sicherung auswählen. Der jetzige Stand wird vorher automatisch gesichert."
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            let pr = try Datenbank.pruefeDatei(url.path)
            guard pr.ok else { throw Datenbank.Fehler("Diese Datei kann nicht wiederhergestellt werden: \(pr.meldung)") }
            let zahlen = try Datenbank.zeilenJeTabelle(datei: url.path)
            let a = NSAlert(); a.messageText = "Sicherung wiederherstellen?"
            a.informativeText = "\(url.lastPathComponent)\n\(zahlen["artikel"] ?? 0) Artikel, \(zahlen["ordner"] ?? 0) Ordner.\n\nDer jetzige Stand wird ersetzt. Vorher legt LotScout automatisch eine Sicherung des jetzigen Stands an. Danach startet LotScout neu."
            a.addButton(withTitle: "Wiederherstellen"); a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            status = "Jetziger Stand wird gesichert …"
            let vorher = AppZustand.sicherungsOrdner + "/" + sicherungsName("_vor_Wiederherstellung")
            try db.sichern(nach: vorher)
            status = "Sicherung wird wiederhergestellt …"
            try db.wiederherstellen(aus: url.path)
            db.ereignis("Info", "Sicherung wiederhergestellt: \(url.path); Stand vorher gesichert in \(vorher)")
            neustarten(grund: "Sicherung wiederhergestellt. LotScout startet neu.")
        } catch { fehler = error.localizedDescription; status = "" }
    }

    /// Startet LotScout neu (nach Wiederherstellen und Reparieren), damit alle Daten und Schemaergänzungen frisch geladen werden.
    /// Neustart durch LotScout selbst (Wiederherstellung, Ortswechsel): ohne Aufräumen beim Beenden (22.11.2026), damit ein gerade
    /// zurückgespielter Stand nicht sofort durch das Aufräumen verändert wird.
    static var neustartOhneAufraeumen = false
    func neustarten(grund: String) {
        let a = NSAlert(); a.messageText = grund; a.runModal()
        AppZustand.neustartOhneAufraeumen = true
        let pfad = Bundle.main.bundlePath, pid = ProcessInfo.processInfo.processIdentifier
        let task = Process(); task.launchPath = "/bin/sh"
        // erst öffnen, wenn dieses Programm wirklich beendet ist (Aufräumen beim Beenden kann dauern)
        task.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.5; done; /usr/bin/open \"\(pfad)\""]
        try? task.run()
        NSApplication.shared.terminate(nil)
    }
}


/// Alte Sicherungen aufräumen (Wunsch Nutzer 22.11.2026: "aus meiner Sicht reicht eine", für andere Nutzer einstellbar).
/// Nach jeder neuen, geprüften Sicherung werden ältere Sicherungen derselben Art im selben Ordner in den Papierkorb gelegt,
/// bis nur noch die eingestellte Zahl übrig ist (die neue zählt mit). Nur Dateien und Ordner mit den LotScout-Namen; alles
/// andere im Ordner bleibt unberührt. Papierkorb statt endgültig, damit ein Irrtum rückgängig zu machen ist.
enum SicherungsAufbewahrung {
    enum Art: String { case datenbank = "LotScout_Sicherung_", gesamt = "LotScout_Gesamtsicherung_", vorUpdate = "LotScout_vor_Update_" }
    static let schluesselDatenbank = "sicherung.behaltenDatenbank"
    static let schluesselGesamt = "sicherung.behaltenGesamt"
    /// Eingestellte Zahl, Vorgabe 1 (nicht gesetzt = 1); Sicherungen vor einem Update: immer 1
    static func anzahl(_ art: Art) -> Int {
        switch art {
        case .vorUpdate: return 1
        case .datenbank: let v = UserDefaults.standard.integer(forKey: schluesselDatenbank); return v > 0 ? v : 1
        case .gesamt: let v = UserDefaults.standard.integer(forKey: schluesselGesamt); return v > 0 ? v : 1
        }
    }
    /// Rückgabe: Namen der in den Papierkorb gelegten Einträge
    @discardableResult
    static func aufraeumen(ordner: String, art: Art, behalten: Int? = nil, papierkorb: Bool = true) -> [String] {
        let fm = FileManager.default
        let n = max(1, behalten ?? anzahl(art))
        let namen = ((try? fm.contentsOfDirectory(atPath: ordner)) ?? []).filter { name in
            guard name.hasPrefix(art.rawValue) else { return false }
            var ordnerTyp: ObjCBool = false
            fm.fileExists(atPath: ordner + "/" + name, isDirectory: &ordnerTyp)
            // Gesamtsicherungen zählen nur, wenn sie fertig sind (Inhalt.txt wird zuletzt geschrieben). Unfertige Ordner, z. B. nach
            // Beenden während der Sicherung (22.11.2026 22:15), werden weder mitgezählt noch angefasst (Prüfung SA4).
            return art == .gesamt ? (ordnerTyp.boolValue && fm.fileExists(atPath: ordner + "/" + name + "/" + Gesamtsicherung.inhaltDatei))
                                  : (!ordnerTyp.boolValue && name.hasSuffix(".sqlite"))
        }
        func datum(_ name: String) -> Date {
            let a = try? fm.attributesOfItem(atPath: ordner + "/" + name)
            return (a?[.creationDate] as? Date) ?? (a?[.modificationDate] as? Date) ?? .distantPast
        }
        let sortiert = namen.sorted { datum($0) > datum($1) }
        var weg: [String] = []
        for name in sortiert.dropFirst(n) {
            let u = URL(fileURLWithPath: ordner + "/" + name)
            // papierkorb: false nur im Prüflauf (Testdateien unter /tmp sollen nicht im Papierkorb des Nutzers landen)
            if (papierkorb ? (try? fm.trashItem(at: u, resultingItemURL: nil)) : (try? fm.removeItem(at: u))) != nil { weg.append(name) }
        }
        return weg
    }
}

/// Einstellungsbereich "Sicherungen aufbewahren"
struct SicherungsAufbewahrungAnsicht: View {
    @AppStorage(SicherungsAufbewahrung.schluesselDatenbank) private var db = 1
    @AppStorage(SicherungsAufbewahrung.schluesselGesamt) private var gesamt = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Stepper("Datenbanksicherungen aufbewahren: \(max(1, db))", value: $db, in: 1...20)
            Stepper("Gesamtsicherungen aufbewahren: \(max(1, gesamt))", value: $gesamt, in: 1...20)
            Text("Nach jeder neuen, geprüften Sicherung legt LotScout ältere Sicherungen derselben Art aus demselben Ordner in den Papierkorb, bis nur noch diese Zahl übrig ist. Von den Sicherungen vor einem Update bleibt immer die letzte. Andere Dateien im Ordner bleiben unberührt.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
