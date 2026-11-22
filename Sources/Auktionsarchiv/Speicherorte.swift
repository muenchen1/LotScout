import Foundation
import AppKit
import SwiftUI
import SQLite3

/// Speicherorte (Wunsch Nutzer 20.11.2026): Datenbank und Bilder in den Einstellungen wählen; BayWotch-Bilder in den
/// LotScout-Bilderordner übernehmen, damit LotScout den BayWotch-Ordner pics nicht mehr braucht.
enum Speicherort {
    static let dbName = "lotscout_betrieb.sqlite"
    enum DBWahl: Equatable { case vorhanden(String, Int), neu(String) }

    /// Im gewählten Ordner: liegt dort lotscout_betrieb.sqlite oder genau eine andere gültige LotScout-Datenbank, wird sie
    /// verwendet; sonst wird lotscout_betrieb.sqlite neu und leer angelegt. Ungültige oder mehrere Datenbanken: Fehler.
    static func datenbankImOrdner(_ dir: String) throws -> DBWahl {
        let fm = FileManager.default
        func artikel(_ p: String) -> Int {
            var n = 0
            if let d = try? Datenbank(pfad: p, nurLesen: true) { try? d.abfrage("SELECT COUNT(*) FROM artikel") { st in n = Int(sqlite3_column_int64(st, 0)) } }
            return n
        }
        let bevorzugt = dir + "/" + dbName
        if fm.fileExists(atPath: bevorzugt) {
            let p = try Datenbank.pruefeDatei(bevorzugt)
            guard p.ok else { throw Datenbank.Fehler("\(dbName) in diesem Ordner ist keine gültige LotScout-Datenbank: \(p.meldung)") }
            return .vorhanden(bevorzugt, artikel(bevorzugt))
        }
        let sqlite = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.lowercased().hasSuffix(".sqlite") }.sorted()
        let gueltig = sqlite.filter { (try? Datenbank.pruefeDatei(dir + "/" + $0))?.ok == true }
        if gueltig.count > 1 { throw Datenbank.Fehler("In diesem Ordner liegen mehrere LotScout-Datenbanken (\(gueltig.joined(separator: ", "))). Bitte einen Ordner mit genau einer Datenbank wählen.") }
        if let g = gueltig.first { return .vorhanden(dir + "/" + g, artikel(dir + "/" + g)) }
        return .neu(bevorzugt)
    }

    /// Dateinamen in `von`, deren Artikelnummer in `nummern` steht und für die es in `nach` noch kein Bild gibt
    static func bilderZumKopieren(nummern: Set<String>, von: String, nach: String) -> [String] {
        let fm = FileManager.default
        let endungen: Set<String> = ["jpg", "jpeg", "png", "gif", "webp"]
        func stamm(_ n: String) -> String? { let u = URL(fileURLWithPath: n); return endungen.contains(u.pathExtension.lowercased()) ? u.deletingPathExtension().lastPathComponent : nil }
        let schon = Set(((try? fm.contentsOfDirectory(atPath: nach)) ?? []).compactMap(stamm))
        return ((try? fm.contentsOfDirectory(atPath: von)) ?? []).filter { n in stamm(n).map { nummern.contains($0) && !schon.contains($0) } ?? false }.sorted()
    }

    /// Kopiert und prüft die Größe jeder Datei; eine falsche Kopie wird wieder entfernt und gemeldet. Überschreibt nichts.
    static func kopiereBilder(_ dateien: [String], von: String, nach: String, abgebrochen: () -> Bool = { false },
                              fortschritt: (Int) -> Void = { _ in }) throws -> (kopiert: Int, bytes: Int64, fehler: [String]) {
        let fm = FileManager.default
        try fm.createDirectory(atPath: nach, withIntermediateDirectories: true)
        var k = 0, b: Int64 = 0, fehler: [String] = []
        for (i, d) in dateien.enumerated() {
            if abgebrochen() { break }
            let q = von + "/" + d, z = nach + "/" + d
            if fm.fileExists(atPath: z) { continue }
            do {
                try fm.copyItem(atPath: q, toPath: z)
                let gq = (try fm.attributesOfItem(atPath: q)[.size] as? Int64) ?? -1, gz = (try fm.attributesOfItem(atPath: z)[.size] as? Int64) ?? -2
                if gq == gz { k += 1; b += gz } else { try? fm.removeItem(atPath: z); fehler.append(d) }
            } catch { fehler.append(d) }
            if i % 200 == 0 { fortschritt(i) }
        }
        return (k, b, fehler)
    }
}

