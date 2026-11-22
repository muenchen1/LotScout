import Foundation
import AppKit
import CryptoKit

/// Gesamtsicherung und Gesamtwiederherstellung (15.11.2026, Prüfbericht Codex Abend, Punkt C):
/// ein Ordner mit Datenbank (geprüft), eigenen Bildern (pics_neu), Einstellungen, dem laufenden Programm (LotScout.app) und Inhalt.txt;
/// auf Wunsch zusätzlich die BayWotch-Bilder (pics, rund 3,3 GB). Wiederherstellen ersetzt Datenbank, pics_neu und Einstellungen;
/// pics wird nur ergänzt (fehlende Dateien), nie überschrieben, weil der Ordner BayWotch gehört. Das Programm wird nicht ersetzt;
/// die gesicherte Fassung liegt im Sicherungsordner und kann von dort gestartet werden.
struct Gesamtsicherung {
    static let inhaltDatei = "Inhalt.txt"
    /// Manifest (Prüfbericht Codex 19.11.2026): jede gesicherte Datei mit Größe, Datenbank und Einstellungen zusätzlich mit SHA-256.
    /// Zeilen: Bereich <TAB> relativer Pfad <TAB> Bytes <TAB> SHA-256 oder "-". Bereiche: datei, pics_neu, pics.
    static let manifestDatei = "Manifest.tsv"
    /// Nur für den Prüflauf -gesamttest: an dieser Stelle der Wiederherstellung einen Fehler erzwingen
    static var testFehlerBei: String?
    static func testFehler(_ stelle: String) throws {
        if testFehlerBei == stelle { throw Datenbank.Fehler("Testfehler bei \(stelle)") }
    }

    static func sha256(_ pfad: String) throws -> String {
        guard let h = FileHandle(forReadingAtPath: pfad) else { throw Datenbank.Fehler("Datei nicht lesbar: \(pfad)") }
        defer { try? h.close() }
        var sha = SHA256()
        while true {
            let d = h.readData(ofLength: 4 << 20)
            if d.isEmpty { break }
            sha.update(data: d)
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Alle regulären Dateien unter pfad mit Größe (relative Pfade, ohne .DS_Store)
    static func dateiListe(_ pfad: String) -> [String: Int64] {
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: pfad) else { return [:] }
        var l: [String: Int64] = [:]
        for case let p as String in e where !p.hasSuffix(".DS_Store") {
            let a = (try? fm.attributesOfItem(atPath: pfad + "/" + p)) ?? [:]
            if (a[.type] as? FileAttributeType) == .typeRegular { l[p] = (a[.size] as? Int64) ?? 0 }
        }
        return l
    }

    static func schreibeManifest(_ ordner: String) throws {
        var zeilen: [String] = []
        for d in ["Datenbank.sqlite", "Einstellungen.plist"] {
            let g = (try? FileManager.default.attributesOfItem(atPath: ordner + "/" + d)[.size] as? Int64) ?? 0
            zeilen.append("datei\t\(d)\t\(g)\t\(try sha256(ordner + "/" + d))")
        }
        for bereich in ["pics_neu", "pics"] where FileManager.default.fileExists(atPath: ordner + "/" + bereich) {
            for (p, g) in dateiListe(ordner + "/" + bereich).sorted(by: { $0.key < $1.key }) { zeilen.append("\(bereich)\t\(p)\t\(g)\t-") }
        }
        try (zeilen.joined(separator: "\n") + "\n").write(toFile: ordner + "/" + manifestDatei, atomically: true, encoding: .utf8)
    }

    /// Prüft den Ordner gegen Manifest.tsv: jede Datei vorhanden, gleiche Größe, Prüfsummen gleich, keine zusätzlichen Dateien.
    static func pruefeManifest(_ ordner: String) throws {
        let text = try String(contentsOfFile: ordner + "/" + manifestDatei, encoding: .utf8)
        var soll: [String: [String: Int64]] = [:]
        for z in text.split(separator: "\n") {
            let t = z.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard t.count == 4, let g = Int64(t[2]) else { throw Datenbank.Fehler("Manifest.tsv beschädigt: \(z.prefix(80))") }
            if t[0] == "datei" {
                let pfad = ordner + "/" + t[1]
                let ist = (try? FileManager.default.attributesOfItem(atPath: pfad)[.size] as? Int64) ?? -1
                guard ist == g else { throw Datenbank.Fehler("Unvollständige Gesamtsicherung: \(t[1]) hat \(ist) statt \(g) Bytes") }
                guard try sha256(pfad) == t[3] else { throw Datenbank.Fehler("Unvollständige Gesamtsicherung: Prüfsumme von \(t[1]) stimmt nicht") }
            } else { soll[t[0], default: [:]][t[1]] = g }
        }
        for (bereich, dateien) in soll {
            let ist = dateiListe(ordner + "/" + bereich)
            let fehlt = dateien.keys.filter { ist[$0] == nil }, zuviel = ist.keys.filter { dateien[$0] == nil }
            let falsch = dateien.filter { ist[$0.key] != nil && ist[$0.key] != $0.value }.map(\.key)
            guard fehlt.isEmpty, zuviel.isEmpty, falsch.isEmpty else {
                throw Datenbank.Fehler("Unvollständige Gesamtsicherung: \(bereich) weicht vom Manifest ab, fehlend \(fehlt.count), zusätzlich \(zuviel.count), falsche Größe \(falsch.count)" + (falsch.first.map { " (z. B. \($0))" } ?? fehlt.first.map { " (z. B. \($0))" } ?? ""))
            }
        }
    }

    struct Ergebnis { let ordner: String; let bericht: String }

    static func zaehleDateien(_ pfad: String) -> (anzahl: Int, bytes: Int64) {
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: pfad) else { return (0, 0) }
        var n = 0, b: Int64 = 0
        for case let p as String in e {
            let a = (try? fm.attributesOfItem(atPath: pfad + "/" + p)) ?? [:]
            if (a[.type] as? FileAttributeType) == .typeRegular { n += 1; b += (a[.size] as? Int64) ?? 0 }
        }
        return (n, b)
    }

