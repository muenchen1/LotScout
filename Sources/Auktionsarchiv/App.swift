import CryptoKit
import SwiftUI
import SQLite3
import AppKit

enum Pfade {
    /// Vorgaben richten sich nach dem angemeldeten Benutzer (20.11.2026, vorher fest der Benutzerordner des Entwicklers; wichtig für einen zweiten Mac)
    static let home = NSHomeDirectory()
    static let projekt = home + "/Documents/LotScout-Entwicklung"
    /// Vorgabeordner für Datenbank, Bilder und Sicherungen bei einer Erstinstallation: Dokumente/LotScout (Wunsch Nutzer 21.11.2026;
    /// vorher fest Dokumente/Cloud-Ordner/LotScout, der Betriebsort des Nutzers). Der Betrieb des Nutzers steht ausdrücklich in den
    /// Einstellungen (datenbank, bilderNeu, sicherung.ordner auf Cloud-Ordner/LotScout) und ist von dieser Vorgabe nicht betroffen.
    static let lotscout = home + "/Documents/LotScout"
    static var datenbank: String { UserDefaults.standard.string(forKey: "datenbank") ?? lotscout + "/lotscout_betrieb.sqlite" }
    /// Prüfläufe, die Daten ändern, nur auf ausdrücklich übergebenen Kopien (15.11.2026): Startargument -datenbank nötig,
    /// nie die Prototyp-Datenbank, nie eine Betriebsdatenbank (Dateiname lotscout_betrieb*), nie die in den Einstellungen gespeicherte Datenbank.
    static var testErlaubt: Bool {
        guard CommandLine.arguments.contains("-datenbank") else { return false }
        let p = datenbank, gespeichert = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["datenbank"] as? String
        return p != projekt + "/Prototyp/baywotch_prototyp_v2.sqlite" && !(p as NSString).lastPathComponent.hasPrefix("lotscout_betrieb") && p != gespeichert
    }
    static var bilder: String { UserDefaults.standard.string(forKey: "bilder") ?? home + "/Documents/BayWotch/pics" }
    /// BayWotch-Bilderordner mitlesen (Einstellungen > Speicherorte, 20.11.2026). Aus, sobald alle Bilder im LotScout-Ordner liegen.
    static let schluesselBaywotchLesen = "bilder.baywotchLesen"
    /// Vorgabe aus (21.11.2026): neue Nutzer haben keinen BayWotch-Ordner; beim Nutzer ist der Wert ausdrücklich gesetzt.
    /// bool(forKey:) statt as? Bool, damit auch ein Startargument (-bilder.baywotchLesen YES, Prüfläufe) wirkt
    static var baywotchBilderLesen: Bool { UserDefaults.standard.object(forKey: schluesselBaywotchLesen) == nil ? false : UserDefaults.standard.bool(forKey: schluesselBaywotchLesen) }
    static var bilderNeu: String { UserDefaults.standard.string(forKey: "bilderNeu") ?? lotscout + "/Bilder" }
}

enum Modus: String { case ordner = "Gespeicherte Artikel", treffer = "Suchtreffer", lokal = "Lokale Treffer" }
enum Suchbereich: String, CaseIterable { case ebay = "eBay Suche", lokal = "Lokale Suche", nummern = "Nummern Suche", statistik = "Statistik", preisgruppen = "Preisgruppen", details = "Artikeldetails" }

@MainActor
final class AppZustand: ObservableObject {
    @Published var ordner: [Ordner] = []
    @Published var gewaehlterOrdner: Int64?
    @Published var modus: Modus = .ordner
    /// Anstoß zum Neusortieren der Artikelliste (Wunsch Nutzer 19.11.2026): Nach Speichern, Abgleich, Verschieben usw. behält die
    /// Liste ihre Reihenfolge; neu sortiert wird erst bei Klick auf einen Ordner, Wechsel des Listenreiters, Klick auf einen
    /// Spaltenkopf oder wenn neue Artikel in der Liste auftauchen.
    @Published var listenStand = 0
    /// Zuletzt markierter Artikel (Wunsch Nutzer 19.11.2026): bei mehreren markierten Artikeln zeigen die Artikeldetails diesen,
    /// z. B. beim Erweitern der Auswahl mit Umschalt und Pfeiltaste den zuletzt dazugekommenen.
    @Published var zuletztMarkiert: String?
    @Published var artikel: [Zeile] = []
    @Published var treffer: [Zeile] = []
    @Published var auswahl = Set<String>()
    @Published var maske = Suchmaske([:])
    @Published var maskeGeaendert = false
    @Published var status = ""
    @Published var laeuft = false
    /// Artikel, die der Abgleich gerade bei eBay abfragt (Hervorhebung in der Artikelliste wie BayWotch, Wunsch Nutzer 14.11.2026)
    @Published var inArbeit = Set<String>()
    var abgleichAutomatisch = false
    var abbruch = false
    /// Aufgaben-Stapel (BayWotch Handbuch Kap. 8): Stop hält auch die folgenden Aufgaben an
    var stapelAbbruch = false
    /// Artikel ausblenden (Handbuch Kap. 7.19): nur aus der Ansicht, bis zur nächsten Suche oder zum Öffnen eines Ordners
    @Published var ausgeblendet = Set<String>()
    @Published var verkaeuferAuftrag: VerkaeuferAuftrag?
    @Published var textsucheOffen = false
    @Published var historieAuftrag: HistorieAuftrag?
    @Published var transaktionAuftrag: TransaktionAuftrag?
    @Published var exportAuftrag: ExportAuftrag?
    @Published var aufgabenOffen = false
    /// "Alles abgleichen …" (Wunsch Nutzer 20.11.2026): öffnet "Mehrere Aufgaben ausführen" mit den vier Abgleichen angehakt;
    /// Wert = Bereich (0 ganze Datenbank, 1 geöffneter Ordner), nil = Dialog wie zuletzt eingestellt
    @Published var aufgabenVorgabe: Int?
    /// Zeile, zu der die Artikelliste rollen soll (Textsuche)
    @Published var rollenZu: String?
    @Published var grosserAbgleich: GrosserAbgleich?
    /// Kap. 7.17: Ergebnis der letzten eBay-Suche dieser Sitzung
    var letztesSuchergebnis: (treffer: [Zeile], daten: [String: Treffer], hinweise: [String], zeit: String)?
    @Published var maskeUnterOffen = false
    /// Kap. 12.8.1: Verkaufsoptionen (Fett, Hervorgehoben, Rahmen) in der Artikelliste hervorheben (BayWotch-Einstellung des Nutzers: an, Bild 032)
    @Published var verkaufsoptionenHervorheben = UserDefaults.standard.object(forKey: "liste.verkaufsoptionen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(verkaufsoptionenHervorheben, forKey: "liste.verkaufsoptionen") }
    }
    @Published var textsucheBegriff = ""
    @Published var textsucheOptionen = TextsucheOptionen()
    /// Reihenfolge der Artikelnummern, wie die Liste sie gerade zeigt (Sortierung per Spaltenklick); gesetzt von der Artikelliste
    var angezeigteReihenfolge: () -> [String] = { [] }
    @Published var automatischerAbgleich = UserDefaults.standard.bool(forKey: "automatischerAbgleich") {
        didSet { UserDefaults.standard.set(automatischerAbgleich, forKey: "automatischerAbgleich") }
    }
    @Published var fehler: String? {
        didSet {
            // 04.12.2026 (Prüfbericht Codex): SQLite meldet "readonly database", wenn die Datenbankdatei bei laufendem LotScout
            // verschoben wurde (Vorfall 29.11.2026 13:53). Hinweis anhängen, was zu tun ist.
            if let f = fehler, f.contains("readonly database"), !f.contains("verschoben") {
                fehler = f + ". Wurde der LotScout-Ordner bei laufendem LotScout verschoben oder umbenannt? LotScout beenden, Ordner an den alten Ort zurück, neu starten. Nichts ist verloren, die letzte Änderung wurde nur nicht gespeichert."
            }
        }
    }
    @Published var hinweise: [String] = []
    @Published var apiHeute = 0
    @Published var suchbereich: Suchbereich = .ebay
    @Published var lokal: [Zeile] = []
    @Published var lokaleKriterien = LokaleSuche()
    var letzteLokaleSuche: (LokaleSuche, [Int64]?, [String]?, [Int64]?)?
    @Published var nummernText = ""
    @Published var statAuswahl: StatistikAuswahl = .ordner
    @Published var statGruppeId: Int64 = 0   // Auswahl "Preisgruppe" (15.11.2026)
    @Published var statNurBeendete = false
    @Published var statNurErfolgreiche = false
    @Published var statOhneGeloeschte = true
    @Published var statErgebnis: StatistikErgebnis?
    @Published var statOptionen = StatOptionen()
    /// Meldung nach der Kategorieprüfung, wenn gespeicherte Suchmasken eine Kategorie benutzen, die es bei eBay nicht mehr gibt
    /// Artikel, dessen Notiz gerade bearbeitet wird (Doppelklick in der Spalte Notiz-Text oder Knopf in den Artikeldetails)
    @Published var notizArtikel: NotizAuftrag?
    // Reiter Preisgruppen (Wunsch Nutzer 14.11.2026)
    @Published var preisFilter = PreisFilter.laden() { didSet { if preisFilter != oldValue { preisFilter.speichern() } } }
    @Published var preisgruppen: [Preisgruppe] = []
    @Published var gewaehlteGruppe: Int64?
    @Published var pgZiel: PGZiel = PGZiel(rawValue: UserDefaults.standard.string(forKey: "preisgruppen.ziel") ?? "") ?? .markiert {
        didSet { UserDefaults.standard.set(pgZiel.rawValue, forKey: "preisgruppen.ziel") } }
    @Published var pgModus: PGModus = PGModus(rawValue: UserDefaults.standard.string(forKey: "preisgruppen.modus") ?? "") ?? .suchen {
        didSet { UserDefaults.standard.set(pgModus.rawValue, forKey: "preisgruppen.modus") } }
    /// Volle eBay-Daten nicht gespeicherter Suchtreffer (Beschreibung, Merkmale, Bilder) für die Artikeldetails, nur für diese Sitzung
    /// (Wunsch Nutzer 14.11.2026: in den Artikeldetails fehlten bei Suchtreffern die Angaben)
    @Published var trefferDetails: [String: ArtikelDaten] = [:]
    @Published var gruppenAuftrag: GruppenAuftrag?
    @Published var betragAuftrag: BetragAuftrag?
    @Published var kategorieWarnung: String?
    @Published var kategorieStatus = ""
    @Published var aufraeumOffen = false
    @Published var aufgeklappt = Set<Int64>()
    @Published var mitUnterordnern = false