extension Datenbank {
    /// Neue leere Datenbank mit dem Aufbau dieser Datenbank (Tabellen und Indizes), ohne Artikel, Ordner, Suchmasken, Preisgruppen,
    /// Verkäufer, Historien und Protokolle. Übernommen werden nur Nachschlagetabellen (Währungen, Kategorien, Feldinfo, system)
    /// und die zwei Systemordner Gelöschte Objekte und Ignorieren.
    func leereKopieAnlegen(_ ziel: String) throws {
        guard !FileManager.default.fileExists(atPath: ziel) else { throw Fehler("Dort liegt schon eine Datei: \(ziel)") }
        var aufbau: [(String, String, String)] = []
        try abfrage("SELECT type, name, sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY CASE type WHEN 'table' THEN 0 ELSE 1 END") { st in
            aufbau.append((Datenbank.text(st, 0) ?? "", Datenbank.text(st, 1) ?? "", Datenbank.text(st, 2) ?? ""))
        }
        var n: OpaquePointer?
        guard sqlite3_open_v2(ziel, &n, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else { sqlite3_close(n); throw Fehler("Neue Datenbank kann nicht angelegt werden: \(ziel)") }
        func exec(_ sql: String) throws {
            var e: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(n, sql, nil, nil, &e) != SQLITE_OK { let m = e.map { String(cString: $0) } ?? "?"; sqlite3_free(e); throw Fehler("Neue Datenbank: \(m)") }
        }
        do {
            try exec("BEGIN")
            for (_, _, sql) in aufbau { try exec(sql) }
            try exec("COMMIT")
            let q = pfad.replacingOccurrences(of: "'", with: "''")
            try exec("ATTACH DATABASE 'file:\(q)?mode=ro' AS quelle")
            try exec("BEGIN")
            let tabellen = Set(aufbau.filter { $0.0 == "table" }.map(\.1))
            for t in ["waehrung", "kategorie", "feldinfo", "system"] where tabellen.contains(t) { try exec("INSERT INTO main.\"\(t)\" SELECT * FROM quelle.\"\(t)\"") }
            try exec("INSERT INTO main.ordner SELECT * FROM quelle.ordner WHERE id IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))")
            try exec("COMMIT")
            try exec("DETACH DATABASE quelle")
            sqlite3_close(n)
        } catch {
            sqlite3_close(n); try? FileManager.default.removeItem(atPath: ziel); throw error
        }
        ereignis("Info", "Neue leere Datenbank angelegt: \(ziel)")
    }
}

extension AppZustand {
    /// Einstellungen > Speicherorte > Datenbank: Ordner wählen, vorhandene Datenbank verwenden oder leere anlegen, Neustart
    func datenbankOrtWaehlen() {
        guard let db, !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist"; return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.directoryURL = URL(fileURLWithPath: (Pfade.datenbank as NSString).deletingLastPathComponent)
        p.prompt = "Diesen Ordner verwenden"
        p.message = "Ordner für die LotScout-Datenbank wählen. Liegt dort eine LotScout-Datenbank, wird sie verwendet; sonst wird eine neue leere angelegt."
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            let wahl = try Speicherort.datenbankImOrdner(url.path)
            let a = NSAlert()
            switch wahl {
            case let .vorhanden(pfad, n):
                if pfad == Pfade.datenbank { status = "Diese Datenbank ist schon eingestellt"; return }
                a.messageText = "Vorhandene Datenbank verwenden?"
                a.informativeText = "\(pfad)\n\(n) Artikel.\n\nLotScout arbeitet danach mit dieser Datenbank. Die bisherige bleibt unverändert liegen:\n\(Pfade.datenbank)\n\nLotScout startet neu."
                a.addButton(withTitle: "Verwenden")
            case let .neu(pfad):
                a.messageText = "Neue leere Datenbank anlegen?"
                a.informativeText = "Im Ordner liegt keine LotScout-Datenbank. Angelegt wird:\n\(pfad)\n\nLeer heißt: keine Artikel, Ordner (außer Gelöschte Objekte und Ignorieren), Suchmasken, Preisgruppen und Verkäufer. Übernommen werden nur Währungen und Kategorien.\n\nDie bisherige Datenbank bleibt unverändert liegen:\n\(Pfade.datenbank)\n\nLotScout startet neu."
                a.addButton(withTitle: "Anlegen und verwenden")
            }
            a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let ziel: String
            switch wahl { case let .vorhanden(pfad, _): ziel = pfad; case let .neu(pfad): try db.leereKopieAnlegen(pfad); ziel = pfad }
            db.ereignis("Info", "Speicherort der Datenbank geändert: \(Pfade.datenbank) -> \(ziel)")
            UserDefaults.standard.set(ziel, forKey: "datenbank")
            neustarten(grund: "Speicherort der Datenbank geändert:\n\(ziel)\n\nLotScout startet neu.")
        } catch { fehler = error.localizedDescription }
    }