    static func shasum(_ pfad: String) -> String {
        let p = Process(); p.launchPath = "/usr/bin/shasum"; p.arguments = [pfad]
        let pipe = Pipe(); p.standardOutput = pipe
        guard (try? p.run()) != nil else { return "-" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: " ").first.map(String.init) ?? "-"
    }

    /// Kopiert einen Ordner vollständig und prüft danach Anzahl und Größe der Dateien.
    static func kopiereGeprueft(_ von: String, _ nach: String) throws -> (anzahl: Int, bytes: Int64) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: von) else { return (0, 0) }
        try fm.copyItem(atPath: von, toPath: nach)
        let q = zaehleDateien(von), z = zaehleDateien(nach)
        guard q == z else { throw Datenbank.Fehler("Kopie unvollständig: \(von) hat \(q.anzahl) Dateien, Kopie \(z.anzahl)") }
        return z
    }

    struct ErgaenzFehler: Error { let angelegt: [String]; let ursache: String }

    /// Ergänzt fehlende Dateien, überschreibt nichts. Liefert alles, was neu angelegt wurde (Dateien und Ordner, absolute Pfade,
    /// in Anlegereihenfolge), damit es bei einem Abbruch wieder entfernt werden kann. Bei Fehler: ErgaenzFehler mit dem bisher Angelegten.
    static func ergaenzeMitListe(_ von: String, _ nach: String) throws -> [String] {
        let fm = FileManager.default
        var angelegt: [String] = []
        do {
            if !fm.fileExists(atPath: nach) { try fm.createDirectory(atPath: nach, withIntermediateDirectories: true); angelegt.append(nach) }
            guard let e = fm.enumerator(atPath: von) else { return angelegt }
            for case let p as String in e {
                let q = von + "/" + p, z = nach + "/" + p
                var istOrdner: ObjCBool = false
                fm.fileExists(atPath: q, isDirectory: &istOrdner)
                if istOrdner.boolValue { if !fm.fileExists(atPath: z) { try fm.createDirectory(atPath: z, withIntermediateDirectories: false); angelegt.append(z) } }
                else if !fm.fileExists(atPath: z) { try fm.copyItem(atPath: q, toPath: z); angelegt.append(z) }
            }
        } catch { throw ErgaenzFehler(angelegt: angelegt, ursache: error.localizedDescription) }
        return angelegt
    }

    /// Entfernt angelegte Dateien und Ordner in umgekehrter Reihenfolge; liefert, was nicht entfernt werden konnte.
    static func entferne(_ angelegt: [String]) -> [String] {
        var rest: [String] = []
        for p in angelegt.reversed() { do { try FileManager.default.removeItem(atPath: p) } catch { if FileManager.default.fileExists(atPath: p) { rest.append(p) } } }
        return rest
    }
}