    /// Kinder je Ordner (Wurzel = 0), alphabetisch wie im BayWotch-Baum
    var kinder: [Int64: [Ordner]] {
        let ids = Set(ordner.map(\.id))
        var k: [Int64: [Ordner]] = [:]
        for o in ordner { k[(o.ueberordnerId.flatMap { ids.contains($0) && $0 != o.id ? $0 : nil }) ?? 0, default: []].append(o) }
        for key in k.keys { k[key]!.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        return k
    }
    func setzeAufgeklappt(_ id: Int64, _ an: Bool) {
        if an { aufgeklappt.insert(id) } else { aufgeklappt.remove(id) }
        db?.setzeAufgeklappt(id, an)
    }
    @Published var nummernUebergehen = false
    @Published var nummernAutoSpeichern = false
    @Published var ordnerDialog: OrdnerListe.OrdnerDialog?
    @Published var ordnerLoeschen: Ordner?
    @Published var ordnerVerschieben: Ordner?
    @Published var ordnerEigenschaften: Ordner?
    var gewaehltesOrdnerObjekt: Ordner? { ordner.first { $0.id == gewaehlterOrdner } }
    var waehrungen: [Int64: Waehrung] = [:]
    var trefferDaten: [String: Treffer] = [:]
    var db: Datenbank?
    let bilder: Bilder
    let ebay = EbayClient()
    /// eBay-Zugang (21.11.2026): Assistent offen; Quelle des Schlüssels (Schlüsselbund, Datei oder keiner)
    @Published var ebayZugangOffen = false
    /// Datenbank fehlt beim Start (erster Start auf einem Mac): Rückfrage im Hauptfenster
    @Published var datenbankFehltFrage = false
    /// Bilderordner fehlt bei vorhandener Datenbank (04.12.2026, Prüfbericht Codex nach dem Vorfall 28./29.11.2026: Ordner Bilder
    /// war umbenannt, LotScout legte still einen leeren an und lud danach 35.962 Bilder nach). Jetzt erst fragen, nichts anlegen.
    @Published var bilderOrdnerFehltFrage = false
    var bilderOrdnerDa: Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: bilder.zusatz.path, isDirectory: &d) && d.boolValue }
    func bilderOrdnerAnlegen() {
        do {
            try FileManager.default.createDirectory(at: bilder.zusatz, withIntermediateDirectories: true)
            db?.ereignis("Warnung", "Bilderordner fehlte, auf Wunsch leer neu angelegt: \(bilder.zusatz.path)")
            status = "Leerer Bilderordner angelegt"
        } catch { fehler = "Bilderordner nicht anlegbar: \(error.localizedDescription)" }
    }
    /// Legt die neue leere Datenbank an und startet LotScout neu (bei -erststarttest ohne Neustart)
    /// Ordner für die Ersteinrichtung: Ordner der gesuchten Datenbank (ohne Einstellung Dokumente/LotScout)
    var ersteinrichtungVorgabe: String { (Pfade.datenbank as NSString).deletingLastPathComponent }
    /// Ersteinrichtung "Anderen Ort wählen …": Ordner wählen (der Nutzer wählt selbst), dann wie neueDatenbankAnlegenUndNeustart
    func ersteinrichtungOrtWaehlen() {
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.directoryURL = URL(fileURLWithPath: Pfade.home + "/Documents")
        p.prompt = "Diesen Ordner verwenden"
        p.message = "Ordner für LotScout wählen (Datenbank, Bilder, Sicherungen). Liegt dort schon eine LotScout-Datenbank, wird sie verwendet."
        guard p.runModal() == .OK, let url = p.url else { datenbankFehltFrage = true; return }
        neueDatenbankAnlegenUndNeustart(ordner: url.path)
    }
    /// Ersteinrichtung (21.11.2026): im Ordner vorhandene LotScout-Datenbank verwenden oder neue leere anlegen; Datenbank,
    /// Bilder (Ordner/Bilder) und Sicherungen (Ordner/Sicherungen) ausdrücklich in den Einstellungen speichern, dann Neustart.
    /// Mit -erststarttest: nichts in den Einstellungen speichern, kein Neustart (Prüflauf auf dem i7, gleiche Kennung wie der Betrieb).
    func neueDatenbankAnlegenUndNeustart(ordner: String? = nil) {
        let dir = ordner ?? ersteinrichtungVorgabe
        let ziel: String
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            switch try Speicherort.datenbankImOrdner(dir) {
            case let .vorhanden(p, _): ziel = p
            case let .neu(p):
                ziel = ordner == nil ? Pfade.datenbank : p
                try NeueDatenbank.anlegen(ziel)
                if let d = try? Datenbank(pfad: ziel) { d.ereignis("Info", "Neue leere Datenbank angelegt: \(ziel)") }
            }
        } catch { fehler = "Neue Datenbank nicht angelegt: \(error.localizedDescription)"; return }
        if CommandLine.arguments.contains("-erststarttest") { status = "ERSTSTARTTEST: Datenbank \(ziel), Bilder \(dir)/Bilder, Sicherungen \(dir)/Sicherungen"; print(status); return }
        let ud = UserDefaults.standard
        ud.set(ziel, forKey: "datenbank"); ud.set(dir + "/Bilder", forKey: "bilderNeu"); ud.set(dir + "/Sicherungen", forKey: "sicherung.ordner")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-n", Bundle.main.bundlePath]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }
    @Published var ebayZugangQuelle: EbayZugang.Quelle = .keiner
    func ebayZugangAktualisieren() { ebayZugangQuelle = EbayZugang.quelle; ebay.zugangGeaendert() }

    /// Nur ein LotScout je Datenbank (15.11.2026): Sperrdatei neben der Datenbank mit flock. Die Sperre gilt,
    /// solange das Programm läuft, und verschwindet auch nach einem Absturz. Zweiter Start: Meldung und Ende.
    static var sperre: Int32 = -1
    static func sichereEinzigeInstanz() {
        let pfad = Pfade.datenbank + ".lotscout-sperre"
        sperre = open(pfad, O_RDWR | O_CREAT, 0o644)
        guard sperre >= 0 else { return }   // Sperrdatei nicht anlegbar: ohne Schutz weiter (Vermutung: nur bei fehlenden Rechten)
        if flock(sperre, LOCK_EX | LOCK_NB) != 0 {
            let a = NSAlert(); a.alertStyle = .warning
            a.messageText = "LotScout läuft schon mit dieser Datenbank"
            a.informativeText = "\(Pfade.datenbank)\n\nZwei Programme auf derselben Datenbank können sich gegenseitig Änderungen überschreiben. Dieses zweite LotScout wird beendet."
            a.runModal()
            exit(0)
        }
        ftruncate(sperre, 0)
        let info = "PID \(ProcessInfo.processInfo.processIdentifier), \(Datenbank.jetzt)\n"
        _ = info.withCString { write(sperre, $0, strlen($0)) }
    }

    init() {
        // Erster Start auf einem Mac ohne Datenbank (21.11.2026): Rückfrage erst im Fenster (datenbankFehltFrage), nicht hier.
        // Korrektur 21.11.2026: ein NSAlert in diesem init lief während des Aufbaus der SwiftUI-Ansicht und brachte LotScout
        // auf dem M2 zum Absturz (AttributeGraph precondition failure, Exitcode 134). Nicht in Prüfläufen mit -datenbank,
        // außer mit -erststarttest (dann ohne Neustart).
        let datenbankFehlt = !FileManager.default.fileExists(atPath: Pfade.datenbank)
            && (!CommandLine.arguments.contains("-datenbank") || CommandLine.arguments.contains("-erststarttest"))
        // Korrektur 29.11.2026 (Wunsch Nutzer): ohne Datenbank weder Sperrdatei noch Bilderordner anlegen. Vorher blieb nach
        // "Beenden" im Erststart-Dialog der Ordner Dokumente/LotScout mit Bilder und lotscout_betrieb.sqlite.lotscout-sperre zurück.
        // Nach dem Anlegen startet LotScout neu; dann gibt es die Datenbank, und Sperre und Bilderordner entstehen wie bisher.
        if !datenbankFehlt { AppZustand.sichereEinzigeInstanz() }
        // Datenbank da, Bilderordner fehlt (nicht in Prüfläufen mit -datenbank): nicht still anlegen, sondern im Fenster fragen
        let bilderFehlen = !datenbankFehlt && !CommandLine.arguments.contains("-datenbank")
            && !FileManager.default.fileExists(atPath: Pfade.bilderNeu)
        bilder = Bilder(ordner: Pfade.baywotchBilderLesen ? URL(fileURLWithPath: Pfade.bilder) : nil, zusatz: URL(fileURLWithPath: Pfade.bilderNeu),
                        anlegen: !datenbankFehlt && !bilderFehlen)
        do {
            let d = try Datenbank(pfad: Pfade.datenbank)
            db = d
            ebay.protokoll = { [weak d] a, c in DispatchQueue.main.async { d?.apiAufruf(a, c) } }
            ebay.fehlerMeldung = { [weak d] t in DispatchQueue.main.async { d?.ereignis("eBay-Fehler", t) } }
            ebay.zugangFehlt = { [weak self] in DispatchQueue.main.async { self?.ebayZugangOffen = true } }
            waehrungen = try d.waehrungen()
            // Ortsregel (21.11.2026, Projekt_Tracking "Wo LotScout liegt"): Betrieb nicht aus dem Vault (gilt nur, wo es den Vault gibt)
            var imVault: [String] = []
            if Bundle.main.bundlePath.hasPrefix(Pfade.projekt) { imVault.append("das Programm läuft aus dem Vault") }
            if Pfade.datenbank.hasPrefix(Pfade.projekt) { imVault.append("die Datenbank liegt im Vault") }
            if Pfade.bilderNeu.hasPrefix(Pfade.projekt) { imVault.append("der Bilderordner liegt im Vault") }
            if !imVault.isEmpty {
                fehler = "Achtung: " + imVault.joined(separator: ", ") + ". Programm, Datenbank und Bilder gehören nicht in den Vault (Einstellungen > Speicherorte)."
                d.ereignis("Warnung", fehler ?? "")
            }
            ordner = try d.ordner()
            aufgeklappt = Set(ordner.filter(\.aufgeklappt).map(\.id))
            apiHeute = d.apiAufrufeHeute()
            // Startordner laut Einstellungen (Wunsch Nutzer 14.11.2026): 0 keiner, 1 zuletzt geöffneter, 2 fester Ordner (Vorgabe 00 Laufend wie bisher)
            // Keine Vorgabe mehr (Wunsch Nutzer 14.11.2026): ohne Einstellung startet LotScout ohne Ordner.
            // War schon ein fester Ordner gewählt (start.ordner ohne start.modus), bleibt diese Wahl gültig.
            let ud = UserDefaults.standard
            if ud.object(forKey: "start.modus") == nil { ud.set(ud.integer(forKey: "start.ordner") > 0 ? 2 : 0, forKey: "start.modus") }
            let startModus = ud.integer(forKey: "start.modus")
            let gibt = { (id: Int64) in self.ordner.contains { $0.id == id } }
            let ziel: Int64? = startModus == 1 ? Int64(ud.integer(forKey: "start.zuletzt")) : (startModus == 2 ? Int64(ud.integer(forKey: "start.ordner")) : nil)
            // Kap. 6.5: ohne Startordner die Benutzer-Grundeinstellung der Suchmaske laden
            if let ziel, gibt(ziel) { waehle(ziel, abgleich: false) } else { keinOrdner(); grundeinstellungLaden(stumm: true) }
            status = "Datenbank: \(Pfade.datenbank)"
        } catch { fehler = error.localizedDescription }
        // Prüflauf der eBay-Filter (nur mit Startargument -filtertest; beendet sich danach ohne Aufräumen)
        if CommandLine.arguments.contains("-filtertest") { let e = ebay; Task { await FilterTest.lauf(e); exit(0) } }
        // Prüflauf für die Meldung echter eBay-Fehler im Ereignisprotokoll (Startargument -fehlertest; ungültiger Marktplatz EBAY_XX)
        if CommandLine.arguments.contains("-fehlertest") {
            Task { _ = try? await self.ebay.kategorieVersion(markt: "EBAY_XX"); try? await Task.sleep(nanoseconds: 1_000_000_000)
                   self.ereignisMitAbrufen("Info", "Fehlertest Ereignisprotokoll"); try? await Task.sleep(nanoseconds: 500_000_000); exit(0) }
        }
        // Kategoriebaum höchstens einmal pro Woche auf eine neue eBay-Version prüfen (Wunsch Nutzer 14.11.2026)
        // Prüflauf Preisgruppen (Startargument -pgtest, nur zusammen mit -datenbank <Kopie>; beendet sich danach ohne Aufräumen)
        if CommandLine.arguments.contains("-pgtest"), let db { PGTest.lauf(db: db, ordnerNamen: ordnerNamen); exit(0) }
        // Prüflauf Sichern und Wiederherstellen (Startargument -sicherungstest, nur mit -datenbank <Kopie>)
        if CommandLine.arguments.contains("-sicherungstest"), let db, Pfade.testErlaubt {
            SicherungsTest.lauf(self, db: db)
        }
        // Diagnose (17.11.2026): -rohabruf <Nummer> … zeigt Versandoptionen, Preis und Währung direkt von eBay, speichert nichts
        if let i = CommandLine.arguments.firstIndex(of: "-rohabruf"), Pfade.testErlaubt {
            let nummern = Array(CommandLine.arguments[(i + 1)...].prefix { !$0.hasPrefix("-") }); let e = ebay
            Task {
                for n in nummern {
                    let (code, j) = (try? await e.rohArtikel(n)) ?? (0, [:])
                    func g(_ v: Any?) -> String { guard let d = v as? [String: Any] else { return "-" }; return "\(d["value"] ?? "?") \(d["currency"] ?? "")" + (d["convertedFromValue"] != nil ? " (aus \(d["convertedFromValue"]!) \(d["convertedFromCurrency"] ?? ""))" : "") }
                    var z = "\(n) HTTP \(code) | Preis \(g(j["price"])) | Gebot \(g(j["currentBidPrice"])) | Ort \((j["itemLocation"] as? [String: Any])?["country"] ?? "-") | Optionen \((j["buyingOptions"] as? [String])?.joined(separator: ",") ?? "-")"
                    let so = j["shippingOptions"] as? [[String: Any]] ?? []
                    z += " | Versandoptionen \(so.count): " + so.map { "\($0["shippingServiceCode"] ?? $0["type"] ?? "?") \(g($0["shippingCost"])) [\($0["shippingCostType"] ?? "")]" }.joined(separator: "; ")
                    if so.isEmpty { z += " keine; pickupOptions \(j["pickupOptions"] != nil ? "vorhanden" : "fehlen")" }
                    z += " | Zustand \(j["conditionId"] ?? "-") \(j["condition"] ?? "-")"
                    // Ergänzung 22.11.2026: Verfügbarkeit und Mengen (Vergleich verkaufte Menge)
                    let va = (j["estimatedAvailabilities"] as? [[String: Any]]) ?? []
                    z += " | Verfügbarkeiten \(va.count): " + va.map { "verkauft \($0["estimatedSoldQuantity"] ?? "-"), verfügbar \($0["estimatedAvailableQuantity"] ?? "-"), Rest \($0["estimatedRemainingQuantity"] ?? "-"), Status \($0["estimatedAvailabilityStatus"] ?? "-")" }.joined(separator: "; ")
                    z += " | Gebote \(j["bidCount"] ?? "-") | Ende \(j["itemEndDate"] ?? "-")"
                    print(z)
                    if code == 400, let d = try? await e.artikelGruppe(n) {
                        print("\(n) Artikelgruppe | Preis \(Double(d.treffer.sofortE4) / 10000) \(d.treffer.waehrung) | verkauft \(d.treffer.verkauft.map(String.init) ?? "-") | verfügbar \(d.treffer.verfuegbar.map(String.init) ?? "-")")
                    }
                }
                exit(0)
            }
        }
        if CommandLine.arguments.contains("-gesamttest"), let db, Pfade.testErlaubt {
            Task { await SicherungsTest.gesamt(self, db: db) }
        }
        if CommandLine.arguments.contains("-reparaturtest"), let db, Pfade.testErlaubt {
            SicherungsTest.reparatur(db: db)
        }
        // Prüflauf Stabilisierung nach Prüfbericht 15.11.2026 (Startargument -stabtest, nur mit -datenbank <Kopie>)
        if CommandLine.arguments.contains("-stabtest"), let db, Pfade.testErlaubt {
            Task { await StabTest.lauf(self, db: db) }
        }
        // Prüflauf Preis- und Mengenhistorie (Startargument -historietest <Nummer> ..., nur mit -datenbank <Kopie>): Abgleich der Nummern, Historie ausgeben
        if let i = CommandLine.arguments.firstIndex(of: "-historietest"), let db, Pfade.testErlaubt {
            let nummern = Array(CommandLine.arguments[(i + 1)...].prefix { !$0.hasPrefix("-") }); let e = ebay
            let neu = CommandLine.arguments.contains("-neu"), aufr = CommandLine.arguments.contains("-aufraeumen")
            func zahl(_ n: String) -> Int { db.preisMengenHistorie(n).count }
            Task {
                // -aufraeumen: Nummern nach "Gelöschte Objekte" verschieben und nur diesen Aufräumpunkt ausführen
                if aufr {
                    for n in nummern { print("VOR AUFRAEUMEN \(n): \(zahl(n)) Historienzeilen") }
                    _ = try? db.verschiebe(nummern, nach: Datenbank.ordnerGeloescht)
                    let o = AufraeumOptionen(beendeteIgnorierte: false, beschreibungenIgnorierte: false, geloeschteLeeren: true, komprimieren: false, neuFlag: false)
                    print("AUFRAEUMEN: \((try? db.aufraeumen(o, jetzt: Datenbank.jetzt))?.joined(separator: ", ") ?? "Fehler")")
                    for n in nummern {
                        var da = 0
                        _ = try? db.abfrage("SELECT COUNT(*) FROM artikel WHERE article_no=?", [.text(n)]) { st in da = Int(sqlite3_column_int64(st, 0)) }
                        print("NACH AUFRAEUMEN \(n): Artikel \(da), \(zahl(n)) Historienzeilen")
                    }
                    exit(0)
                }
                for n in nummern {
                    // -neu: Artikel samt Historie in der Kopie entfernen und wie ein neuer Suchtreffer speichern (Anfangsstand)
                    if neu, let d = try? await e.artikel(n) {
                        _ = try? db.abfrage("DELETE FROM preis_menge_historie WHERE article_no=?", [.text(n)])
                        _ = try? db.abfrage("DELETE FROM artikel WHERE article_no=?", [.text(n)])
                        let r = try? db.speichere([d.treffer], inOrdner: 6, beobachten: false)
                        print("NEU GESPEICHERT \(n): \(r.map { "\($0.neu) neu" } ?? "Fehler"), Kaufoptionen \(d.treffer.kaufoptionen)")
                        for h in db.preisMengenHistorie(n) { print("  \(h.zeitpunkt) | \(h.waehrung ?? "-") | \(h.preisE4.map(String.init) ?? "-") | Gebot \(h.gebotE4.map(String.init) ?? "-") | Gebote \(h.gebote.map(String.init) ?? "-") | \(h.angeboten.map(String.init) ?? "-") | \(h.verkauft.map(String.init) ?? "-") | \(h.quelle)") }
                        continue
                    }
                    do { if let d = try await e.artikel(n) { try db.abgleich(d); print("ABGLEICH \(n) ok") } else { print("ABGLEICH \(n) keine Daten") } }
                    catch { print("ABGLEICH \(n) Fehler \(error)") }
                    for h in db.preisMengenHistorie(n) where h.quelle != "BayWotch" { print("  \(h.zeitpunkt) | \(h.waehrung ?? "-") | \(h.preisE4.map(String.init) ?? "-") | Gebot \(h.gebotE4.map(String.init) ?? "-") | Gebote \(h.gebote.map(String.init) ?? "-") | \(h.angeboten.map(String.init) ?? "-") | \(h.verkauft.map(String.init) ?? "-") | \(h.quelle)") }
                    print("  BayWotch-Einträge: \(db.preisMengenHistorie(n).filter { $0.quelle == "BayWotch" }.count)")
                }
                exit(0)
            }
        }
        // Ansichtstest (27.12.2026, nur mit -datenbank <Kopie>): -historieansicht <Nummer> öffnet die Preis- und Mengenhistorie beim Start
        if let i = CommandLine.arguments.firstIndex(of: "-historieansicht"), i + 1 < CommandLine.arguments.count, Pfade.testErlaubt {
            let nr = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.historieAuftrag = HistorieAuftrag(nummer: nr, titel: "Ansichtstest " + nr) }
        }
        // Ansichtstest Rechtsklick-Menü (27.12.2026, nur mit -datenbank <Kopie>): -menueansicht <Ordner> <Zeile>
        if let i = CommandLine.arguments.firstIndex(of: "-menueansicht"), i + 2 < CommandLine.arguments.count, Pfade.testErlaubt,
           let o = Int64(CommandLine.arguments[i + 1]), let zeile = Int(CommandLine.arguments[i + 2]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.waehle(o, mitUnterordnern: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { ArtikelMenue.ansichtstest(zeile) }
        }
        // eBay-Zugang (21.11.2026): ohne eigenen Schlüssel beim Start den Assistenten zeigen (nicht in Prüfläufen; Ansichtstest -zugangansicht)
        // -zugangtestdienst: Testinstanz nutzt einen eigenen Schlüsselbund-Eintrag und nicht die Datei, der echte Zugang bleibt unberührt
        if CommandLine.arguments.contains("-zugangtestdienst"), Pfade.testErlaubt { EbayZugang.testDienst = "LotScout eBay-Zugang TEST" }
        ebayZugangQuelle = EbayZugang.quelle
        if (ebayZugangQuelle == .keiner && !CommandLine.arguments.contains("-datenbank") && db != nil) || CommandLine.arguments.contains("-zugangansicht") { ebayZugangOffen = true }
        if datenbankFehlt { fehler = nil; datenbankFehltFrage = true }
        if bilderFehlen { bilderOrdnerFehltFrage = true; db?.ereignis("Warnung", "Bilderordner fehlt beim Start: \(Pfade.bilderNeu)") }
        if !CommandLine.arguments.contains("-filtertest") && !CommandLine.arguments.contains("-stattest") && !CommandLine.arguments.contains("-fehlertest"),
           ebayZugangQuelle != .keiner {
            UserDefaults.standard.register(defaults: ["kategorien.pruefen": true])
            Task { await self.pruefeKategorien() }
            Task { await self.taeglicherAbgleichLaufende() }
        }
        // Ansichtstest: Statistik mit eigenem Zeitraum öffnen, damit die Datumsfelder sichtbar sind (Startargument -stateigener)
        if CommandLine.arguments.contains("-stateigener") { statOptionen.zeitraum = .eigener }
        // Wartung (22.11.2026): -gesamtsicherungnach <Ordner> legt eine Gesamtsicherung des eingestellten Betriebs an (nur lesen und
        // neue Dateien schreiben, ohne pics), meldet das Ergebnis und endet ohne Aufräumen beim Beenden.
        if let i = CommandLine.arguments.firstIndex(of: "-gesamtsicherungnach"), i + 1 < CommandLine.arguments.count, db != nil {
            let ziel = CommandLine.arguments[i + 1]
            Task { do { let e = try await self.gesamtSichern(ziel: ziel, mitPics: false); let weg = SicherungsAufbewahrung.aufraeumen(ordner: ziel, art: .gesamt); print("GESAMTSICHERUNG OK: \(e.ordner)\n\(e.bericht)" + (weg.isEmpty ? "" : "\nIn den Papierkorb: " + weg.joined(separator: ", "))); exit(0) }
                   catch { print("GESAMTSICHERUNG FEHLER: \(error.localizedDescription)"); exit(1) } }
        }
        // Prüfung der Wiederherstellung (22.11.2026): nur in einer Testkopie mit eigener Kennung, nie im Betrieb
        if let i = CommandLine.arguments.firstIndex(of: "-gesamtwiederherstellentest"), i + 1 < CommandLine.arguments.count,
           Bundle.main.bundleIdentifier != "local.lotscout.app", db != nil {
            let quelle = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.gesamtWiederherstellenAusfuehren(quelle) }
        }
        // Ansichtstest: Lokale Suche öffnen und mit den gespeicherten Kriterien des Startordners suchen (Startargument -lokalansicht)
        if CommandLine.arguments.contains("-lokalansicht") { suchbereich = .lokal; Task { try? await Task.sleep(for: .seconds(3)); self.sucheLokal() } }
        // Prüflauf der Statistik (nur mit Startargument -stattest <Ordner-ID|alle>; beendet sich danach ohne Aufräumen)
        if CommandLine.arguments.contains("-stattest"), let db { StatTest.lauf(db: db, ordnerNamen: ordnerNamen); exit(0) }
    }

    var ordnerNamen: [Int64: String] { Dictionary(uniqueKeysWithValues: ordner.map { ($0.id, $0.name) }) }
    var aktuelleListe: [Zeile] { switch modus { case .ordner: return artikel; case .treffer: return treffer; case .lokal: return lokal } }
    var aktuellerOrdner: Ordner? { ordner.first { $0.id == gewaehlterOrdner } }

    var ordnerBaum: [(Ordner, Int)] {
        var kinder: [Int64: [Ordner]] = [:]
        let ids = Set(ordner.map(\.id))
        for o in ordner { kinder[(o.ueberordnerId.flatMap { ids.contains($0) && $0 != o.id ? $0 : nil }) ?? 0, default: []].append(o) }
        var aus: [(Ordner, Int)] = []
        func lauf(_ p: Int64, _ t: Int) {
            for o in (kinder[p] ?? []).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                aus.append((o, t)); if t < 20 { lauf(o.id, t + 1) }
            }
        }
        lauf(0, 0)
        return aus
    }

    /// Einzelne Zeilen nach dem Abgleich sofort neu lesen (Wunsch Nutzer 14.11.2026: Anzeige gleich aktualisieren, nicht erst am Ende).
    func aktualisiereZeilen(_ nummern: [String]) {
        guard let db, !nummern.isEmpty else { return }
        guard let neu = try? db.artikel(nummern: nummern, ordnerNamen: ordnerNamen) else { return }
        let m = Dictionary(uniqueKeysWithValues: neu.map { ($0.nummer, $0) })
        func ersetze(_ l: [Zeile]) -> [Zeile] { l.map { m[$0.nummer] ?? $0 } }
        if artikel.contains(where: { m[$0.nummer] != nil }) { artikel = ersetze(artikel) }
        if lokal.contains(where: { m[$0.nummer] != nil }) { lokal = ersetze(lokal) }
    }

    func neuLaden() {
        guard let db else { return }
        do {
            ordner = try db.ordner()
            if let o = gewaehlterOrdner { artikel = mitUnterordnern ? try db.artikel(ordnerIds: unterordner(o), ordnerNamen: ordnerNamen) : try db.artikel(ordnerId: o, ordnerNamen: ordnerNamen) }
            if let (k, ids, nr, oi) = letzteLokaleSuche { lokal = try db.lokaleSuche(k, ordnerIds: ids, ordnerNamen: ordnerNamen, nurNummern: nr, nurOrdnerIds: oi).zeilen }
            else if !lokal.isEmpty {
                // Treffer der Nummern Suche nach Abgleich o. ä. neu lesen (vorher blieb die Anzeige alt; gefunden 08.11.2026)
                let neu = Dictionary(uniqueKeysWithValues: try db.artikel(nummern: lokal.map(\.nummer), ordnerNamen: ordnerNamen).map { ($0.nummer, $0) })
                lokal = lokal.compactMap { neu[$0.nummer] }
            }
            if !ausgeblendet.isEmpty { artikel.removeAll { ausgeblendet.contains($0.nummer) }; lokal.removeAll { ausgeblendet.contains($0.nummer) } }
            markiereTreffer()
            apiHeute = db.apiAufrufeHeute()
        } catch { fehler = error.localizedDescription }
    }

    /// Ordner oeffnen: Artikel und Suchmaske laden, laufende Artikel abgleichen (wie BayWotch "Aktualisiere Auktionen").
    /// Klick: Ordner öffnen. Doppelklick (mitUnterordnern): Ordner inklusive aller Unterordner öffnen, wie BayWotch
    /// "Öffnen inklusive Unterordner" (Menü Ordnerbaum, Bild 017). Die Liste unten wechselt immer auf "Gespeicherte Artikel".
    /// Hinweis am Symbol "Neuer Ordner": wo der neue Ordner entsteht
    var neuerOrdnerHinweis: String { gewaehltesOrdnerObjekt.map { "Neuer Unterordner in „\($0.name)“ (Klick in den leeren Bereich der Ordnerliste oder Escape: oberste Ebene)" } ?? "Neuer Ordner auf oberster Ebene" }

    /// Keinen Ordner wählen (Klick in den leeren Bereich der Ordnerliste oder Escape, Wunsch Nutzer 14.11.2026).
    /// Danach legt das Ordner-Plus-Symbol einen Ordner auf der obersten Ebene an.
    func keinOrdner() {
        gewaehlterOrdner = nil; mitUnterordnern = false; auswahl = []; modus = .ordner; artikel = []; treffer = []; trefferDaten = [:]; hinweise = []
        status = "Kein Ordner gewählt. Das Symbol \"Neuer Ordner\" legt einen Ordner auf der obersten Ebene an."
    }

    func waehle(_ id: Int64?, abgleich: Bool = true, mitUnterordnern: Bool = false) {
        guard let db else { return }
        guard let id else { if gewaehlterOrdner != nil { keinOrdner() }; return }
        UserDefaults.standard.set(Int(id), forKey: "start.zuletzt")
        listenStand &+= 1
        if id == gewaehlterOrdner && mitUnterordnern == self.mitUnterordnern && modus == .ordner && !artikel.isEmpty { return }
        gewaehlterOrdner = id; self.mitUnterordnern = mitUnterordnern; auswahl = []; modus = .ordner; treffer = []; trefferDaten = [:]; hinweise = []; ausgeblendet = []
        do {
            artikel = mitUnterordnern ? try db.artikel(ordnerIds: unterordner(id), ordnerNamen: ordnerNamen) : try db.artikel(ordnerId: id, ordnerNamen: ordnerNamen)
            if mitUnterordnern { status = "\(aktuellerOrdner?.name ?? "") inklusive Unterordner: \(artikel.count) Artikel" }
            maske = Suchmaske(try db.suchmaske(ordner: id)); maskeGeaendert = false
            if let l = try db.lokaleSuche(ordner: id) { lokaleKriterien = l }
        } catch { fehler = error.localizedDescription }
        // Automatischer Abgleich beim Öffnen nur, wenn eingeschaltet (Standard aus, Wunsch Nutzer 08.11.2026)
        if abgleich && automatischerAbgleich { Task { await gleicheAb(nurLaufende: true, automatisch: true) } }
    }

    // MARK: Ordner verwalten

    func neuerOrdner(_ name: String, unter: Int64?) {
        guard let db, !name.isEmpty else { return }
        do { let id = try db.neuerOrdner(name: name, ueberordner: unter); neuLaden(); waehle(id, abgleich: false); status = "Ordner \"\(name)\" angelegt" }
        catch { fehler = error.localizedDescription }
    }
    func umbenennen(_ id: Int64, _ name: String) {
        guard let db, !name.isEmpty else { return }
        do { try db.umbenennen(ordner: id, name: name); neuLaden(); status = "Ordner umbenannt in \"\(name)\"" } catch { fehler = error.localizedDescription }
    }
    func loesche(_ id: Int64) {
        guard let db else { return }
        do {
            let r = try db.loesche(ordner: id)
            neuLaden(); waehle(Datenbank.ordnerGeloescht, abgleich: false)
            status = "\(r.ordner) Ordner gelöscht, \(r.artikel) Artikel nach Gelöschte Objekte verschoben"
        } catch { fehler = error.localizedDescription }
    }

    func verschiebeOrdner(_ id: Int64, nach ziel: Int64?) {
        guard let db else { return }
        if let z = ziel, unterordner(id).contains(z) { fehler = "Ein Ordner kann nicht in sich selbst oder einen eigenen Unterordner verschoben werden"; return }
        do { try db.verschiebeOrdner(id, nach: ziel); neuLaden(); status = "Ordner verschoben nach \(ziel.flatMap { ordnerNamen[$0] } ?? "oberste Ebene")" }
        catch { fehler = error.localizedDescription }
    }
    func klone(_ id: Int64) {
        guard let db else { return }
        do { let neu = try db.klone(ordner: id); neuLaden(); waehle(neu, abgleich: false); status = "Ordner geklont (Suchmaske übernommen, ohne Artikel)" }
        catch { fehler = error.localizedDescription }
    }

    /// Fehlende Bilder nachladen (BayWotch Ordnerbaum-Menü): Artikel des Ordners ohne Bilddatei, Bild von pic_url laden,
    /// nur in Prototyp/pics_neu speichern (pics wird nie beschrieben), pic_saved = 1 setzen.
    func fehlendeBilderNachladen(vorgabe: [Zeile]? = nil) async {
        guard let db, !laeuft else { return }
        // 04.12.2026: ohne Bilderordner nicht nachladen (sonst gelten alle Bilder als fehlend, Vorfall 29.11.2026)
        guard bilderOrdnerDa else {
            fehler = "Bilder nachladen abgebrochen: Bilderordner nicht gefunden (\(bilder.zusatz.path)). Wurde er umbenannt oder verschoben? LotScout beenden und den Ordner zurückholen."
            db.ereignis("Warnung", fehler ?? ""); return
        }
        let liste = (vorgabe ?? aktuelleListe).filter { !$0.istTreffer && !bilder.vorhanden($0.nummer) && ($0.bildURL ?? "").hasPrefix("http") }
        if liste.isEmpty { status = "Keine fehlenden Bilder"; return }
        laeuft = true; defer { laeuft = false }
        var ok = 0, fehl = 0, i = 0
        // Gründe (22.11.2026): nach dem Abgleich vom 22.11. 152 Fehler ohne Angabe; Prüfung: 141 alte Bildadressen (2005 bis 2008, http)
        // liefert eBay nur noch als Platzhalter 80 x 80 (1.359 Byte, bei allen gleich), 11 fremde Server mit 403, 404 oder ohne Antwort.
        var platzhalter = 0, httpFehler = 0, netz = 0
        abbruch = false
        for z in liste {
            if abbruch { break }
            i += 1; status = "Bilder nachladen … \(i)/\(liste.count)"
            // Wie BayWotch höchstens 400 Pixel (Stichprobe der 30 neuesten Dateien in pics: 20 mit 400 Pixel Breite).
            // eBay-Bildgrößen geprüft 08.11.2026: $_1 = 300 x 400, $_12 = 375 x 500, $_57 = 1199 x 1599.
            var adresse = z.bildURL!
                .replacingOccurrences(of: #"\$_\d+\."#, with: "\\$_1.", options: .regularExpression)
                .replacingOccurrences(of: #"s-l\d+\."#, with: "s-l400.", options: .regularExpression)
            // eBay-Bildserver nur noch über https (alte Adressen http://iNN.ebayimg.com leiten weiter)
            if adresse.hasPrefix("http://"), let h = URL(string: adresse)?.host, h.hasSuffix("ebayimg.com") { adresse = "https://" + adresse.dropFirst(7) }
            guard let url = URL(string: adresse) else { fehl += 1; netz += 1; continue }
            do {
                let (d, r) = try await URLSession.shared.data(from: url)
                guard (r as? HTTPURLResponse)?.statusCode == 200, let bild = NSImage(data: d) else { fehl += 1; httpFehler += 1; continue }
                // Platzhalter von eBay für nicht mehr vorhandene Bilder nicht speichern
                if EbayBild.istPlatzhalter(d, bild) { fehl += 1; platzhalter += 1; continue }
                let endung = url.pathExtension.lowercased().isEmpty ? "jpg" : url.pathExtension.lowercased()
                try bilder.speichere(z.nummer, daten: d, endung: endung)
                try db.setzeBildGespeichert(z.nummer)
                ok += 1
            } catch { fehl += 1; netz += 1 }
        }
        let gruende = fehl == 0 ? "" : " (Bild bei eBay nicht mehr vorhanden \(platzhalter), Server meldet Fehler oder kein Bild \(httpFehler), Adresse oder Netzwerk \(netz))"
        ereignisMitAbrufen("Bilder", "Fehlende Bilder nachgeladen: \(ok) gespeichert im Bilderordner, \(fehl) Fehler" + gruende)
        status = "Bilder nachladen: \(ok) geladen, \(fehl) Fehler"
        neuLaden()
    }

    func loescheMaske() {
        guard let db, let o = gewaehlterOrdner else { return }
        do { try db.loescheSuchmaske(ordner: o); maske = Suchmaske([:]); maskeGeaendert = false; ordner = try db.ordner(); status = "Suchmaske gelöscht" }
        catch { fehler = error.localizedDescription }
    }
    func speichereLokaleSuche() {
        guard let db, let o = gewaehlterOrdner else { return }
        do { try db.speichereLokaleSuche(ordner: o, lokaleKriterien); ordner = try db.ordner(); status = "Lokale Suche im Ordner gespeichert" }
        catch { fehler = error.localizedDescription }
    }
    func loescheLokaleSuche() {
        guard let db, let o = gewaehlterOrdner else { return }
        do { try db.loescheLokaleSuche(ordner: o); ordner = try db.ordner(); status = "Lokale Suche des Ordners gelöscht" }
        catch { fehler = error.localizedDescription }
    }

    func speichereMaske() {
        guard let db, let o = gewaehlterOrdner else { return }
        do { try db.speichereSuchmaske(ordner: o, maske.werte); maskeGeaendert = false; status = "Suchmaske gespeichert"; ordner = try db.ordner() } catch { fehler = error.localizedDescription }
    }

    // MARK: eBay-Suche

    func kategorieName(_ k: String) -> String? { db?.kategorieAnzeige(k) }

    func suche() async {
        guard !maske.leer else { fehler = "Suchtext oder Verkäufer fehlt"; return }
        laeuft = true; fehler = nil; status = "Suche bei eBay …"
        defer { laeuft = false; apiHeute = db?.apiAufrufeHeute() ?? apiHeute }
        do {
            let (alle, h) = try await ebay.suche(maske, abgebrochen: { await MainActor.run { self.abbruch } }) { n, g in Task { @MainActor in self.status = "Suche bei eBay … \(n)/\(g)" } }
            hinweise = h; ausgeblendet = []
            // BayWotch Handbuch Kap. 9: Angebote ignorierter Verkäufer werden aus dem Suchergebnis herausgefiltert
            let ignoriert = (try? db?.ignorierteVerkaeufer()) ?? []
            let t = alle.filter { !ignoriert.contains($0.verkaeufer.lowercased()) }
            if t.count < alle.count { hinweise.append("\(alle.count - t.count) Treffer von ignorierten Verkäufern ausgeblendet (Artikel > Ignorierte Verkäufer verwalten).") }
            trefferDaten = Dictionary(t.map { ($0.nummer, $0) }, uniquingKeysWith: { a, _ in a })
            treffer = t.map { x in
                Zeile(nummer: x.nummer, titel: x.titel, ende: x.ende ?? "", gebotE4: x.gebotE4, sofortE4: x.sofortE4,
                      waehrungId: waehrungen.first { $0.value.code == x.waehrung }?.key ?? -1, gebote: x.gebote, beobachtet: false,
                      bildURL: x.bildURL, verkaeufer: x.verkaeufer, versandE4: x.versandE4, beendet: false, kaufoptionen: x.kaufoptionen,
                      gespeichertIn: nil, aktualisiert: nil, istTreffer: true, zustand: x.zustandCode)
            }
            for i in treffer.indices where trefferDaten[treffer[i].nummer]?.nurAbholung == true { treffer[i].x.versandCode = -3 }
            markiereTreffer()
            // BayWotch Handbuch Kap. 3.12 und 7.20: ignorierte Artikel tauchen im Suchergebnis nicht mehr auf
            let imIgnorieren = Set(((try? db?.gespeichert(treffer.map(\.nummer))) ?? [:]).filter { $0.value == Datenbank.ordnerIgnorieren }.keys)
            if !imIgnorieren.isEmpty { treffer.removeAll { imIgnorieren.contains($0.nummer) } }
            let schonGespeichert = treffer.filter { $0.gespeichertIn != nil }.count
            // Download Optionen wie BayWotch: nur ungespeicherte zeigen, Treffer automatisch speichern
            if maske.nurUngespeicherte { treffer = treffer.filter { $0.gespeichertIn == nil } }
            modus = .treffer; auswahl = []; listenStand &+= 1   // neue eBay-Suche: neu sortieren
            status = "Suche beendet: \(t.count) Treffer, davon \(schonGespeichert) schon gespeichert" + (maske.nurUngespeicherte ? " (ausgeblendet)" : "")
                + (imIgnorieren.isEmpty ? "" : ", \(imIgnorieren.count) ignorierte ausgeblendet")
            if maske.automatischSpeichern, treffer.contains(where: \.ungespeichert) { speichereAlle() }
            ereignisMitAbrufen("Suche", "Ordner \(ordnerNamen[gewaehlterOrdner ?? 0] ?? "\(gewaehlterOrdner ?? 0)"): \(treffer.count) Treffer für \"\(maske.suchtext)\"")
            letztesSuchergebnis = (treffer, trefferDaten, hinweise, ArtikelTabelle.anzeige(Datenbank.jetztText()))
            EingabeHistorie.merke("suchtext", maske.suchtext); EingabeHistorie.merke("verkaeufer", maske.verkaeufer.joined(separator: "|"))
        } catch { fehler = error.localizedDescription; status = "Suche abgebrochen" }
    }

    /// Treffer mit dem Stand der Datenbank abgleichen: gespeichert in welchem Ordner, Beobachten-Flag (Auge)
    func markiereTreffer() {
        guard let db, !treffer.isEmpty else { return }
        let nr = treffer.map(\.nummer)
        let g = (try? db.gespeichert(nr)) ?? [:]
        let b = (try? db.beobachtet(nr)) ?? []
        let namen = ordnerNamen
        for i in treffer.indices {
            treffer[i].gespeichertIn = g[treffer[i].nummer].flatMap { namen[$0] }
            treffer[i].beobachtet = b.contains(treffer[i].nummer)
        }
    }

    /// Ereignis mit angehängter Zahl der eBay-Abrufe seit dem letzten solchen Eintrag (Wunsch Nutzer 14.11.2026)
    func ereignisMitAbrufen(_ art: String, _ text: String) {
        let z = ebay.zaehlerAbholen()
        let zusatz = z.abrufe == 0 ? "" : " (\(z.abrufe) eBay-Abruf\(z.abrufe == 1 ? "" : "e"), " + (z.fehler == 0 ? "alle OK)" : "davon \(z.fehler) mit Fehler)")
        db?.ereignis(art, text + zusatz)
    }

    // MARK: Neue Artikel hinzufügen (BayWotch Handbuch Kap. 3.8 bis 3.11, 4.1.10)

    /// Gespeicherte eBay-Suchmaske des Ordners ausführen, neue Treffer im Ordner speichern (unabhängig von "Treffer automatisch
    /// speichern"), vorhandene laufende Artikel auffrischen, Treffer ignorierter Verkäufer herausfiltern. nil = Ordner ohne Suchmaske.
    func neueArtikelHinzufuegen(_ id: Int64) async throws -> (treffer: Int, neu: Int, aufgefrischt: Int, teilliste: String?)? {
        guard let db else { return nil }
        let m = Suchmaske(try db.suchmaske(ordner: id))
        guard !m.leer else { return nil }
        // Option "nur neu eingestellte Artikel einlesen" (Handbuch Kap. 12.5.2, Einstellungen): ab dem letzten Einlesen dieses Ordners.
        // Wie BayWotch nicht bei der reinen Verkäufersuche ("Die Verkäufersuche unterstützt diese Technik nicht").
        let nurVerkaeufer = m.suchtext.trimmingCharacters(in: .whitespaces).isEmpty && !m.verkaeufer.isEmpty
        let startAb: Date? = (UserDefaults.standard.bool(forKey: "neueArtikel.nurNeue") && !nurVerkaeufer)
            ? ordner.first { $0.id == id }?.letzterScan.flatMap { ArtikelTabelle.lesen.date(from: $0) } : nil
        // Korrektur 15.11.2026 (Prüfbericht Codex, Befund A): Zeitpunkt vor der Suche merken. Das Zeitfenster gilt nur als erledigt,
        // wenn eBay alle Treffer geliefert hat; bei einer Teilliste (Treffergrenze) bleibt der letzte Scan stehen, sonst würden die
        // nicht geladenen Angebote beim nächsten Lauf mit "nur neu eingestellte" dauerhaft übergangen.
        let beginn = Datenbank.jetzt
        let (alle, hinweise) = try await ebay.suche(m, startAb: startAb, abgebrochen: { await MainActor.run { self.abbruch } }) { n, g in Task { @MainActor in self.status = "Neue Artikel: \(self.ordnerNamen[id] ?? "") … \(n)/\(g)" } }
        let teilliste = hinweise.first { $0.hasPrefix("eBay meldet") }
        let ignoriert = try db.ignorierteVerkaeufer()
        let t = alle.filter { !ignoriert.contains($0.verkaeufer.lowercased()) }
        let vorhanden = try db.gespeichert(t.map(\.nummer))
        let neu = t.filter { vorhanden[$0.nummer] == nil }, alt = t.filter { vorhanden[$0.nummer] != nil }
        let quelle: Int64 = m.suchtext.trimmingCharacters(in: .whitespaces).isEmpty && !m.verkaeufer.isEmpty ? 2 : 1
        let r = try db.speichere(neu, inOrdner: id, beobachten: false, quelle: quelle)
        for x in alt { try db.auffrischen(x) }
        if teilliste == nil { try db.setzeLetzterScan(id, zeit: beginn) }
        else {
            ereignisMitAbrufen("Warnung", "Ordner \(ordnerNamen[id] ?? "\(id)"): nur Teilliste geladen (\(teilliste!)). Letztes Einlesen bleibt auf \(ordner.first { $0.id == id }?.letzterScan ?? "leer"), damit beim nächsten Lauf nichts übergangen wird. Max. Treffer in der Suchmaske erhöhen oder die Suche enger fassen.")
            status = "Achtung: Ordner \(ordnerNamen[id] ?? "") nur teilweise eingelesen (\(teilliste!)), siehe Ereignisprotokoll"
        }
        ereignisMitAbrufen("Neue Artikel", "Ordner \(ordnerNamen[id] ?? "\(id)"): \(t.count) Treffer, \(r.neu) neu gespeichert, \(alt.count) aufgefrischt"
                    + (alle.count > t.count ? ", \(alle.count - t.count) von ignorierten Verkäufern übergangen" : "")
                    + (startAb != nil ? ", nur neu eingestellte seit \(ordner.first { $0.id == id }?.letzterScan ?? "")" : "")
                    + (teilliste != nil ? ", Teilliste: letztes Einlesen nicht weitergesetzt" : ""))
        return (t.count, r.neu, alt.count, teilliste)
    }

    func neueArtikelImOrdner(_ id: Int64? = nil) async {
        guard let o = id ?? gewaehlterOrdner, !laeuft else { return }
        laeuft = true; abbruch = false; fehler = nil
        defer { laeuft = false; apiHeute = db?.apiAufrufeHeute() ?? apiHeute }
        do {
            if let r = try await neueArtikelHinzufuegen(o) {
                status = "Neue Artikel in \(ordnerNamen[o] ?? ""): \(r.treffer) Treffer, \(r.neu) neu gespeichert, \(r.aufgefrischt) aufgefrischt"
                    + (r.teilliste != nil ? ". Achtung: nur Teilliste (\(r.teilliste!)), letztes Einlesen nicht weitergesetzt; Max. Treffer erhöhen oder Suche enger fassen" : "")
            } else { status = "Ordner \(ordnerNamen[o] ?? "") hat keine gespeicherte eBay-Suchmaske" }
            neuLaden()
        } catch { fehler = error.localizedDescription; status = "Neue Artikel hinzufügen abgebrochen" }
    }

    /// "Neue Artikel in allen aktivierten Ordnern hinzufügen"; Reihenfolge wie BayWotch-Einstellung "Letztes Hinzufügen" (Bild 029)
    /// nurIn: nur diese Ordner (Aufgaben-Stapel mit Auswahl "aktueller Ordner", Handbuch Kap. 8)
    func neueArtikelAlleAktivierten(nurIn: Set<Int64>? = nil) async {
        guard let db, !laeuft else { return }
        let liste = ordner.filter { $0.aktiviert && !$0.istSystem && (nurIn?.contains($0.id) ?? true) }.sorted { ($0.letzterScan ?? "") < ($1.letzterScan ?? "") }
        guard !liste.isEmpty else { status = "Kein Ordner aktiviert"; return }
        laeuft = true; abbruch = false; fehler = nil
        defer { laeuft = false; apiHeute = db.apiAufrufeHeute() }
        var neu = 0, alt = 0, ohne = 0, fehlerZahl = 0, fertig = 0, teil: [String] = []
        for (i, o) in liste.enumerated() {
            if abbruch { break }
            status = "Neue Artikel: Ordner \(i + 1) von \(liste.count): \(o.name) …"
            do {
                if let r = try await neueArtikelHinzufuegen(o.id) { neu += r.neu; alt += r.aufgefrischt; if r.teilliste != nil { teil.append(o.name) } } else { ohne += 1 }
                fertig += 1
            } catch { fehlerZahl += 1; db.ereignis("Neue Artikel", "Ordner \(o.name): Fehler \(error.localizedDescription)") }
        }
        status = "Neue Artikel in \(fertig) von \(liste.count) aktivierten Ordnern: \(neu) neu gespeichert, \(alt) aufgefrischt"
            + (ohne > 0 ? ", \(ohne) ohne Suchmaske" : "") + (fehlerZahl > 0 ? ", \(fehlerZahl) Fehler" : "") + (abbruch ? " (angehalten; ein laufender Ordner wird ohne Speichern abgebrochen)" : "")
            + (teil.isEmpty ? "" : ". Achtung, nur Teilliste in: \(teil.joined(separator: ", ")) (letztes Einlesen nicht weitergesetzt, siehe Ereignisprotokoll)")
        db.ereignis("Neue Artikel", status)
        neuLaden()
    }

    func aktiviere(_ id: Int64?, _ an: Bool) {
        guard let db else { return }
        do { try db.setzeAktiviert(id.map { [$0] }, an); ordner = try db.ordner(); status = id == nil ? (an ? "Alle Ordner aktiviert" : "Alle Ordner deaktiviert") : "" }
        catch { fehler = error.localizedDescription }
    }

    // MARK: Aktionen auf der Auswahl

    func speichereAuswahl(nach ordnerId: Int64, beobachten: Bool = false) { speichere(nummern: Array(auswahl), nach: ordnerId, beobachten: beobachten) }
    /// Artikel auf einen Ordner im Ordnerbaum gezogen (Wunsch Nutzer 17.11.2026, wie BayWotch): gespeicherte Artikel werden verschoben
    /// und verschwinden aus der angezeigten Liste, Suchtreffer werden in diesem Ordner gespeichert. Rückgabe false = nichts abgelegt.
    @discardableResult func ablegen(auf ordnerId: Int64) -> Bool {
        let nr = ArtikelZiehen.nummern
        ArtikelZiehen.nummern = []
        guard !nr.isEmpty else { return false }
        if modus == .treffer, ordnerId == Datenbank.ordnerGeloescht { status = "Suchtreffer können nicht nach \"Gelöschte Objekte\" gezogen werden"; return false }
        if modus == .ordner, gewaehlterOrdner == ordnerId, !mitUnterordnern { status = "Artikel sind schon in \(ordnerNamen[ordnerId] ?? "diesem Ordner")"; return false }
        speichere(nummern: nr, nach: ordnerId, beobachten: false)
        return true
    }
    /// Nach einer Aktion auf markierten Artikeln (Ignorieren, Löschen, Verschieben, Speichern, Ziehen) den nächsten Artikel
    /// der angezeigten Liste markieren statt die Auswahl zu leeren (Wunsch Nutzer 20.11.2026, Bild 320).
    /// Nächster = erster nicht betroffener Artikel nach dem letzten betroffenen; am Listenende der vorherige.
    func naechsterNach(_ betroffen: Set<String>, reihe: [String]? = nil) -> String? {
        let r = reihe ?? angezeigteReihenfolge()
        guard let letzter = r.lastIndex(where: { betroffen.contains($0) }) else { return nil }
        if let n = r[(letzter + 1)...].first(where: { !betroffen.contains($0) }) { return n }
        return r[..<letzter].last(where: { !betroffen.contains($0) })
    }
    func markiereNaechsten(_ n: String?) {
        guard let n, aktuelleListe.contains(where: { $0.nummer == n }) else { auswahl = []; return }
        zuletztMarkiert = n; auswahl = [n]
    }

    func speichere(nummern nr: [String], nach ordnerId: Int64, beobachten: Bool) {
        guard let db else { return }
        let naechster = naechsterNach(Set(nr))
        do {
            if modus == .treffer {
                let t = nr.compactMap { trefferDaten[$0] }
                let r = try db.speichere(t, inOrdner: ordnerId, beobachten: beobachten)
                uebernimmDetails(nr)
                status = "\(r.neu) Artikel gespeichert, \(r.verschoben) verschoben → \(ordnerNamen[ordnerId] ?? "")"
            } else {
                let n = try db.verschiebe(nr, nach: ordnerId)
                if beobachten { try db.setzeBeobachten(nr, true) }
                status = "\(n) Artikel → \(ordnerNamen[ordnerId] ?? "")"
            }
            neuLaden(); markiereNaechsten(naechster)
        } catch { fehler = error.localizedDescription }
    }
    /// BayWotch "Alle speichern" (Strg+Umschalt+S, Bild 014): alle noch nicht gespeicherten Treffer in den aktuellen Ordner.
    func speichereAlle() {
        guard let db, modus == .treffer, let o = gewaehlterOrdner else { return }
        let t = treffer.filter(\.ungespeichert).compactMap { trefferDaten[$0.nummer] }
        do {
            let r = try db.speichere(t, inOrdner: o, beobachten: false)
            uebernimmDetails(t.map(\.nummer))
            status = "Alle speichern: \(r.neu) Artikel gespeichert → \(ordnerNamen[o] ?? "")"
            auswahl = []; neuLaden()
        } catch { fehler = error.localizedDescription }
    }
    /// BayWotch Kap. 3.12: ignorierte Artikel kommen in den Ordner "Ignorieren" und verschwinden sofort aus dem Suchergebnis
    /// bzw. aus der Liste der lokalen Treffer (Fehler gemeldet vom Nutzer 14.11.2026: Liste blieb unverändert)
    /// Schon geladene volle Daten (Beschreibung, Merkmale, Bilder) beim Speichern von Suchtreffern gleich mit in die Datenbank übernehmen
    func uebernimmDetails(_ nummern: [String]) {
        guard let db else { return }
        for n in nummern { if let d = trefferDetails[n] { try? db.abgleich(d); trefferDetails[n] = nil } }
    }
    func ignoriereAuswahl() {
        let nr = Set(auswahl)
        guard !nr.isEmpty else { return }
        let vorher = fehler
        speichereAuswahl(nach: Datenbank.ordnerIgnorieren)
        guard fehler == vorher else { return }
        treffer.removeAll { nr.contains($0.nummer) }
        lokal.removeAll { nr.contains($0.nummer) }
        status = "\(nr.count) Artikel ignoriert (Ordner \"Ignorieren\") und aus der Liste genommen"
    }
    func loescheAuswahl() {
        guard modus != .treffer else { return }
        speichereAuswahl(nach: Datenbank.ordnerGeloescht)
    }
    /// BayWotch Kap. 7.11: Beobachten kehrt das Flag der markierten Artikel um (Auge). Ein noch nicht gespeicherter Treffer wird dabei
    /// im gewählten Ordner gespeichert; schon gespeicherte Treffer bleiben in ihrem Ordner (vorher fälschlich in den aktuellen verschoben).
    func beobachteAuswahl() {
        guard let db else { return }
        if modus == .treffer {
            let markiert = treffer.filter { auswahl.contains($0.nummer) }
            let an = !markiert.allSatisfy(\.beobachtet)
            let neu = markiert.filter(\.ungespeichert), alt = markiert.filter { !$0.ungespeichert }.map(\.nummer)
            if an, !neu.isEmpty, gewaehlterOrdner == nil { fehler = "Zum Beobachten werden neue Treffer gespeichert. Bitte zuerst links einen Ordner wählen."; return }
            do {
                var gespeichert = 0
                if an, let o = gewaehlterOrdner, !neu.isEmpty {
                    gespeichert = try db.speichere(neu.compactMap { trefferDaten[$0.nummer] }, inOrdner: o, beobachten: true).neu
                    uebernimmDetails(neu.map(\.nummer))
                }
                if !alt.isEmpty { try db.setzeBeobachten(alt, an) }
                neuLaden()
                status = (an ? "Beobachten gesetzt bei \(markiert.count) Artikeln" : "Beobachten entfernt bei \(markiert.count) Artikeln")
                    + (gespeichert > 0 ? ", \(gespeichert) dafür in \"\(ordnerNamen[gewaehlterOrdner ?? 0] ?? "")\" gespeichert" : "")
            } catch { fehler = error.localizedDescription }
            return
        }
        let nr = Array(auswahl)
        let an = !(aktuelleListe.filter { nr.contains($0.nummer) }.allSatisfy(\.beobachtet))
        do { try db.setzeBeobachten(nr, an); neuLaden(); status = an ? "Beobachten gesetzt" : "Beobachten entfernt" } catch { fehler = error.localizedDescription }
    }
    /// Notiz bearbeiten; nur für gespeicherte Artikel (Suchtreffer ohne Speicherung haben keinen Datensatz)
    func bearbeiteNotiz(_ nummer: String) {
        guard let a = aktuelleListe.first(where: { $0.nummer == nummer }) else { return }
        if a.istTreffer && a.gespeichertIn == nil { status = "Notiz geht nur bei gespeicherten Artikeln. Bitte den Treffer zuerst speichern."; return }
        notizArtikel = NotizAuftrag(nummer: nummer, titel: a.titel, text: a.notiz ?? "")
    }
    func speichereNotiz(_ nummer: String, _ text: String) {
        guard let db else { return }
        do {
            try db.setzeNotiz(nummer, text)
            aktualisiereZeilen([nummer])
            if let i = lokal.firstIndex(where: { $0.nummer == nummer }) { lokal[i].notiz = text.isEmpty ? nil : text }
            status = text.isEmpty ? "Notiz gelöscht" : "Notiz gespeichert"
        } catch { fehler = error.localizedDescription }
    }

    func oeffneBeiEbay() {
        for n in auswahl.prefix(10) {
            let u = trefferDaten[n]?.webURL ?? "https://www.ebay.de/itm/\(n)"
            if let url = URL(string: u) { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: Lokale Suche und Nummern Suche

    func unterordner(_ id: Int64) -> [Int64] {
        var alle = [id], i = 0
        while i < alle.count { let p = alle[i]; alle += ordner.filter { $0.ueberordnerId == p && $0.id != p }.map(\.id); i += 1 }
        return alle
    }

    func sucheLokal() {
        guard let db else { return }
        let k = lokaleKriterien
        EingabeHistorie.merke("suchtext", k.suchtext); EingabeHistorie.merke("verkaeufer", k.verkaeufer)
        var ids: [Int64]? = nil
        if k.nurAktuellerOrdner, let o = gewaehlterOrdner { ids = k.inklUnterordner ? unterordner(o) : [o] }
        // Ergänzt 14.11.2026: "Nur in angezeigter Artikelliste" und "Nur in Ordner …"
        let nummern: [String]? = k.nurAngezeigt ? aktuelleListe.map(\.nummer) : nil
        let nurOrdnerIds: [Int64]? = k.nurOrdner > 0 ? (k.nurOrdnerInkl ? unterordner(k.nurOrdner) : [k.nurOrdner]) : nil
        do {
            let r = try db.lokaleSuche(k, ordnerIds: ids, ordnerNamen: ordnerNamen, nurNummern: nummern, nurOrdnerIds: nurOrdnerIds)
            lokal = r.zeilen; letzteLokaleSuche = (k, ids, nummern, nurOrdnerIds); modus = .lokal; auswahl = []; ausgeblendet = []; listenStand &+= 1
            status = "Lokale Suche: \(r.zeilen.count) Artikel" + (r.begrenzt ? " (auf 5.000 begrenzt)" : "")
        } catch { fehler = error.localizedDescription }
    }

    /// "Text laden" wie BayWotch: Datei wählen und Inhalt an das Eingabefeld der Nummern Suche anhängen (UTF-8, sonst Windows-1252).
    func ladeNummernText() {
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        p.message = "Datei mit Artikelnummern oder gespeicherte eBay-Seite wählen"
        guard p.runModal() == .OK, let url = p.url, let d = try? Data(contentsOf: url) else { return }
        let text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? ""
        nummernText += (nummernText.isEmpty ? "" : "\n") + text
        status = "Text geladen: \(url.lastPathComponent), \(NummernSuche.nummern(text).count) Artikelnummern erkannt"
    }

    func sucheNummernLokal() {
        guard let db else { return }
        let n = NummernSuche.nummern(nummernText)
        do {
            lokal = try db.artikel(nummern: n, ordnerNamen: ordnerNamen)
            letzteLokaleSuche = nil; modus = .lokal; auswahl = []; listenStand &+= 1
            status = "Nummern Suche lokal: \(n.count) Nummern erfasst, \(lokal.count) gespeichert gefunden"
        } catch { fehler = error.localizedDescription }
    }

    func sucheNummernEbay() async {
        guard let db else { return }
        var n = NummernSuche.nummern(nummernText)
        guard !n.isEmpty else { fehler = "Keine Artikelnummer erkannt (10 bis 19 Ziffern)"; return }
        let g = (try? db.gespeichert(n)) ?? [:]
        if nummernUebergehen { n = n.filter { g[$0] == nil } }
        laeuft = true; defer { laeuft = false; apiHeute = db.apiAufrufeHeute() }
        var t: [Treffer] = [], fehlt = 0, i = 0
        for nr in n {
            i += 1; status = "Nummern Suche bei eBay … \(i)/\(n.count)"
            do { if let d = try await ebay.artikel(nr) { t.append(d.treffer) } else { fehlt += 1 } } catch { fehlt += 1 }
        }
        trefferDaten = Dictionary(t.map { ($0.nummer, $0) }, uniquingKeysWith: { a, _ in a })
        treffer = t.map { x in
            Zeile(nummer: x.nummer, titel: x.titel, ende: x.ende ?? "", gebotE4: x.gebotE4, sofortE4: x.sofortE4,
                  waehrungId: waehrungen.first { $0.value.code == x.waehrung }?.key ?? -1, gebote: x.gebote, beobachtet: false,
                  bildURL: x.bildURL, verkaeufer: x.verkaeufer, versandE4: x.versandE4, beendet: x.beendet, kaufoptionen: x.kaufoptionen,
                  gespeichertIn: nil, aktualisiert: nil, istTreffer: true, zustand: x.zustandCode,
                  // Statussymbol bei beendeten Artikeln wie in der Artikelliste: verkauft = verkaufte Menge > 0 oder (Auktion) Gebote > 0.
                  // Vorher fehlte das, jeder beendete Artikel der Nummern Suche zeigte den gelben Smiley (Fehler gemeldet 19.12.2026, Artikel <Artikelnummer>).
                  verkauft: x.beendet && ((x.verkauft ?? 0) > 0 || (x.kaufoptionen.contains("AUCTION") && x.gebote > 0)))
        }
        for i in treffer.indices where trefferDaten[treffer[i].nummer]?.nurAbholung == true { treffer[i].x.versandCode = -3 }
        // Schon gespeicherte, beendete Artikel: Status zusätzlich aus der Datenbank (Gebote oder verkaufte Menge),
        // falls eBay nach dem Ende weniger liefert (19.12.2026, Artikel <Artikelnummer>)
        let beendetGespeichert = treffer.filter { $0.beendet && !$0.verkauft && g[$0.nummer] != nil }.compactMap { Int64($0.nummer) }
        if !beendetGespeichert.isEmpty {
            var verkaufteNr = Set<String>()
            _ = try? db.abfrage("SELECT article_no FROM artikel WHERE article_no IN (" + beendetGespeichert.map { _ in "?" }.joined(separator: ",") + ") AND (COALESCE(quant_sold,0)>0 OR COALESCE(bid_count,0)>0)",
                                beendetGespeichert.map { Datenbank.Wert.int($0) }) { st in if let z = Datenbank.zahl(st, 0) { verkaufteNr.insert(String(z)) } }
            for i in treffer.indices where verkaufteNr.contains(treffer[i].nummer) { treffer[i].verkauft = true }
        }
        // Handbuch Kap. 9: bei der Nummern Suche werden Artikel ignorierter Verkäufer gelistet, aber in den Ordner "Ignorieren" verschoben
        let ignoriert = (try? db.ignorierteVerkaeufer()) ?? []
        let zuIgnorieren = t.filter { ignoriert.contains($0.verkaeufer.lowercased()) && g[$0.nummer] != Datenbank.ordnerIgnorieren }
        if !zuIgnorieren.isEmpty, (try? db.speichere(zuIgnorieren, inOrdner: Datenbank.ordnerIgnorieren, beobachten: false, quelle: 3)) != nil {
            db.ereignis("Verkäufer", "Nummern Suche: \(zuIgnorieren.count) Artikel ignorierter Verkäufer nach \"Ignorieren\": \(zuIgnorieren.map(\.nummer).joined(separator: ", "))")
            hinweise = ["\(zuIgnorieren.count) Artikel von ignorierten Verkäufern in den Ordner \"Ignorieren\" gelegt"]
        }
        markiereTreffer(); modus = .treffer; auswahl = []; ausgeblendet = []; listenStand &+= 1
        if nummernAutoSpeichern, let o = gewaehlterOrdner {
            let neu = t.filter { g[$0.nummer] == nil }
            do { let r = try db.speichere(neu, inOrdner: o, beobachten: false); neuLaden(); status = "Nummern Suche: \(t.count) gefunden, \(r.neu) automatisch gespeichert, \(fehlt) nicht abrufbar"; return }
            catch { fehler = error.localizedDescription }
        }
        status = "Nummern Suche bei eBay: \(t.count) gefunden, \(fehlt) nicht abrufbar"
        ereignisMitAbrufen("Suche", "Nummern Suche: \(n.count) Nummern, \(t.count) gefunden, \(fehlt) nicht abrufbar")
    }

    /// Wöchentliche Prüfung: ein Abruf der Versionsnummer; nur bei neuer Version wird der Baum geladen (2 weitere Abrufe)
    /// und danach geprüft, ob gespeicherte Suchmasken eine gestrichene Kategorie benutzen. erzwingen = Knopf in den Einstellungen.
    func pruefeKategorien(erzwingen: Bool = false) async {
        guard let db else { return }
        let ud = UserDefaults.standard
        if !erzwingen {
            guard ud.bool(forKey: "kategorien.pruefen") else { return }
            if let l = ud.object(forKey: "kategorien.letztePruefung") as? Date, Date().timeIntervalSince(l) < 7 * 86400 { return }
        }
        kategorieStatus = "Kategoriebaum wird geprüft…"
        do {
            let neu = try await ebay.kategorieVersion(markt: "EBAY_DE")
            let alt = db.kategorieVersion(seite: 77)
            ud.set(Date(), forKey: "kategorien.letztePruefung")
            if neu == alt {
                kategorieStatus = "Kategoriebaum aktuell (Version \(neu))"
                ereignisMitAbrufen("Kategorien", "Kategoriebaum EBAY_DE geprüft: Version \(neu) unverändert")
            } else {
                kategorieStatus = "Neue Version \(neu), Kategoriebaum wird geladen…"
                let (v, l) = try await ebay.kategorieBaum(markt: "EBAY_DE")
                try db.ersetzeKategorien(seite: 77, version: v, wurzelName: "Alle (eBay Deutschland)", knoten: l)
                kategorieStatus = "Kategoriebaum aktualisiert: Version \(alt ?? "?") auf \(v), \(EUR.n(l.count)) Kategorien"
                ereignisMitAbrufen("Kategorien", kategorieStatus)
                status = kategorieStatus
            }
            if erzwingen || neu != alt { pruefeKategorieMasken(meldenWennOk: erzwingen) }
        } catch {
            kategorieStatus = "Prüfung fehlgeschlagen: \(error.localizedDescription)"
            db.ereignis("Kategorien", kategorieStatus)
        }
    }

    /// Meldet Ordner, deren gespeicherte Suchmaske eine Kategorie benutzt, die im Kategoriebaum fehlt
    func pruefeKategorieMasken(meldenWennOk: Bool = false) {
        guard let db, let f = try? db.kategorieMaskenFehler() else { return }
        let namen = ordnerNamen
        let zeilen = f.compactMap { o, k, art in namen[o].map { "Ordner \"\($0)\" (\(art)): Kategorie \(k)" } }
        if zeilen.isEmpty {
            db.ereignis("Kategorien", "Suchmasken geprüft: alle Kategorien vorhanden")
            if meldenWennOk { kategorieWarnung = "Alle Kategorien in den gespeicherten Suchmasken gibt es bei eBay noch." }
        } else {
            db.ereignis("Kategorien", "Suchmasken mit fehlender Kategorie: " + zeilen.joined(separator: "; "))
            kategorieWarnung = "Diese gespeicherten Suchmasken benutzen eine Kategorie, die es bei eBay nicht mehr gibt. Bitte im Ordner die Kategorie neu wählen und die Suchmaske speichern.\n\n" + zeilen.joined(separator: "\n")
        }
    }

    func starteStatistik() {
        guard let db else { return }
        var ids: [Int64]? = nil, nr: [String]? = nil
        let o = gewaehlterOrdner
        switch statAuswahl {
        case .ordner: ids = o.map { [$0] } ?? []
        case .ordnerUnter: ids = o.map { unterordner($0) } ?? []
        case .liste: nr = aktuelleListe.filter { !$0.istTreffer }.map(\.nummer)
        case .markiert: nr = Array(auswahl)
        case .lokal: nr = lokal.map(\.nummer)
        case .preisgruppe: if statGruppeId == 0 { status = "Bitte eine Preisgruppe wählen"; return }
        case .alle: break
        }
        do {
            let l = try db.statistikArtikel(ordnerIds: ids, nummern: nr, nurBeendete: statNurBeendete, nurErfolgreiche: statNurErfolgreiche,
                                            ohneGeloeschteIgnorierte: statOhneGeloeschte, transaktionen: statOptionen.transaktionen,
                                            gruppeId: statAuswahl == .preisgruppe ? statGruppeId : nil)
            let gruppen = (try? db.statGruppen()) ?? [:]
            let einzel = statAuswahl == .preisgruppe ? gruppen[statGruppeId] : nil
            let titel = statAuswahl.rawValue + (statAuswahl == .ordner || statAuswahl == .ordnerUnter ? " \"\(aktuellerOrdner?.name ?? "")\"" : "")
                + (einzel.map { " \"\($0.name)\"" } ?? "")
                + (statOptionen.zeitraum == .alle ? "" : ", Zeitraum " + statOptionen.zeitraum.rawValue)
            var e = StatistikErgebnis.rechne(l, ordnerNamen: ordnerNamen, titel: titel, optionen: statOptionen, gruppen: gruppen, einzelGruppe: einzel)
            e.titel += " (\(e.anzahl) Artikel)"
            statErgebnis = e
            status = "Statistik abgeschlossen: \(e.anzahl) Artikel"
        } catch { fehler = error.localizedDescription }
    }

    func aufraeumen(_ o: AufraeumOptionen, beimBeenden: Bool = false) {
        guard let db else { return }
        do {
            let jetzt = Datenbank.jetztText()
            let nummern = try db.aufraeumBildNummern(o, jetzt: jetzt)
            var teile = try db.aufraeumen(o, jetzt: jetzt)
            let (weg, bleiben) = bilder.entferne(nummern)
            teile.append("\(weg) Bilder aus dem Bilderordner in den Papierkorb")
            if bleiben > 0 { teile.append("\(bleiben) Bilder in pics nicht angetastet") }
            if o.verwaisteBilder {   // 28.11.2026: Bilder ohne Artikel im eigenen Bilderordner
                let verwaist = bilder.verwaisteDateien(artikel: try db.alleArtikelnummern())
                let gesamt = ((try? FileManager.default.contentsOfDirectory(atPath: bilder.zusatz.path)) ?? []).count
                if Bilder.verwaistZuViele(verwaist.count, gesamt: gesamt) {
                    teile.append("verwaiste Bilder nicht gelöscht: \(verwaist.count) von \(gesamt) wären zu viele (Schutz, bitte Datenbank und Bilderordner prüfen)")
                } else {
                    teile.append("\(bilder.entferneDateien(verwaist)) verwaiste Bilder in den Papierkorb")
                }
            }
            let text = teile.joined(separator: ", ")
            db.ereignis(beimBeenden ? "Aufräumen beim Beenden" : "Aufräumen", text)
            if beimBeenden { return }
            status = "Aufräumen: " + text; neuLaden(); if let g = gewaehlterOrdner { waehle(g, abgleich: false) }
        } catch {
            if beimBeenden { db.ereignis("Aufräumen beim Beenden", "Fehler: " + error.localizedDescription) } else { fehler = error.localizedDescription }
        }
    }

    // MARK: Abgleich

    /// Gleicht Artikel mit eBay ab. Automatisch (beim Öffnen eines Ordners): nur laufende, höchstens 100, nicht in den letzten
    /// 30 Minuten aktualisiert. Von Hand: markierte Artikel bzw. die ganze Liste; ein laufender automatischer Abgleich wird dafür
    /// abgebrochen, damit "Abgleichen" sofort geht (Hinweis Nutzer 08.11.2026: Schaltfläche war lange grau).
    /// Abrufe laufen parallel (6 gleichzeitig; BayWotch nutzt bis zu 20 Übertragungskanäle, Optionen Internet, Bild 033).
    /// vorgabe: feste Liste (überfällige, unvollständige, Aufgaben-Stapel); beendeteZulassen: auch beendete Artikel abgleichen
    /// (unvollständige, Handbuch Kap. 12.5.1); bestaetigt: Rückfrage bei mehr als 500 Artikeln schon beantwortet.
    func gleicheAb(nurLaufende: Bool, automatisch: Bool, nurMarkierte: Bool = false, vorgabe: [Zeile]? = nil,
                   beendeteZulassen: Bool = false, bestaetigt: Bool = false, titel: String = "Abgleich") async {
        guard let db else { return }
        if laeuft {
            if automatisch || !abgleichAutomatisch { return }
            abbruch = true
            while laeuft { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let grenze = f.string(from: Date().addingTimeInterval(-1800))
        // Suchtreffer (Wunsch Nutzer 14.11.2026): gespeicherte werden in der Datenbank aufgefrischt, nicht gespeicherte nur für die Anzeige geladen
        let quelle = (modus == .lokal && !automatisch) ? lokal : ((modus == .treffer && !automatisch) ? treffer : artikel)
        var liste = vorgabe ?? ((nurMarkierte && !automatisch) ? quelle.filter { auswahl.contains($0.nummer) } : quelle)
        // Wie BayWotch: alle nicht beendeten Artikel, auch wenn das gespeicherte Ende schon vorbei ist (dann wird es beim Abgleich weitergeschoben).
        if nurLaufende { liste = liste.filter { !$0.beendet } }
        // Wie BayWotch (Aussage Nutzer 14.11.2026): beendete Artikel werden nicht mehr abgeglichen, verkaufte (grüner Haken)
        // und nicht verkaufte (gelber Smiley). Ihre Daten ändern sich nicht mehr, und eBay liefert beendete Artikel nur begrenzt
        // (Live-Test 14.11.2026: Ende vor 6 Wochen noch abrufbar, Ende vor 3,5 Monaten und älter HTTP 404).
        let gruen = beendeteZulassen ? 0 : liste.filter { $0.beendet && $0.verkauft }.count
        let gelb = beendeteZulassen ? 0 : liste.filter { $0.beendet && !$0.verkauft }.count
        let uebersprungen = gruen + gelb
        if !beendeteZulassen { liste = liste.filter { !$0.beendet } }
        let hinweisGruen = uebersprungen > 0 ? "; beendet übersprungen: \(gruen) verkauft, \(gelb) nicht verkauft" : ""
        if automatisch { liste = liste.filter { ($0.aktualisiert ?? "") < grenze } }
        // Zuerst die überfälligen und die bald endenden Artikel (vorher in Listenreihenfolge, dann fielen
        // überfällige Artikel bei mehr als 100 Kandidaten heraus; gefunden 08.11.2026 in 00 Laufend).
        liste.sort { ($0.ende.isEmpty ? "9999" : $0.ende) < ($1.ende.isEmpty ? "9999" : $1.ende) }
        if liste.isEmpty { if !automatisch { status = "\(titel): nichts zu tun\(hinweisGruen)" }; return }
        // Automatischer Abgleich beim Öffnen höchstens 100. Von Hand keine Obergrenze mehr (Prüfbericht Codex: Fortsetzung über 500 fehlte),
        // ab 500 Artikeln aber erst nach Rückfrage, weil jeder Artikel ein eBay-Abruf ist. Stop hält jederzeit an.
        if automatisch, liste.count > 100 { db.ereignis("Info", "Automatischer Abgleich auf 100 von \(liste.count) Artikeln begrenzt"); liste = Array(liste.prefix(100)) }
        if !automatisch, !bestaetigt, liste.count > 500 {
            let l = liste
            grosserAbgleich = GrosserAbgleich(anzahl: l.count, titel: titel) { [weak self] in
                Task { await self?.gleicheAb(nurLaufende: false, automatisch: false, vorgabe: l, beendeteZulassen: true, bestaetigt: true, titel: titel) }
            }
            return
        }
        let ignoriert = (try? db.ignorierteVerkaeufer()) ?? []
        var zuIgnorieren = 0
        laeuft = true; abgleichAutomatisch = automatisch; abbruch = false
        defer { laeuft = false; abgleichAutomatisch = false; abbruch = false; inArbeit = []; apiHeute = db.apiAufrufeHeute() }
        var ok = 0, weg = 0, fehl = 0, beendet = 0, fertig = 0, angenommen = 0, geschoben = 0
        let start = Date()
        let client = ebay
        // Ergebnis je Artikel: Daten, nil (404) oder Fehlertext
        enum Antwort { case daten(ArtikelDaten), weg, fehler(String) }
        var rest = liste[...]
        while !rest.isEmpty && !abbruch {
            let paket = Array(rest.prefix(6)); rest = rest.dropFirst(6)
            inArbeit = Set(paket.map(\.nummer))
            let antworten: [(Zeile, Antwort)] = await withTaskGroup(of: (Zeile, Antwort).self) { g in
                for z in paket {
                    g.addTask {
                        do { if let d = try await client.artikel(z.nummer) { return (z, .daten(d)) } else { return (z, .weg) } }
                        catch { return (z, .fehler(error.localizedDescription)) }
                    }
                }
                var r: [(Zeile, Antwort)] = []
                for await x in g { r.append(x) }
                return r
            }
            for (z, a) in antworten {
                switch a {
                case .daten(let d) where z.ungespeichert:
                    trefferDetails[z.nummer] = d; ok += 1
                case .daten(let d):
                    do {
                        try db.abgleich(d); ok += 1; if d.treffer.beendet && !z.beendet { beendet += 1 }
                        // Handbuch Kap. 9: Artikel ignorierter Verkäufer werden beim Abgleich in den Ordner "Ignorieren" verschoben
                        if ignoriert.contains(d.treffer.verkaeufer.lowercased()), z.gespeichertIn != ordnerNamen[Datenbank.ordnerIgnorieren] {
                            _ = try db.verschiebe([z.nummer], nach: Datenbank.ordnerIgnorieren); zuIgnorieren += 1
                        }
                    }
                    catch { fehl += 1; db.ereignis("Fehler", "\(z.nummer): \(error.localizedDescription)") }
                case .weg:
                    weg += 1
                    // Ergänzt 14.11.2026 (Wunsch Nutzer): eBay liefert den Artikel nicht (HTTP 404). Laut eBay-Dokumentation (Trading API GetItem)
                    // gibt es nach 90 Tagen ab Ende keine Artikeldaten mehr; Live-Test 14.11.2026: Ende vor 6 Wochen geliefert, vor 3,5 Monaten 404.
                    // Ende mehr als 90 Tage vorbei: als beendet annehmen (grün oder gelb nach den letzten bekannten Daten), dann nicht mehr abfragen.
                    // Festpreis, Ende weniger als 31 Tage vorbei (eine verpasste Monatsverlängerung, z. B. Verkäufer im Urlaub): Ende monatlich ab Start
                    // weiterschieben (eBay-Regel). Höchstens dreimal ohne Antwort von eBay (etwa 90 Tage), danach als beendet annehmen.
                    // Ende 31 bis 90 Tage vorbei: unklar, nur Abgleichzeit setzen (Korrektur 14.11.2026 nach Test mit <Artikelnummer>).
                    // Ergänzt 28.11.2026 (Wunsch Nutzer, Fall <Artikelnummer>): Festpreis und Ende mehr als 31 Tage vorbei: sofort als beendet annehmen,
                    // nicht bis Tag 90 warten. Auktionen bleiben bei der bisherigen Regel.
                    let endeDatum = ArtikelTabelle.lesen.date(from: z.ende)
                    let schonGeschoben = db.endeOhneEbayGeschoben(z.nummer)
                    if EbayClient.nichtAbrufbarBeendet(ende: endeDatum, kaufoptionen: z.kaufoptionen, schonGeschoben: schonGeschoben) {
                        try? db.alsBeendetAngenommen(z.nummer); angenommen += 1
                        db.ereignis("Info", "Artikel bei eBay nicht abrufbar (HTTP 404), Ende \(z.ende) über 90 Tage vorbei, Festpreis über 31 Tage vorbei oder dreimal ohne eBay weitergeschoben (\(schonGeschoben)): als beendet angenommen, nicht von eBay bestätigt: \(z.nummer) (\(z.titel.prefix(60)))")
                    } else if let e = endeDatum, e < Date(), e > Date().addingTimeInterval(-31 * 86400),
                              let neu = EbayClient.festpreisEnde(start: z.start, optionen: z.kaufoptionen.split(separator: ",").map(String.init)) {
                        try? db.schiebeEnde(z.nummer, neu); geschoben += 1
                        db.ereignis("Info", "Artikel bei eBay nicht abrufbar (HTTP 404, z. B. Verkäufer abwesend), Festpreis: Ende von \(z.ende) auf \(neu) weitergeschoben, nicht von eBay bestätigt: \(z.nummer) (\(z.titel.prefix(60)))")
                    } else {
                        try? db.nurZeitstempel(z.nummer)
                        db.ereignis("Info", "Artikel bei eBay nicht abrufbar (HTTP 404, z. B. Verkäufer abwesend), nur Abgleichzeit gesetzt wie BayWotch: \(z.nummer) (\(z.titel.prefix(60)))")
                    }
                case .fehler(let t):
                    fehl += 1; db.ereignis("Fehler", "\(z.nummer): \(t)")
                }
            }
            aktualisiereZeilen(paket.map(\.nummer))
            fertig += paket.count
            status = "\(titel == "Abgleich" ? "Aktualisiere Auktionen" : titel) … \(fertig)/\(liste.count)"
        }
        neuLaden()
        let dauer = String(format: "%.0f", Date().timeIntervalSince(start))
        defer { ereignisMitAbrufen("Abgleich", status) }
        status = (abbruch && fertig < liste.count ? "\(titel) abgebrochen nach \(fertig) von \(liste.count): " : "\(titel) (\(dauer) s): ") + "\(ok) aktualisiert, davon \(beendet) beendet; \(weg) nicht abrufbar\(angenommen + geschoben > 0 ? " (davon \(angenommen) als beendet angenommen, \(geschoben) Ende weitergeschoben)" : ""); \(fehl) Fehler\(hinweisGruen)" + (zuIgnorieren > 0 ? "; \(zuIgnorieren) von ignorierten Verkäufern nach \"Ignorieren\" verschoben" : "")
    }

    func stoppe() { abbruch = true; stapelAbbruch = true }
}

@main
struct AuktionsarchivApp: App {
    @StateObject private var zustand = AppZustand()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    init() {
        // Hinweise beim Darüberfahren schneller zeigen (Wunsch Nutzer 14.11.2026): Verzögerung 300 ms statt macOS-Standard.
        // NSInitialToolTipDelay ist eine AppKit-Einstellung in Millisekunden (nicht offiziell dokumentiert); per defaults änderbar.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 300])
        NSApplication.shared.setActivationPolicy(.regular)
    }
    var body: some Scene {
        WindowGroup("LotScout") {
            // Mindestbreite 1440 statt 1300 (04.12.2026, Erstinstallation auf dem M2, Bilder 410 und 411): bei 1300 Punkten war der
            // Inhalt links (Ordnernamen) und rechts ("Suche bei eBay") abgeschnitten. Neues Fenster startet mit 1500 x 900.
            HauptAnsicht().environmentObject(zustand).frame(minWidth: 1440, minHeight: 760)
                .onAppear { delegate.zustand = zustand; NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 1500, height: 900)
        .commands {
            // Menüleiste neu geordnet (Prüfung aller Menüpunkte 18.11.2026, Freigabe Nutzer): Ordner, Artikel, Abgleich, Suche, Datenbank.
            // Die BayWotch-Menüs "Alle Ordner", "Alle Artikel" und "Extras" sind aufgelöst (Bilder 308 bis 312, Projekt_Tracking).
            // Kein zweites Hauptfenster: "Neues Fenster" (cmd-N) entfernt, cmd-N bleibt "Neuer Unterordner".
            CommandGroup(replacing: .newItem) { }
            CommandMenu("Ordner") {
                Button("Öffnen") { if let o = zustand.gewaehlterOrdner { zustand.waehle(o, mitUnterordnern: false) } }.disabled(zustand.gewaehlterOrdner == nil)
                Button("Öffnen inklusive Unterordner") { if let o = zustand.gewaehlterOrdner { zustand.waehle(o, mitUnterordnern: true) } }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(zustand.gewaehlterOrdner == nil)
                Divider()
                Button("Neuer Ordner …") { zustand.ordnerDialog = .neu(nil) }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Neuer Unterordner …") { zustand.ordnerDialog = .neu(zustand.gewaehlterOrdner) }.keyboardShortcut("n").disabled(zustand.gewaehlterOrdner == nil)
                Button("Umbenennen …") { if let o = zustand.gewaehltesOrdnerObjekt { zustand.ordnerDialog = .umbenennen(o) } }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Button("Klonen") { if let o = zustand.gewaehlterOrdner { zustand.klone(o) } }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Button("Verschieben …") { zustand.ordnerVerschieben = zustand.gewaehltesOrdnerObjekt }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Button("Löschen …") { zustand.ordnerLoeschen = zustand.gewaehltesOrdnerObjekt }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Button("Eigenschaften …") { zustand.ordnerEigenschaften = zustand.gewaehltesOrdnerObjekt }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Divider()
                Button((zustand.gewaehltesOrdnerObjekt?.aktiviert ?? false) ? "Deaktivieren" : "Aktivieren") {
                    if let o = zustand.gewaehltesOrdnerObjekt { zustand.aktiviere(o.id, !o.aktiviert) }
                }.disabled(zustand.gewaehltesOrdnerObjekt?.istSystem ?? true)
                Button("Neue Artikel hinzufügen") { Task { await zustand.neueArtikelImOrdner() } }
                    .keyboardShortcut("u", modifiers: [.command]).disabled(zustand.laeuft || !(zustand.gewaehltesOrdnerObjekt?.hatSuche ?? false))
                Button("Gespeicherte Suche im Browser öffnen") { zustand.gespeicherteSucheImBrowser() }.disabled(!(zustand.gewaehltesOrdnerObjekt?.hatSuche ?? false))
                Divider()
                // Abschnitt "Alle Ordner" (früher eigenes Menü wie BayWotch Bild 018)
                Section("Alle Ordner") {
                    Button("Neue Artikel in allen aktivierten Ordnern hinzufügen") { Task { await zustand.neueArtikelAlleAktivierten() } }
                        .keyboardShortcut("u", modifiers: [.command, .shift]).disabled(zustand.laeuft)
                    Button("Alle Ordner aktivieren") { zustand.aktiviere(nil, true) }
                    Button("Alle Ordner deaktivieren") { zustand.aktiviere(nil, false) }
                    Button("Ordnerzahlen aktualisieren") { zustand.ordnerzahlenAktualisieren() }
                }
            }
            CommandMenu("Artikel") {
                // Früher "Artikelliste" (BayWotch Bild 014). Ohne Tastenkürzel, die macOS schon belegt (cmd-A, cmd-C, cmd-Q):
                // cmd-A und cmd-C wirken in der Liste trotzdem, sobald sie den Fokus hat.
                Button("Alle markieren") { zustand.alleMarkieren() }.disabled(zustand.aktuelleListe.isEmpty)
                Button("Artikel ausblenden") { zustand.blendeAuswahlAus() }.keyboardShortcut(.delete, modifiers: [.command, .option]).disabled(zustand.auswahl.isEmpty)
                Button("Artikelnummer kopieren") { zustand.kopiereNummern() }.disabled(zustand.auswahl.isEmpty)
                Divider()
                Button("Textsuche …") { zustand.textsucheOffen = true }.keyboardShortcut("f").disabled(zustand.aktuelleListe.isEmpty)
                Button("Weitersuchen") { zustand.textsucheWeiter() }.keyboardShortcut("g").disabled(zustand.textsucheBegriff.isEmpty)
                Divider()
                Button("Preis- und Mengenhistorie …") { zustand.zeigePreisMengenHistorie() }.keyboardShortcut("h", modifiers: [.command, .shift]).disabled(zustand.auswahl.count != 1)
                Button("Transaktionen …") { zustand.zeigeTransaktionen() }.disabled(zustand.auswahl.count != 1)
                Button("Exportieren (CSV) …") { zustand.exportOeffnen() }.disabled(zustand.aktuelleListe.isEmpty)
                // Kap. 7.8, 7.9 (eBay-Gebühren nachladen entfällt: die Browse API liefert keine Gebühren)
                Menu("Artikeldaten nachladen") {
                    Button("Bild nachladen") { Task { await zustand.bildNachladen() } }
                    Button("Beschreibung nachladen") { Task { await zustand.beschreibungNachladen() } }
                }.disabled(zustand.auswahl.isEmpty || zustand.laeuft)
                Button("\"Neu gespeichert\"-Flag umkehren") { zustand.kehreNeuFlagUm() }.disabled(zustand.auswahl.isEmpty || zustand.modus == .treffer)
                Divider()
                Button("Verkäufer ignorieren …") { zustand.verkaeuferIgnorieren() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Ignorierte Verkäufer verwalten …") { zustand.verkaeuferAuftrag = VerkaeuferAuftrag(vorschlag: "") }
                Divider()
                Toggle("Verkaufsoptionen hervorheben (Fett, Hervorgehoben, Rahmen)", isOn: $zustand.verkaufsoptionenHervorheben)
            }
            CommandMenu("Abgleich") {
                // Alles Abgleichen an einem Ort (früher verteilt auf Ordner, Alle Artikel, Extras; BayWotch Bilder 017, 019, 021).
                // "Im geöffneten Ordner" wirkt nach "Öffnen inklusive Unterordner" auch auf die Unterordner (Kap. 6.27).
                // "In der ganzen Datenbank" ohne die Ordner "Ignorieren" und "Gelöschte Objekte" (Kap. 10).
                Section("Im geöffneten Ordner") {
                    Button("Alles abgleichen (überfällige, laufende, unvollständige, Bilder) …") { zustand.aufgabenVorgabe = 1; zustand.aufgabenOffen = true }
                        .disabled(zustand.laeuft || zustand.gewaehlterOrdner == nil)
                    Button("Überfällige Artikel abgleichen") { Task { await zustand.abgleichNach(.ueberfaellig, alle: false) } }
                        .disabled(zustand.laeuft || zustand.gewaehlterOrdner == nil)
                    Button("Unvollständige Artikel abgleichen") { Task { await zustand.abgleichNach(.unvollstaendig, alle: false) } }
                        .disabled(zustand.laeuft || zustand.gewaehlterOrdner == nil)
                    Button("Als beendet angenommene erneut prüfen") { Task { await zustand.abgleichNach(.angenommen, alle: false) } }
                        .disabled(zustand.laeuft || zustand.gewaehlterOrdner == nil)
                    Button("Fehlende Bilder nachladen") { Task { await zustand.fehlendeBilderNachladen() } }.disabled(zustand.laeuft || zustand.gewaehlterOrdner == nil)
                    Button("Neu-gespeichert-Flag zurücksetzen") { zustand.neuFlagZuruecksetzen(alle: false) }.disabled(zustand.gewaehlterOrdner == nil)
                }
                Divider()
                Section("In der ganzen Datenbank") {
                    Button("Alles abgleichen (überfällige, laufende, unvollständige, Bilder) …") { zustand.aufgabenVorgabe = 0; zustand.aufgabenOffen = true }
                        .disabled(zustand.laeuft)
                    Button("Alle laufenden Artikel abgleichen") { Task { await zustand.abgleichNach(.laufend, alle: true) } }.disabled(zustand.laeuft)
                    Button("Alle überfälligen Artikel abgleichen") { Task { await zustand.abgleichNach(.ueberfaellig, alle: true) } }.disabled(zustand.laeuft)
                    Button("Alle unvollständigen Artikel abgleichen") { Task { await zustand.abgleichNach(.unvollstaendig, alle: true) } }.disabled(zustand.laeuft)
                    Button("Alle als beendet angenommenen erneut prüfen") { Task { await zustand.abgleichNach(.angenommen, alle: true) } }.disabled(zustand.laeuft)
                    Button("Alle fehlenden Bilder nachladen") { Task { await zustand.alleFehlendenBilder() } }.disabled(zustand.laeuft)
                    Button("Alle Neu-gespeichert-Flags zurücksetzen") { zustand.neuFlagZuruecksetzen(alle: true) }
                }
                Divider()
                // Aufräumen nach dem Abgleich (22.11.2026 vom Menü Datenbank hierher verschoben, Entscheidung Nutzer)
                Section("Aufräumen (ganze Datenbank, ohne Ordner mit Schloss)") {
                    Button("Beendete, nicht verkaufte Artikel nach Gelöschte Objekte …") { zustand.nichtVerkaufteMenue() }.disabled(zustand.laeuft)
                    Button("Aufräumen: nicht verkaufte nach Gelöschte Objekte, verkaufte mit Preisgruppe in ihren Ordner …") { zustand.aufraeumenUndEinsortierenMenue() }.disabled(zustand.laeuft)
                }
                Divider()
                Button("Mehrere Aufgaben ausführen …") { zustand.aufgabenVorgabe = nil; zustand.aufgabenOffen = true }.disabled(zustand.laeuft)
            }
            CommandMenu("Suche") {
                // BayWotch Menü Suche (Handbuch Kap. 6.1 bis 6.6, 4.1.12)
                Button("Suchmaske laden") { zustand.maskeLaden() }.disabled(!(zustand.gewaehltesOrdnerObjekt?.hatSuche ?? false))
                Button("Suchmaske speichern") { zustand.speichereMaske() }.disabled(!zustand.maskeGeaendert || zustand.gewaehlterOrdner == nil)
                Button("Suchmaske speichern unter …") { zustand.maskeUnterOffen = true }
                Divider()
                Button("Suchmaske Reset") { zustand.maskeReset() }
                Button("Suchmaske auf Grundeinstellung zurücksetzen") { zustand.grundeinstellungLaden() }
                Button("Suchmaske als Grundeinstellung speichern") { zustand.grundeinstellungSpeichern() }
                Divider()
                Button("Suche im Browser öffnen") { zustand.sucheImBrowser() }.disabled(zustand.maske.leer)
                Button("Ergebnis der letzten eBay-Suche") { zustand.zeigeLetztesSuchergebnis() }
                Divider()
                Button("Historie der Eingabefelder löschen") { EingabeHistorie.alleLoeschen(); zustand.status = "Historie gelöscht" }
            }
            CommandMenu("Datenbank") {
                // Schalter "Beim Öffnen eines Ordners automatisch abgleichen" entfernt (steht in den Einstellungen, Bild 309)
                Button("Datenbank sichern …") { zustand.datenbankSichern() }
                Button("Sicherung wiederherstellen …") { zustand.sicherungWiederherstellen() }.disabled(zustand.laeuft)
                Divider()
                Button("Gesamtsicherung (Datenbank, Bilder, Einstellungen, Programm) …") { zustand.gesamtsicherungMenue() }.disabled(zustand.laeuft)
                Button("Gesamtsicherung wiederherstellen …") { zustand.gesamtWiederherstellenMenue() }.disabled(zustand.laeuft)
                Divider()
                Button("Datenbank prüfen und reparieren …") { zustand.datenbankPruefen() }.disabled(zustand.laeuft)
                Button("Datenbank komprimieren") { zustand.datenbankKomprimieren() }.disabled(zustand.laeuft)
                Divider()
                Button("Aufräumen wie beim Beenden …") { zustand.aufraeumOffen = true }
                Divider()
                Button("Bilder aus dem BayWotch-Ordner übernehmen …") { zustand.bilderUebernehmenMenue() }.disabled(zustand.laeuft)
            }
        }
        Settings { EinstellungenAnsicht().environmentObject(zustand) }
    }
}


/// Erkennung des eBay-Platzhalters für nicht mehr vorhandene Bilder. Korrektur 22.11.2026 (Prüfbericht Codex): nicht mehr nach
/// Größe (bis 80 x 80 Pixel und unter 2.000 Byte traf auch echte kleine Produktfotos, z. B. <Artikelnummer>.jpg 78 x 78), sondern
/// nach dem genauen Inhalt: SHA-256 des Platzhalters (1.359 Byte, 80 x 80), geprüft an mehreren alten Adressen am 22.11.2026.
enum EbayBild {
    static let platzhalterSHA256: Set<String> = ["a567462f4edd496bdf5cd00da5bbde64131c283e3cf396bfd58c0fac26b13d9a"]
    static func istPlatzhalter(_ daten: Data, _ bild: NSImage? = nil) -> Bool {
        let h = SHA256.hash(data: daten).map { String(format: "%02x", $0) }.joined()
        return platzhalterSHA256.contains(h)
    }
}