    /// Einstellungen > Speicherorte > Bilder: Ordner wählen; vorhandene Bilder werden verwendet, nichts wird verschoben. Neustart.
    func bilderOrtWaehlen() {
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist"; return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.directoryURL = URL(fileURLWithPath: Pfade.bilderNeu)
        p.prompt = "Diesen Ordner verwenden"
        p.message = "Ordner für die Bilder von LotScout wählen. Bilder, die dort schon liegen, werden verwendet."
        guard p.runModal() == .OK, let url = p.url, url.path != Pfade.bilderNeu else { return }
        let n = Gesamtsicherung.zaehleDateien(url.path).anzahl
        let a = NSAlert(); a.messageText = "Bilderordner umstellen?"
        a.informativeText = "\(url.path)\nDort liegen \(n) Dateien; LotScout verwendet sie.\n\nDer bisherige Ordner bleibt unverändert liegen:\n\(Pfade.bilderNeu)\nBilder werden nicht verschoben. Zum Mitnehmen den Inhalt im Finder kopieren.\n\nLotScout startet neu."
        a.addButton(withTitle: "Umstellen"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        db?.ereignis("Info", "Bilderordner geändert: \(Pfade.bilderNeu) -> \(url.path)")
        UserDefaults.standard.set(url.path, forKey: "bilderNeu")
        neustarten(grund: "Bilderordner geändert:\n\(url.path)\n\nLotScout startet neu.")
    }

    /// Menü Datenbank: Bilder aller Artikel der Datenbank aus dem BayWotch-Ordner pics in den LotScout-Bilderordner kopieren.
    /// Danach liest LotScout pics nicht mehr, wenn alles fehlerfrei kopiert ist (Neustart).
    func bilderUebernehmenMenue() {
        guard let db, !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist"; return }
        let von = Pfade.bilder, nach = Pfade.bilderNeu
        var nummern = Set<String>()
        do { try db.abfrage("SELECT article_no FROM artikel") { st in if let n = Datenbank.text(st, 0) { nummern.insert(n) } } }
        catch { fehler = error.localizedDescription; return }
        let liste = Speicherort.bilderZumKopieren(nummern: nummern, von: von, nach: nach)
        let bytes = liste.reduce(Int64(0)) { $0 + ((try? FileManager.default.attributesOfItem(atPath: von + "/" + $1)[.size] as? Int64) ?? 0) }
        let a = NSAlert()
        if liste.isEmpty {
            a.messageText = "Alle Bilder liegen schon im LotScout-Bilderordner"
            a.informativeText = "Für keinen Artikel der Datenbank fehlt dort ein Bild aus dem BayWotch-Ordner.\n\nSoll LotScout den BayWotch-Ordner ab dem nächsten Start nicht mehr lesen?"
            a.addButton(withTitle: "Nicht mehr lesen und neu starten"); a.addButton(withTitle: "Abbrechen")
            if Pfade.baywotchBilderLesen, a.runModal() == .alertFirstButtonReturn {
                UserDefaults.standard.set(false, forKey: Pfade.schluesselBaywotchLesen)
                db.ereignis("Info", "BayWotch-Bilderordner wird nicht mehr gelesen")
                neustarten(grund: "LotScout liest den BayWotch-Bilderordner nicht mehr.\n\nLotScout startet neu.")
            } else if !Pfade.baywotchBilderLesen { status = "Alle Bilder liegen im LotScout-Bilderordner; BayWotch-Ordner wird schon nicht mehr gelesen" }
            return
        }
        a.messageText = "\(liste.count) Bilder in den LotScout-Bilderordner kopieren?"
        a.informativeText = String(format: "%.2f GB", Double(bytes) / 1e9) + " von\n\(von)\nnach\n\(nach)\n\nKopiert werden nur Bilder von Artikeln in der Datenbank, die dort noch fehlen. Im BayWotch-Ordner wird nichts geändert. Jede Kopie wird mit der Dateigröße geprüft. Stop in der Statusleiste hält an.\n\nSind danach alle Bilder fehlerfrei kopiert, liest LotScout den BayWotch-Ordner nicht mehr (nach dem Neustart)."
        a.addButton(withTitle: "Kopieren"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        laeuft = true; abbruch = false
        let gesamt = liste.count
        Task {
            let beginn = Date()
            let r = try? await Task.detached { () throws -> (Int, Int64, [String]) in
                let x = try Speicherort.kopiereBilder(liste, von: von, nach: nach,
                    abgebrochen: { DispatchQueue.main.sync { self.abbruch } },
                    fortschritt: { i in DispatchQueue.main.async { self.status = "Bilder kopieren … \(i)/\(gesamt)" } })
                return (x.kopiert, x.bytes, x.fehler)
            }.value
            laeuft = false
            guard let (k, b, f) = r else { fehler = "Bilder kopieren fehlgeschlagen"; return }
            let rest = Speicherort.bilderZumKopieren(nummern: nummern, von: von, nach: nach).count
            let text = "\(k) Bilder kopiert (" + String(format: "%.2f GB", Double(b) / 1e9) + ", \(Int(Date().timeIntervalSince(beginn))) s)" + (f.isEmpty ? "" : ", \(f.count) fehlerhaft: \(f.prefix(5).joined(separator: ", "))") + ", noch fehlend \(rest)"
            db.ereignis("Info", "BayWotch-Bilder übernommen: " + text)
            if rest == 0 && f.isEmpty {
                UserDefaults.standard.set(false, forKey: Pfade.schluesselBaywotchLesen)
                db.ereignis("Info", "BayWotch-Bilderordner wird nicht mehr gelesen")
                neustarten(grund: "Bilder übernommen: \(text).\n\nLotScout liest den BayWotch-Bilderordner ab jetzt nicht mehr.\n\nLotScout startet neu.")
            } else { status = "Bilder übernehmen: " + text + (abbruch ? " (angehalten)" : "") }
        }
    }
}

/// Einstellungen > Speicherorte
struct SpeicherorteAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @AppStorage(Pfade.schluesselBaywotchLesen) private var baywotchLesen = true
    private func zeile(_ titel: String, _ pfad: String, waehlen: (() -> Void)?) -> some View {
        GridRow {
            Text(titel)
            // Breiten so, dass beide Schaltflächen in das 600 Punkte breite Fenster passen (Bild 321: rechts abgeschnitten)
            Text(pfad).font(.caption).lineLimit(1).truncationMode(.middle).help(pfad).frame(width: 260, alignment: .leading)
            HStack(spacing: 6) {
                if let waehlen { Button("Wählen …", action: waehlen).help("Anderen Ordner wählen") }
                Button("Zeigen") { NSWorkspace.shared.selectFile(pfad, inFileViewerRootedAtPath: "") }.help("Im Finder zeigen")
            }.fixedSize()
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                zeile("Datenbank", Pfade.datenbank) { z.datenbankOrtWaehlen() }
                zeile("Bilder", Pfade.bilderNeu) { z.bilderOrtWaehlen() }
                zeile("BayWotch-Bilder", Pfade.bilder, waehlen: nil)
                GridRow { Text(""); Toggle("BayWotch-Bilder mitlesen (nur lesen, ändert dort nichts)", isOn: $baywotchLesen).gridCellColumns(2) }
            }
            Text("Liegt im gewählten Datenbank-Ordner eine LotScout-Datenbank, wird sie verwendet, sonst wird eine leere angelegt. Bilder im gewählten Ordner werden verwendet. Danach startet LotScout neu; der bisherige Ort bleibt unverändert. \"Mitlesen\" gilt ab dem nächsten Start. Bilder aus dem BayWotch-Ordner übernehmen: Menü Datenbank.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