extension AppZustand {
    static var einstellungsDomaene: String {
        UserDefaults.standard.string(forKey: "test.einstellungsDomaene") ?? (Bundle.main.bundleIdentifier ?? "local.lotscout.app")
    }

    /// Legt die Gesamtsicherung in <ziel>/LotScout_Gesamtsicherung_<Datum> an. Dateikopien laufen im Hintergrund.
    func gesamtSichern(ziel: String, mitPics: Bool) async throws -> Gesamtsicherung.Ergebnis {
        guard let db else { throw Datenbank.Fehler("Keine Datenbank geöffnet") }
        let ordner = ziel + "/" + (sicherungsName() as NSString).deletingPathExtension.replacingOccurrences(of: "LotScout_Sicherung", with: "LotScout_Gesamtsicherung")
        let fm = FileManager.default
        guard !fm.fileExists(atPath: ordner) else { throw Datenbank.Fehler("Den Ordner gibt es schon: \(ordner)") }
        try fm.createDirectory(atPath: ordner, withIntermediateDirectories: true)
        status = "Gesamtsicherung: Datenbank …"
        try db.sichern(nach: ordner + "/Datenbank.sqlite")
        let zahlen = try db.zeilenJeTabelle()
        // Einstellungen (ohne Fenster- und Systemschlüssel von AppKit)
        let domaene = AppZustand.einstellungsDomaene
        let einst = (UserDefaults.standard.persistentDomain(forName: domaene) ?? [:]).filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") }
        let plist = try PropertyListSerialization.data(fromPropertyList: einst, format: .xml, options: 0)
        try plist.write(to: URL(fileURLWithPath: ordner + "/Einstellungen.plist"))
        status = "Gesamtsicherung: Bilder und Programm …"
        let bilderNeu = Pfade.bilderNeu, bilder = Pfade.bilder, app = Bundle.main.bundlePath, liestPics = Pfade.baywotchBilderLesen
        let (neuZ, picsZ, appZ, sha) = try await Task.detached { () throws -> ((Int, Int64), (Int, Int64)?, (Int, Int64)?, String) in
            let n = try Gesamtsicherung.kopiereGeprueft(bilderNeu, ordner + "/pics_neu")
            let p = mitPics && liestPics ? try Gesamtsicherung.kopiereGeprueft(bilder, ordner + "/pics") : nil
            let a = app.hasSuffix(".app") ? try Gesamtsicherung.kopiereGeprueft(app, ordner + "/LotScout.app") : nil
            let sha = Gesamtsicherung.shasum(app.hasSuffix(".app") ? app + "/Contents/MacOS/Auktionsarchiv" : (Bundle.main.executablePath ?? ""))
            return (n, p, a, sha)
        }.value
        let mb = { (b: Int64) in String(format: "%.1f MB", Double(b) / 1_000_000) }
        var t = "LotScout Gesamtsicherung\nErstellt: \(Datenbank.jetzt)\nDatenbank: \(db.pfad)\n"
        t += "Artikel: \(zahlen["artikel"] ?? 0), Ordner: \(zahlen["ordner"] ?? 0), Preisgruppen: \(zahlen["artikelgruppe"] ?? 0), Historie: \(zahlen["preis_menge_historie"] ?? 0)\n"
        t += "pics_neu: \(neuZ.0) Dateien, \(mb(neuZ.1)) (Quelle \(bilderNeu))\n"
        t += "pics: " + (picsZ.map { "\($0.0) Dateien, \(mb($0.1)) (Quelle \(bilder))" } ?? "nicht gesichert (BayWotch-Ordner \(bilder), liegt außerhalb von LotScout)") + "\n"
        t += "Programm: " + (appZ.map { "LotScout.app, \($0.0) Dateien" } ?? "nicht gesichert (kein App-Paket)") + ", Programmdatei SHA-1 \(sha)\n"
        t += "Einstellungen: \(einst.count) Schlüssel (\(domaene))\n"
        status = "Gesamtsicherung: Manifest …"
        try await Task.detached { try Gesamtsicherung.schreibeManifest(ordner) }.value
        t += "Manifest: \(Gesamtsicherung.manifestDatei) (jede Datei mit Größe, Datenbank und Einstellungen mit SHA-256)\n"
        try t.write(toFile: ordner + "/" + Gesamtsicherung.inhaltDatei, atomically: true, encoding: .utf8)
        db.ereignis("Info", "Gesamtsicherung angelegt: \(ordner)")
        UserDefaults.standard.set(Datenbank.jetzt, forKey: "sicherung.zuletzt")
        return .init(ordner: ordner, bericht: t)
    }

