import Foundation
import SQLite3

/// Prüflauf Sichern, Prüfen, Komprimieren und Wiederherstellen (15.11.2026).
/// Startargument -sicherungstest, nur mit -datenbank <Kopie>. Soll und Ist je Fall, Exitcode 1 bei Fehlern.
@MainActor
enum SicherungsTest {
    static var fehler = 0
    static func pruefe(_ ok: Bool, _ text: String) { print((ok ? "OK    " : "FEHLER") + " " + text); if !ok { fehler += 1 } }
    static func sek(_ t: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(t)) }

    /// -reparaturtest: auf einer absichtlich beschädigten Kopie prüfen und reparieren
    static func reparatur(db: Datenbank) {
        let o = NSTemporaryDirectory() + "lotscout_reparaturtest_\(ProcessInfo.processInfo.processIdentifier)"
        defer { try? FileManager.default.removeItem(atPath: o) }
        let p0 = db.pruefen()
        pruefe(!p0.ok, "R1 Beschädigung erkannt: \(p0.meldung.split(separator: "\n").prefix(3).joined(separator: " | "))")
        do {
            let t = Date()
            let bericht = try db.reparieren(ordner: o, vorher: o + "/vorher.sqlite", neu: o + "/neu.sqlite")
            print("   \(bericht) (\(sek(t)))")
            let reste = o + "/neu_reste.sqlite"
            if bericht.contains("gesondert erhalten in /") {
                var n: Int64 = 0
                if let d = try? Datenbank(pfad: reste, nurLesen: true) { _ = try? d.abfrage("SELECT count(*) FROM sqlite_master WHERE name LIKE 'lost_and_found%'") { st in n = sqlite3_column_int64(st, 0) } }
                pruefe(n > 0, "R3 Reste ohne Zuordnung in eigener Datei erhalten: \(n) Tabelle(n)")
            } else { print("   keine Reste ohne Zuordnung") }
            let p1 = db.pruefen()
            pruefe(p1.ok, "R2 Nach Reparatur: \(p1.meldung)")
            var n: Int64 = 0; _ = try db.abfrage("SELECT count(*) FROM artikel") { st in n = sqlite3_column_int64(st, 0) }
            print("   Artikel nach Reparatur: \(n)")
        } catch { pruefe(false, "R2 Reparatur nicht möglich: \(error.localizedDescription)") }
        print(fehler == 0 ? "ERGEBNIS: alle Prüfungen OK" : "ERGEBNIS: \(fehler) Fehler")
        exit(fehler == 0 ? 0 : 1)
    }

    /// -gesamttest: Gesamtsicherung und Gesamtwiederherstellung auf Kopien. Start mit -datenbank <Kopie> -bilderNeu <Kopie>
    /// -bilder <kleiner Testordner> -test.einstellungsDomaene <eigene Domäne>, damit nichts des Nutzers berührt wird.
    static func gesamt(_ z: AppZustand, db: Datenbank) async {
        let fm = FileManager.default
        let dom = AppZustand.einstellungsDomaene
        guard dom != (Bundle.main.bundleIdentifier ?? "local.lotscout.app"), dom != "local.lotscout.app",
              Pfade.bilderNeu.hasPrefix("/tmp/"), Pfade.bilder.hasPrefix("/tmp/"), AppZustand.sicherungsOrdner.hasPrefix("/tmp/") else {
            print("FEHLER Abbruch: -gesamttest nur mit -test.einstellungsDomaene sowie Bilder- und Sicherungsordnern unter /tmp"); exit(1)
        }
        let ziel = "/tmp/lotscout_gesamttest_ziel_\(ProcessInfo.processInfo.processIdentifier)"
        defer { try? fm.removeItem(atPath: ziel) }
        // Speicherorte zum Zeitpunkt der Sicherung (G17): alte Orte; bilder.baywotchLesen an, damit pics wie bisher gesichert wird (Vorgabe seit 21.11. aus)
        UserDefaults.standard.setPersistentDomain(["start.modus": 2, "start.ordner": 6, "abgleich.taeglichLaufende": true,
            "bilderNeu": "/tmp/G17_ALT/Bilder", "sicherung.ordner": "/tmp/G17_ALT/Sicherungen", "bilder.baywotchLesen": true], forName: dom)
        func dateien(_ p: String) -> Set<String> { Set((fm.enumerator(atPath: p)?.allObjects as? [String] ?? []).filter { !$0.hasSuffix(".DS_Store") }) }
        do {
            let summe0 = try db.inhaltsSumme(), neu0 = dateien(Pfade.bilderNeu), pics0 = dateien(Pfade.bilder)
            let e = try await z.gesamtSichern(ziel: ziel, mitPics: true)
            let o = e.ordner
            pruefe(fm.fileExists(atPath: o + "/Datenbank.sqlite") && fm.fileExists(atPath: o + "/Einstellungen.plist") && fm.fileExists(atPath: o + "/Inhalt.txt"),
                   "G1 Gesamtsicherung angelegt: Datenbank, Einstellungen, Inhalt.txt")
            pruefe(dateien(o + "/pics_neu") == neu0 && dateien(o + "/pics") == pics0, "G2 Bilder vollständig gesichert: pics_neu \(neu0.count), pics \(pics0.count) Dateien")
            print("   Inhalt.txt:\n" + e.bericht.split(separator: "\n").map { "     " + $0 }.joined(separator: "\n"))
            // Änderungen nach der Sicherung
            try db.ausfuehren("DELETE FROM artikel WHERE article_no IN (SELECT article_no FROM artikel ORDER BY article_no LIMIT 10)")
            let einNeu = neu0.sorted().first { !$0.contains("/") && $0.contains(".") } ?? ""
            try? fm.removeItem(atPath: Pfade.bilderNeu + "/" + einNeu)
            try "zusätzlich".write(toFile: Pfade.bilderNeu + "/zusaetzlich_nach_sicherung.txt", atomically: true, encoding: .utf8)
            let einPic = pics0.sorted().first ?? ""
            try? fm.removeItem(atPath: Pfade.bilder + "/" + einPic)
            try "geändert".write(toFile: Pfade.bilder + "/" + (pics0.sorted().last ?? "x"), atomically: true, encoding: .utf8)
            // Ortswechsel nach der Sicherung (G17): neue Orte
            UserDefaults.standard.setPersistentDomain(["start.modus": 0, "abgleich.taeglichLaufende": false, "test.nachSicherungNeu": true,
                "bilderNeu": "/tmp/G17_NEU/Bilder", "sicherung.ordner": "/tmp/G17_NEU/Sicherungen", "bilder.baywotchLesen": true], forName: dom)
            pruefe(try db.inhaltsSumme() != summe0, "G3 Änderungen nach der Sicherung wirken (10 Artikel gelöscht, Bilder und Einstellungen geändert)")
            // Fehlversuche (17.11.2026, Prüfbericht Codex): unvollständige Sicherungen ändern nichts
            do { _ = try await z.gesamtWiederherstellen(aus: ziel); pruefe(false, "G4 Ordner ohne Inhalt.txt: Soll abgelehnt") } catch { pruefe(true, "G4 Ordner ohne Inhalt.txt abgelehnt") }
            let vorFehl = (try db.inhaltsSumme(), dateien(Pfade.bilderNeu), UserDefaults.standard.persistentDomain(forName: dom)?.count ?? -1)
            for (fall, entfernen) in [("G10 ohne pics_neu", "pics_neu"), ("G10b ohne Einstellungen.plist", "Einstellungen.plist")] {
                let kopie = ziel + "/unvollstaendig_" + entfernen.replacingOccurrences(of: ".", with: "_")
                try fm.copyItem(atPath: o, toPath: kopie); try fm.removeItem(atPath: kopie + "/" + entfernen)
                var meldung = ""
                do { _ = try await z.gesamtWiederherstellen(aus: kopie) } catch { meldung = error.localizedDescription }
                let unveraendert = try db.inhaltsSumme() == vorFehl.0 && dateien(Pfade.bilderNeu) == vorFehl.1 && (UserDefaults.standard.persistentDomain(forName: dom)?.count ?? -1) == vorFehl.2
                pruefe(!meldung.isEmpty && unveraendert, "\(fall): abgelehnt (\(meldung.prefix(90))), Datenbank, pics_neu und Einstellungen unverändert")
            }
            do {   // pics_neu mit einer Datei weniger als in Inhalt.txt
                let kopie = ziel + "/unvollstaendig_eine_datei"
                try fm.copyItem(atPath: o, toPath: kopie)
                if let eine = dateien(kopie + "/pics_neu").sorted().first(where: { !$0.contains("/") }) { try fm.removeItem(atPath: kopie + "/pics_neu/" + eine) }
                var meldung = ""
                do { _ = try await z.gesamtWiederherstellen(aus: kopie) } catch { meldung = error.localizedDescription }
                let gleich = try db.inhaltsSumme() == vorFehl.0
                pruefe(meldung.contains("statt") && gleich, "G10c pics_neu mit einer Datei zu wenig: abgelehnt (\(meldung.prefix(90)))")
            }
            // Prüfbericht Codex 19.11.2026: Manifest und durchgehende Rücksetzung
            pruefe(fm.fileExists(atPath: o + "/" + Gesamtsicherung.manifestDatei), "G12 Manifest.tsv angelegt")
            func zustand() throws -> ([String: String], Set<String>, Set<String>, [String: Any]) {
                (try db.inhaltsSumme(), dateien(Pfade.bilderNeu), dateien(Pfade.bilder), UserDefaults.standard.persistentDomain(forName: dom) ?? [:])
            }
            func gleich(_ a: ([String: String], Set<String>, Set<String>, [String: Any]), _ b: ([String: String], Set<String>, Set<String>, [String: Any])) -> Bool {
                // ereignisprotokoll ausgenommen: ein Abbruch wird dort bewusst eingetragen
                a.0.filter { $0.key != "ereignisprotokoll" } == b.0.filter { $0.key != "ereignisprotokoll" } && a.1 == b.1 && a.2 == b.2 && NSDictionary(dictionary: a.3).isEqual(to: b.3)
            }
            do {   // auf 0 Bytes verkürzte Datei bei gleicher Dateizahl
                let kopie = ziel + "/verkuerzt"
                try fm.copyItem(atPath: o, toPath: kopie)
                if let eine = dateien(kopie + "/pics_neu").sorted().first(where: { !$0.contains("/") && $0.contains(".") }) { try Data().write(to: URL(fileURLWithPath: kopie + "/pics_neu/" + eine)) }
                let z0 = try zustand(); var meldung = ""
                do { _ = try await z.gesamtWiederherstellen(aus: kopie) } catch { meldung = error.localizedDescription }
                let zNach = try zustand()
                pruefe(meldung.contains("Manifest") && gleich(z0, zNach), "G13 Datei in pics_neu auf 0 Bytes verkürzt: abgelehnt (\(meldung.prefix(110))), nichts geändert")
                try? fm.removeItem(atPath: kopie)
            }
            do {   // Gesamtsicherung aus einer neueren Fassung (Prüfbericht Codex 22.11.2026 Abend): abgelehnt, nichts geändert
                let kopie = ziel + "/neuere_fassung"
                try fm.copyItem(atPath: o, toPath: kopie)
                var nq: OpaquePointer?; sqlite3_open(kopie + "/Datenbank.sqlite", &nq)
                sqlite3_exec(nq, "PRAGMA user_version = \(Datenbank.schemaVersion + 1)", nil, nil, nil); sqlite3_close(nq)
                try Gesamtsicherung.schreibeManifest(kopie)
                let z0 = try zustand(); var meldung = ""
                do { _ = try await z.gesamtWiederherstellen(aus: kopie) } catch { meldung = error.localizedDescription }
                let zNach = try zustand()
                pruefe(meldung.contains("neueren LotScout-Fassung") && gleich(z0, zNach), "G18 Gesamtsicherung mit Schemastand \(Datenbank.schemaVersion + 1): abgelehnt (\(meldung.prefix(110))), nichts geändert")
                try? fm.removeItem(atPath: kopie)
            }
            do {   // ältere Sicherung ohne Manifest: wird angenommen, Hinweis nennt die schwächere Prüfung
                let kopie = ziel + "/ohne_manifest"
                try fm.copyItem(atPath: o, toPath: kopie); try fm.removeItem(atPath: kopie + "/" + Gesamtsicherung.manifestDatei)
                let h = try AppZustand.pruefeGesamtsicherung(kopie).hinweis
                pruefe(h.contains("ohne Manifest"), "G14 Sicherung ohne Manifest: angenommen mit Hinweis \"\(h)\"")
                try? fm.removeItem(atPath: kopie)
            }
            do {   // Schreibfehler beim Ergänzen von pics: nichts geändert, ergänzte Dateien entfernt
                let gesperrt = Pfade.bilder + "/zz_gesperrt"
                try fm.createDirectory(atPath: gesperrt, withIntermediateDirectories: true)
                let kopie = ziel + "/pics_fehler"
                try fm.copyItem(atPath: o, toPath: kopie)
                try fm.createDirectory(atPath: kopie + "/pics/zz_gesperrt", withIntermediateDirectories: true)
                try "neu".write(toFile: kopie + "/pics/zz_gesperrt/neu.jpg", atomically: true, encoding: .utf8)
                try "neu".write(toFile: kopie + "/pics/aa_neu_ergaenzt.jpg", atomically: true, encoding: .utf8)
                try Gesamtsicherung.schreibeManifest(kopie)
                try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: gesperrt)
                // Inhalt.txt an die zwei zusätzlichen Dateien anpassen, sonst lehnt schon die Dateizahl ab
                let inh = try String(contentsOfFile: kopie + "/Inhalt.txt", encoding: .utf8)
                let neuInh = inh.split(separator: "\n", omittingEmptySubsequences: false).map { z -> String in
                    guard z.hasPrefix("pics: "), let n = Int(z.dropFirst(6).prefix { $0.isNumber }) else { return String(z) }
                    return "pics: \(n + 2) Dateien"
                }.joined(separator: "\n")
                try neuInh.write(toFile: kopie + "/Inhalt.txt", atomically: true, encoding: .utf8)
                let z0 = try zustand(); var meldung = ""
                do { _ = try await z.gesamtWiederherstellen(aus: kopie) } catch { meldung = error.localizedDescription }
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gesperrt)
                let zNach = try zustand()
                pruefe(meldung.contains("pics") && meldung.contains("unverändert") && gleich(z0, zNach),
                       "G15 Schreibfehler beim Ergänzen von pics: abgebrochen (\(meldung.prefix(120))), Datenbank, pics_neu, pics und Einstellungen unverändert")
                try? fm.removeItem(atPath: gesperrt); try? fm.removeItem(atPath: kopie)
            }
            for stelle in ["nachDatenbank", "nachBildern", "nachEinstellungen"] {   // Fehler mitten im Ersetzen: alles zurück
                let z0 = try zustand(); var meldung = ""
                Gesamtsicherung.testFehlerBei = stelle
                do { _ = try await z.gesamtWiederherstellen(aus: o) } catch { meldung = error.localizedDescription }
                Gesamtsicherung.testFehlerBei = nil
                let zNach = try zustand()
                pruefe(meldung.contains("vollständig zurückgeschrieben") && gleich(z0, zNach),
                       "G16 Fehler \(stelle): \(meldung.prefix(100)); Datenbank, pics_neu, pics und Einstellungen wie vorher")
            }
            // Wiederherstellen
            let text = try await z.gesamtWiederherstellen(aus: o)
            print("   " + text)
            let summe1 = try db.inhaltsSumme()
            let abw = summe0.keys.filter { summe0[$0] != summe1[$0] }.sorted()
            // Erwartet: nur das Ereignisprotokoll, denn die Wiederherstellung trägt sich nach dem Zurückschreiben dort ein
            pruefe(abw.allSatisfy { $0 == "ereignisprotokoll" } && summe0.count == summe1.count, "G5 Datenbank gleich dem Stand der Sicherung, abweichend nur \(abw) (erwartet: ereignisprotokoll)")
            pruefe(dateien(Pfade.bilderNeu) == neu0, "G6 pics_neu gleich dem Stand der Sicherung (gelöschte Datei zurück, zusätzliche Datei entfernt)")
            let geaendertBleibt = (try? String(contentsOfFile: Pfade.bilder + "/" + (pics0.sorted().last ?? "x"), encoding: .utf8)) == "geändert"
            pruefe(fm.fileExists(atPath: Pfade.bilder + "/" + einPic) && geaendertBleibt, "G7 pics: fehlende Datei ergänzt, vorhandene nicht überschrieben")
            let d = UserDefaults.standard.persistentDomain(forName: dom) ?? [:]
            pruefe((d["start.modus"] as? Int) == 2 && (d["start.ordner"] as? Int) == 6 && (d["abgleich.taeglichLaufende"] as? Bool) == true, "G8 Einstellungen zurück: \(d.filter { $0.key.hasPrefix("start") || $0.key.hasPrefix("abgleich") })")
            pruefe((d["bilderNeu"] as? String) == "/tmp/G17_NEU/Bilder" && (d["sicherung.ordner"] as? String) == "/tmp/G17_NEU/Sicherungen" && (d["bilder.baywotchLesen"] as? Bool) == true,
                   "G17 Ortswechsel nach der Sicherung: Speicherorte bleiben beim jetzigen Stand (bilderNeu \(d["bilderNeu"] ?? "-"), sicherung.ordner \(d["sicherung.ordner"] ?? "-"))")
            pruefe(d["test.nachSicherungNeu"] == nil, "G11 Erst nach der Sicherung hinzugekommene Einstellung entfernt: \(d["test.nachSicherungNeu"].map { "\($0)" } ?? "nicht mehr vorhanden")")
            let vor = (try? fm.contentsOfDirectory(atPath: AppZustand.sicherungsOrdner).filter { $0.hasPrefix("vor_Gesamtwiederherstellung_") }) ?? []
            pruefe(!vor.isEmpty, "G9 Stand vor der Wiederherstellung gesichert: \(vor.last ?? "-")")
            for v in vor { try? fm.removeItem(atPath: AppZustand.sicherungsOrdner + "/" + v) }
        } catch { pruefe(false, "Abbruch: \(error.localizedDescription)") }
        UserDefaults.standard.removePersistentDomain(forName: dom)
        print(fehler == 0 ? "ERGEBNIS: alle Prüfungen OK" : "ERGEBNIS: \(fehler) Fehler")
        exit(fehler == 0 ? 0 : 1)
    }

    static func lauf(_ z: AppZustand, db: Datenbank) {
        let ordner = NSTemporaryDirectory() + "lotscout_sicherungstest_\(ProcessInfo.processInfo.processIdentifier)"
        try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: ordner) }
        do {
            var t = Date()
            let p0 = db.pruefen()
            pruefe(p0.ok, "S1 Prüfung der Kopie: \(p0.meldung) (\(sek(t)))")
            t = Date()
            let original = try db.inhaltsSumme()
            print("   Tabellen: \(original.count), Artikel: \(original["artikel"] ?? "-") (\(sek(t)))")

            // Sichern
            let ziel = ordner + "/sicherung.sqlite"
            t = Date(); try db.sichern(nach: ziel)
            let mb = ((try? FileManager.default.attributesOfItem(atPath: ziel)[.size] as? Int64) ?? 0) / 1_000_000
            pruefe(FileManager.default.fileExists(atPath: ziel), "S2 Sicherung angelegt: \(mb) MB (\(sek(t)))")
            let kopie = try Datenbank(pfad: ziel, nurLesen: true).inhaltsSumme()
            let abw = original.keys.filter { original[$0] != kopie[$0] }
            pruefe(abw.isEmpty && original.count == kopie.count, "S3 Inhalt der Sicherung gleich dem Original: \(original.count) Tabellen, abweichend \(abw)")
            do { try db.sichern(nach: ziel); pruefe(false, "S4 Sichern auf vorhandene Datei: Soll Fehler") } catch { pruefe(true, "S4 Sichern auf vorhandene Datei abgelehnt: \(error.localizedDescription)") }

            // Daten ändern (nur Kopie)
            var nr = ""; _ = try db.abfrage("SELECT article_no FROM artikel ORDER BY article_no LIMIT 1") { st in nr = Datenbank.text(st, 0) ?? "" }
            try db.ausfuehren("DELETE FROM artikel WHERE article_no IN (SELECT article_no FROM artikel ORDER BY article_no LIMIT 25)")
            try db.ausfuehren("UPDATE ordner SET name = name || ' geändert' WHERE id = 6")
            db.ereignis("Info", "Sicherungstest: Teständerung")
            let geaendert = try db.inhaltsSumme()
            pruefe(geaendert["artikel"] != original["artikel"] && geaendert["ordner"] != original["ordner"], "S5 Teständerung wirkt: 25 Artikel gelöscht (erster \(nr)), Ordner 6 umbenannt")

            // Ungültige Dateien werden abgelehnt, der Stand bleibt
            let text = ordner + "/kein_sqlite.sqlite"; try "kein SQLite".write(toFile: text, atomically: true, encoding: .utf8)
            do { try db.wiederherstellen(aus: text); pruefe(false, "S6 Textdatei: Soll abgelehnt") } catch { pruefe(true, "S6 Textdatei abgelehnt: \(error.localizedDescription)") }
            let fremd = ordner + "/fremd.sqlite"; var f: OpaquePointer?
            sqlite3_open(fremd, &f); sqlite3_exec(f, "CREATE TABLE x(a); INSERT INTO x VALUES (1)", nil, nil, nil); sqlite3_close(f)
            do { try db.wiederherstellen(aus: fremd); pruefe(false, "S7 fremde SQLite-Datei: Soll abgelehnt") } catch { pruefe(true, "S7 fremde SQLite-Datei abgelehnt: \(error.localizedDescription)") }
            let leer = ordner + "/drei_leere_tabellen.sqlite"; var lt: OpaquePointer?
            sqlite3_open(leer, &lt); sqlite3_exec(lt, "CREATE TABLE artikel(x); CREATE TABLE ordner(x); CREATE TABLE suchmaske(x)", nil, nil, nil); sqlite3_close(lt)
            do { try db.wiederherstellen(aus: leer); pruefe(false, "S7b Datei mit drei leeren Tabellen artikel, ordner, suchmaske: Soll abgelehnt") } catch { pruefe(true, "S7b Datei mit drei leeren Tabellen abgelehnt: \(error.localizedDescription.prefix(160))") }
            // Sicherung aus einer neueren Fassung (Prüfbericht Codex 22.11.2026 Abend): gültige Datenbank mit höherem Schemastand
            let neuer = ordner + "/neuere_fassung.sqlite"
            var nq: OpaquePointer?; sqlite3_open(neuer, &nq)
            if let b = sqlite3_backup_init(nq, "main", db.verbindung, "main") { sqlite3_backup_step(b, -1); sqlite3_backup_finish(b) }
            sqlite3_exec(nq, "PRAGMA user_version = \(Datenbank.schemaVersion + 1)", nil, nil, nil); sqlite3_close(nq)
            do { try db.wiederherstellen(aus: neuer); pruefe(false, "S7c Sicherung mit Schemastand \(Datenbank.schemaVersion + 1): Soll abgelehnt") }
            catch { pruefe(error.localizedDescription.contains("neueren LotScout-Fassung"), "S7c Sicherung aus neuerer Fassung abgelehnt: \(error.localizedDescription.prefix(120))") }
            pruefe(db.schemaStand() == Datenbank.schemaVersion, "S7d Schemastand des Ziels unverändert \(db.schemaStand())")
            pruefe(try db.inhaltsSumme() == geaendert, "S8 Nach abgelehnten Versuchen unverändert")

            // Wiederherstellen
            t = Date(); try db.wiederherstellen(aus: ziel)
            let zurueck = try db.inhaltsSumme()
            let abw2 = original.keys.filter { original[$0] != zurueck[$0] }
            pruefe(abw2.isEmpty && zurueck.count == original.count, "S9 Wiederhergestellt: Inhalt gleich dem Stand vor der Änderung, abweichend \(abw2) (\(sek(t)))")
            var da = 0; _ = try db.abfrage("SELECT count(*) FROM artikel WHERE article_no=?", [.text(nr)]) { st in da = Int(sqlite3_column_int(st, 0)) }
            pruefe(da == 1, "S10 Gelöschter Artikel \(nr) wieder da")
            let p1 = db.pruefen()
            pruefe(p1.ok, "S11 Prüfung nach dem Wiederherstellen: \(p1.meldung)")

            // Komprimieren
            t = Date(); try db.komprimieren()
            pruefe(try db.inhaltsSumme() == original && db.pruefen().ok, "S12 Komprimieren: Inhalt unverändert, Prüfung ok (\(sek(t)))")

            // Weiterarbeiten auf derselben Verbindung nach dem Wiederherstellen
            try db.ausfuehren("UPDATE ordner SET name = name WHERE id = 6")
            z.neuLaden()
            pruefe(z.fehler == nil && !z.ordner.isEmpty, "S13 Neu laden nach dem Wiederherstellen: \(z.ordner.count) Ordner, Fehler \(z.fehler ?? "keiner")")
        } catch { pruefe(false, "Abbruch: \(error.localizedDescription)") }
        print(fehler == 0 ? "ERGEBNIS: alle Prüfungen OK" : "ERGEBNIS: \(fehler) Fehler")
        exit(fehler == 0 ? 0 : 1)
    }
}