    /// Prüft eine Gesamtsicherung vollständig, bevor irgendetwas geändert wird (17.11.2026, Prüfbericht Codex):
    /// Inhalt.txt, Datenbank (Prüfung und Pflichtschema), Einstellungen.plist lesbar, pics_neu vorhanden mit der in Inhalt.txt
    /// genannten Dateizahl, pics (falls laut Inhalt.txt gesichert) mit der genannten Zahl. Liefert die Einstellungen.
    static func pruefeGesamtsicherung(_ ordner: String) throws -> (einstellungen: [String: Any], hinweis: String) {
        let fm = FileManager.default
        guard let inhalt = try? String(contentsOfFile: ordner + "/" + Gesamtsicherung.inhaltDatei, encoding: .utf8) else {
            throw Datenbank.Fehler("Das ist kein Gesamtsicherungs-Ordner (Inhalt.txt fehlt)")
        }
        guard fm.fileExists(atPath: ordner + "/Datenbank.sqlite") else { throw Datenbank.Fehler("Unvollständige Gesamtsicherung: Datenbank.sqlite fehlt") }
        let p = try Datenbank.pruefeDatei(ordner + "/Datenbank.sqlite")
        guard p.ok else { throw Datenbank.Fehler("Die gesicherte Datenbank ist nicht in Ordnung: \(p.meldung)") }
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: ordner + "/Einstellungen.plist")),
              let einst = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else {
            throw Datenbank.Fehler("Unvollständige Gesamtsicherung: Einstellungen.plist fehlt oder ist nicht lesbar")
        }
        func soll(_ schluessel: String) -> Int? {
            guard let zeile = inhalt.split(separator: "\n").first(where: { $0.hasPrefix(schluessel + ": ") }) else { return nil }
            let rest = zeile.dropFirst(schluessel.count + 2)
            return Int(rest.prefix { $0.isNumber })
        }
        guard let sollNeu = soll("pics_neu") else { throw Datenbank.Fehler("Inhalt.txt nennt keine Zahl für pics_neu") }
        var istOrdner: ObjCBool = false
        guard fm.fileExists(atPath: ordner + "/pics_neu", isDirectory: &istOrdner), istOrdner.boolValue || sollNeu == 0 else {
            throw Datenbank.Fehler("Unvollständige Gesamtsicherung: Ordner pics_neu fehlt (laut Inhalt.txt \(sollNeu) Dateien)")
        }
        let istNeu = Gesamtsicherung.zaehleDateien(ordner + "/pics_neu").anzahl
        guard istNeu == sollNeu else { throw Datenbank.Fehler("Unvollständige Gesamtsicherung: pics_neu hat \(istNeu) statt \(sollNeu) Dateien") }
        if let sollPics = soll("pics") {
            let istPics = Gesamtsicherung.zaehleDateien(ordner + "/pics").anzahl
            guard istPics == sollPics else { throw Datenbank.Fehler("Unvollständige Gesamtsicherung: pics hat \(istPics) statt \(sollPics) Dateien") }
        }
        // Manifest (ab 19.11.2026): Größen aller Dateien, Prüfsummen von Datenbank und Einstellungen
        if fm.fileExists(atPath: ordner + "/" + Gesamtsicherung.manifestDatei) {
            try Gesamtsicherung.pruefeManifest(ordner)
            return (einst, "Manifest geprüft (alle Dateien mit Größe, Datenbank und Einstellungen mit Prüfsumme)")
        }
        return (einst, "ältere Sicherung ohne Manifest: nur Dateizahlen geprüft, keine Größen und Prüfsummen")
    }

    /// Stellt eine Gesamtsicherung wieder her (ohne Neustart; der Aufrufer startet neu). Überarbeitet 17.11. und 19.11.2026 (Prüfberichte Codex):
    /// 1. vollständige Prüfung (mit Manifest), 2. jetzigen Stand sichern, 3. pics_neu als geprüfte Kopie vorbereiten,
    /// 4. BayWotch-Bilder (pics) ergänzen, solange sonst nichts geändert ist; bei Fehler werden die ergänzten Dateien entfernt,
    /// 5. Datenbank, pics_neu und Einstellungen gemeinsam ersetzen; bei einem Fehler werden alle drei und die ergänzten pics
    /// zurückgenommen. Fehler beim Zurücknehmen werden einzeln gemeldet, nicht verschluckt.
    /// Einstellungen werden vollständig auf den Stand der Sicherung gesetzt (später hinzugekommene Schlüssel entfallen);
    /// erhalten bleiben die Speicherorte (Datenbank, Bilder, Sicherungen, BayWotch-Bilder und Mitlesen) und Fenster- und Systemschlüssel (NS…, Apple…).
    /// Korrektur 21.11.2026 (Prüfbericht Codex): vorher blieb nur der Datenbankpfad; eine Sicherung von vor einem Ortswechsel setzte
    /// bilderNeu, sicherung.ordner und bilder.baywotchLesen auf den alten Stand, obwohl die Bilder am jetzigen Ort zurückgeschrieben werden.
    /// Einstellungen, die den Ort der Daten bestimmen; bei der Gesamtwiederherstellung gilt immer der jetzige Wert
    static let speicherortSchluessel = ["datenbank", "bilderNeu", "bilder", "sicherung.ordner", Pfade.schluesselBaywotchLesen]
    func gesamtWiederherstellen(aus ordner: String) async throws -> String {
        guard let db else { throw Datenbank.Fehler("Keine Datenbank geöffnet") }
        let fm = FileManager.default
        let (einstSicherung, pruefHinweis) = try AppZustand.pruefeGesamtsicherung(ordner)
        let stempel = (sicherungsName() as NSString).deletingPathExtension.replacingOccurrences(of: "LotScout_Sicherung_", with: "")
        // 2. jetzigen Stand sichern
        let vorher = AppZustand.sicherungsOrdner + "/vor_Gesamtwiederherstellung_\(stempel)"
        try fm.createDirectory(atPath: vorher, withIntermediateDirectories: true)
        try db.sichern(nach: vorher + "/Datenbank.sqlite")
        let domaene = AppZustand.einstellungsDomaene
        let alt = UserDefaults.standard.persistentDomain(forName: domaene) ?? [:]
        try PropertyListSerialization.data(fromPropertyList: alt.filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") }, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: vorher + "/Einstellungen.plist"))
        // 3. pics_neu neben dem Ziel vorbereiten (geprüfte Kopie), noch nichts ersetzt
        let bilderNeu = Pfade.bilderNeu, bilder = Pfade.bilder
        let vorbereitet = bilderNeu + ".wiederherstellung_\(stempel)"
        _ = try await Task.detached { try Gesamtsicherung.kopiereGeprueft(ordner + "/pics_neu", vorbereitet) }.value
        // 4. pics ergänzen, bevor irgendetwas ersetzt wird
        var ergaenzt: [String] = []
        if fm.fileExists(atPath: ordner + "/pics") && Pfade.baywotchBilderLesen {
            do { ergaenzt = try await Task.detached { try Gesamtsicherung.ergaenzeMitListe(ordner + "/pics", bilder) }.value }
            catch {
                let f = error as? Gesamtsicherung.ErgaenzFehler
                let rest = Gesamtsicherung.entferne(f?.angelegt ?? [])
                try? fm.removeItem(atPath: vorbereitet)
                throw Datenbank.Fehler("Wiederherstellen abgebrochen beim Ergänzen der BayWotch-Bilder (pics): \(f?.ursache ?? error.localizedDescription). "
                    + "Datenbank, pics_neu und Einstellungen sind unverändert. "
                    + (rest.isEmpty ? "Schon ergänzte Bilder (\(f?.angelegt.count ?? 0)) wieder entfernt."
                                    : "ACHTUNG: \(rest.count) schon ergänzte Bilder ließen sich nicht entfernen, z. B. \(rest[0])."))
            }
        }
        // Einstellungen: genau der Stand der Sicherung, plus Datenbankpfad und Fenster-/Systemschlüssel von jetzt
        var gesamt = einstSicherung.filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") }
        for (k, v) in alt where k.hasPrefix("NS") || k.hasPrefix("Apple") { gesamt[k] = v }
        for k in AppZustand.speicherortSchluessel { if let v = alt[k] { gesamt[k] = v } else { gesamt.removeValue(forKey: k) } }
        let entfallen = alt.keys.filter { gesamt[$0] == nil }.sorted()
        // 5. Datenbank, pics_neu und Einstellungen gemeinsam; bei Fehler alles zurück
        var dbErsetzt = false, picsVerschoben = false, picsGetauscht = false, einstGesetzt = false
        do {
            try db.wiederherstellen(aus: ordner + "/Datenbank.sqlite"); dbErsetzt = true
            try Gesamtsicherung.testFehler("nachDatenbank")
            if fm.fileExists(atPath: bilderNeu) { try fm.moveItem(atPath: bilderNeu, toPath: vorher + "/pics_neu"); picsVerschoben = true }
            try fm.moveItem(atPath: vorbereitet, toPath: bilderNeu); picsGetauscht = true
            try Gesamtsicherung.testFehler("nachBildern")
            UserDefaults.standard.setPersistentDomain(gesamt, forName: domaene); einstGesetzt = true
            try Gesamtsicherung.testFehler("nachEinstellungen")
        } catch {
            var probleme: [String] = []
            if einstGesetzt { UserDefaults.standard.setPersistentDomain(alt, forName: domaene) }
            if picsGetauscht { do { try fm.moveItem(atPath: bilderNeu, toPath: vorbereitet) } catch { probleme.append("pics_neu aus der Sicherung nicht zurückgenommen (\(error.localizedDescription))") } }
            if picsVerschoben { do { try fm.moveItem(atPath: vorher + "/pics_neu", toPath: bilderNeu) } catch { probleme.append("bisheriges pics_neu nicht zurückgelegt, liegt in \(vorher)/pics_neu (\(error.localizedDescription))") } }
            if dbErsetzt { do { try db.wiederherstellen(aus: vorher + "/Datenbank.sqlite") } catch { probleme.append("Datenbank nicht zurückgeschrieben, Stand vorher in \(vorher)/Datenbank.sqlite (\(error.localizedDescription))") } }
            if fm.fileExists(atPath: vorbereitet) { try? fm.removeItem(atPath: vorbereitet) }
            let rest = Gesamtsicherung.entferne(ergaenzt)
            if !rest.isEmpty { probleme.append("\(rest.count) ergänzte BayWotch-Bilder nicht entfernt, z. B. \(rest[0])") }
            let ursache = error.localizedDescription
            db.ereignis("Fehler", "Gesamtwiederherstellung abgebrochen: \(ursache)" + (probleme.isEmpty ? ", vorheriger Stand vollständig zurückgeschrieben" : ", Zurückschreiben unvollständig: " + probleme.joined(separator: "; ")))
            if probleme.isEmpty {
                throw Datenbank.Fehler("Wiederherstellen abgebrochen (\(ursache)). Vorheriger Stand vollständig zurückgeschrieben: Datenbank, pics_neu, Einstellungen, ergänzte BayWotch-Bilder entfernt.")
            }
            throw Datenbank.Fehler("Wiederherstellen abgebrochen (\(ursache)). ACHTUNG, Zurückschreiben unvollständig: " + probleme.joined(separator: "; ") + ". Stand vorher liegt in \(vorher).")
        }
        let nNeu = Gesamtsicherung.zaehleDateien(bilderNeu).anzahl
        var bericht = "Prüfung: \(pruefHinweis). pics_neu: \(nNeu) Dateien zurückgeschrieben (bisheriger Ordner in \(vorher)/pics_neu). "
        if fm.fileExists(atPath: ordner + "/pics") {
            bericht += Pfade.baywotchBilderLesen ? "pics: \(ergaenzt.count) fehlende Dateien oder Ordner ergänzt, nichts überschrieben. "
                : "pics: nicht ergänzt, LotScout liest den BayWotch-Bilderordner nicht mehr (Einstellungen > Speicherorte). "
        }
        bericht += "Einstellungen auf den Stand der Sicherung gesetzt" + (entfallen.isEmpty ? ". " : " (entfallen: \(entfallen.joined(separator: ", "))). ")
        let text = "Gesamtsicherung wiederhergestellt aus \(ordner). \(bericht)Stand vorher: \(vorher)"
        db.ereignis("Info", text)
        return text
    }

    /// Menü Datenbank > Gesamtsicherung …
    func gesamtsicherungMenue() {
        guard db != nil else { return }
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist (oder Stop)"; return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        try? FileManager.default.createDirectory(atPath: AppZustand.sicherungsOrdner, withIntermediateDirectories: true)
        p.directoryURL = URL(fileURLWithPath: AppZustand.sicherungsOrdner)
        p.prompt = "Hier sichern"
        p.message = "Ordner für die Gesamtsicherung wählen. Für den Schutz vor einem Geräteausfall einen Ort außerhalb dieses Macs wählen (z. B. ein Netzlaufwerk, einen synchronisierten Ordner oder ein externes Laufwerk)."
        guard p.runModal() == .OK, let url = p.url else { return }
        var w = NSApplication.ModalResponse.alertFirstButtonReturn
        // Nur fragen, solange LotScout den BayWotch-Ordner noch mitliest (Einstellungen > Speicherorte, 20.11.2026)
        if Pfade.baywotchBilderLesen {
            let a = NSAlert(); a.messageText = "BayWotch-Bilder mitsichern?"
            a.informativeText = "Immer enthalten: Datenbank, eigene Bilder (pics_neu), Einstellungen, Programm.\n\nDie BayWotch-Bilder (Ordner pics) liegen außerhalb von LotScout. Mitsichern kann bei vielen Bildern einige Minuten dauern."
            a.addButton(withTitle: "Ohne pics"); a.addButton(withTitle: "Mit pics"); a.addButton(withTitle: "Abbrechen")
            w = a.runModal()
            guard w != .alertThirdButtonReturn else { return }
        }
        laeuft = true
        Task {
            defer { laeuft = false }
            do {
                let e = try await gesamtSichern(ziel: url.path, mitPics: w == .alertSecondButtonReturn)
                let weg = SicherungsAufbewahrung.aufraeumen(ordner: url.path, art: .gesamt)
                if !weg.isEmpty { db?.ereignis("Info", "Ältere Gesamtsicherungen in den Papierkorb: " + weg.joined(separator: ", ")) }
                status = "Gesamtsicherung fertig: \((e.ordner as NSString).lastPathComponent)" + (weg.isEmpty ? "" : ", \(weg.count) ältere in den Papierkorb")
                let b = NSAlert(); b.messageText = "Gesamtsicherung fertig"; b.informativeText = e.bericht + (weg.isEmpty ? "" : "\n\nÄltere Gesamtsicherungen in den Papierkorb gelegt: " + weg.joined(separator: ", ")); b.runModal()
            } catch { fehler = error.localizedDescription; status = "" }
        }
    }

    /// Menü Datenbank > Gesamtsicherung wiederherstellen …
    func gesamtWiederherstellenMenue() {
        guard db != nil else { return }
        guard !laeuft else { status = "Bitte warten, bis der laufende Vorgang fertig ist (oder Stop)"; return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true
        p.directoryURL = URL(fileURLWithPath: AppZustand.sicherungsOrdner)
        p.prompt = "Wiederherstellen"
        p.message = "Ordner einer Gesamtsicherung (LotScout_Gesamtsicherung_…) wählen. Der jetzige Stand wird vorher gesichert."
        guard p.runModal() == .OK, let url = p.url else { return }
        gesamtWiederherstellenAusfuehren(url)
    }
    /// Ablauf nach der Ordnerwahl: Rückfrage, Wiederherstellen, Neustart (22.11.2026 abgetrennt, damit eine Testkopie
    /// mit eigener Kennung den Ablauf ohne Dateidialog prüfen kann, Startargument -gesamtwiederherstellentest)
    func gesamtWiederherstellenAusfuehren(_ url: URL) {
        let inhalt = (try? String(contentsOfFile: url.path + "/" + Gesamtsicherung.inhaltDatei, encoding: .utf8)) ?? "Inhalt.txt fehlt"
        let a = NSAlert(); a.messageText = "Gesamtsicherung wiederherstellen?"
        a.informativeText = inhalt + "\nErsetzt werden Datenbank, eigene Bilder (pics_neu) und Einstellungen. BayWotch-Bilder werden nur ergänzt. Das Programm wird nicht ersetzt. Danach startet LotScout neu."
        a.addButton(withTitle: "Wiederherstellen"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        laeuft = true
        Task {
            do {
                let text = try await gesamtWiederherstellen(aus: url.path)
                laeuft = false
                neustarten(grund: "Gesamtsicherung wiederhergestellt.\n\n\(text)\n\nLotScout startet neu.")
            } catch { laeuft = false; fehler = error.localizedDescription; status = "" }
        }
    }
}
