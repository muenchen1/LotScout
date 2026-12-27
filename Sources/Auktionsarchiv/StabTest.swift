import Foundation
import AppKit
import SQLite3

/// Prüflauf zu den Korrekturen nach dem Prüfbericht vom 15.11.2026 (Befunde A, B, C, F).
/// Startargument -stabtest, nur mit -datenbank <Kopie>. Schreibt Soll/Ist je Fall und beendet sich mit Exitcode 1 bei Fehlern.
@MainActor
enum StabTest {
    static var fehler = 0
    static func pruefe(_ ok: Bool, _ text: String) { print((ok ? "OK    " : "FEHLER") + " " + text); if !ok { fehler += 1 } }

    static func zahl(_ db: Datenbank, _ sql: String, _ p: [Datenbank.Wert] = []) -> Int64 {
        var n: Int64 = 0; _ = try? db.abfrage(sql, p) { st in n = sqlite3_column_int64(st, 0) }; return n
    }
    static func text(_ db: Datenbank, _ sql: String, _ p: [Datenbank.Wert] = []) -> String? {
        var t: String?; _ = try? db.abfrage(sql, p) { st in t = Datenbank.text(st, 0) }; return t
    }

    static func lauf(_ z: AppZustand, db: Datenbank) async {
        do {
            // ---------- B: Währungen ----------
            print("== B Währungen")
            // Testartikel: GBP mit Kurs von eBay
            guard let nr = text(db, "SELECT a.article_no FROM artikel a JOIN waehrung w ON w.id=a.currency_id WHERE w.code='GBP' AND a.exchange_rate>0 LIMIT 1") else { pruefe(false, "kein GBP-Artikel"); exit(1) }
            try db.abfrage("UPDATE artikel SET current_bid=0, buyitnow_price=800000, exchange_rate=1.2, neupreis_e4=1000000, neupreis_waehrung=NULL, max_gebot_e4=900000, max_gebot_waehrung=NULL, ordner_id=6, finished=0, ends='2099-01-01 00:00:00' WHERE article_no=?", [.text(nr)])
            func zeile() -> Zeile? { (try? db.artikel(wo: "a.article_no='\(nr)'", ordnerNamen: [:]))?.first }
            var a = zeile()!
            pruefe(abs((a.ersparnis ?? -1) - 0.04) < 0.0001, "B1 Angebot 80 GBP (Kurs 1,2 = 96 EUR), Vergleichspreis 100 EUR: Soll 4,0 %, Ist \(a.ersparnisText)")
            pruefe(a.ueberMaxGebot == true, "B2 Max-Gebot 90 EUR, Angebot 96 EUR: Soll über Max, Ist \(String(describing: a.ueberMaxGebot))")
            var f = PreisFilter(); f.ordnerId = 6; f.status = .alle; f.endeAktiv = false; f.gruppe = .egal
            f.ersparnisVon = "3"; f.ersparnisBis = "5"
            pruefe(try db.preisFilter(f, ordnerIds: [6], gewaehlteGruppe: nil, ordnerNamen: [:]).zeilen.contains { $0.nummer == nr }, "B3 Filter Ersparnis 3 bis 5 %: Soll enthalten")
            f.ersparnisVon = "19"; f.ersparnisBis = "21"
            pruefe(!(try db.preisFilter(f, ordnerIds: [6], gewaehlteGruppe: nil, ordnerNamen: [:]).zeilen.contains { $0.nummer == nr }), "B4 Filter Ersparnis 19 bis 21 % (alte falsche Rechnung 20 %): Soll nicht enthalten")
            f.ersparnisVon = ""; f.ersparnisBis = ""; f.gebotUeberMax = true
            pruefe(try db.preisFilter(f, ordnerIds: [6], gewaehlteGruppe: nil, ordnerNamen: [:]).zeilen.contains { $0.nummer == nr }, "B5 Filter Gebot über Max (90 EUR gegen 96 EUR): Soll enthalten")
            try db.abfrage("UPDATE artikel SET neupreis_waehrung='USD', max_gebot_e4=500000, max_gebot_waehrung='USD' WHERE article_no=?", [.text(nr)])
            a = zeile()!
            pruefe(a.ersparnis == nil && a.ersparnisText == "Währung?", "B6 Vergleichspreis in USD, Angebot GBP ohne USD-Kurs: Soll keine Zahl, Ist \(a.ersparnisText)")
            pruefe(a.ueberMaxGebot == nil, "B7 Max-Gebot 50 USD gegen GBP-Angebot: Soll nicht vergleichbar, Ist \(String(describing: a.ueberMaxGebot))")
            pruefe(!(try db.preisFilter(f, ordnerIds: [6], gewaehlteGruppe: nil, ordnerNamen: [:]).zeilen.contains { $0.nummer == nr }), "B8 Filter Gebot über Max bei USD: Soll nicht enthalten")
            try db.abfrage("UPDATE artikel SET neupreis_e4=1000000, neupreis_waehrung='GBP' WHERE article_no=?", [.text(nr)])
            a = zeile()!
            pruefe(abs((a.ersparnis ?? -1) - 0.2) < 0.0001, "B9 Vergleichspreis 100 GBP, Angebot 80 GBP: Soll 20,0 %, Ist \(a.ersparnisText)")

            // Gruppe mit GBP: Übernahme mit Währung, Historie mit Währung je Eintrag
            let gid = try db.neuePreisgruppe("Stabtest Gruppe \(Int(Date().timeIntervalSince1970))")
            var g = try db.preisgruppen().first { $0.id == gid }!
            g.preisE4 = 500000; g.waehrung = "GBP"; g.maxE4 = 400000; g.maxWaehrung = "USD"
            try db.speicherePreisgruppe(g, historie: [GruppenPreisStand(zeitraum: "Preis 2025", reihenfolge: 0, preisE4: 450000)], maxHistorie: [])
            try db.abfrage("UPDATE artikel SET neupreis_e4=NULL, neupreis_waehrung=NULL, max_gebot_e4=NULL, max_gebot_waehrung=NULL WHERE article_no=?", [.text(nr)])
            _ = try db.setzeGruppe([nr], gruppe: gid)
            a = zeile()!
            pruefe(a.preisE4 == 500000 && a.preisWaehrung == "GBP" && a.maxGebotE4 == 400000 && a.maxWaehrung == "USD",
                   "B10 Übernahme aus Gruppe: Soll 50 GBP / 40 USD, Ist \(PG.text(a.preisE4)) \(a.preisWaehrung) / \(PG.text(a.maxGebotE4)) \(a.maxWaehrung)")
            var h = try db.preisHistorie(gid)
            pruefe(h.count == 1 && h[0].waehrung == "GBP", "B11 Historieneintrag bekommt Gruppenwährung: Soll GBP, Ist \(h.map { "\($0.zeitraum) \($0.waehrung ?? "-")" })")
            // Währungswechsel der Gruppe auf EUR: bestehender Eintrag behält GBP, archivierter alter Wert bekommt seine alte Währung
            g = try db.preisgruppen().first { $0.id == gid }!
            let altW = g.waehrung
            g.waehrung = "EUR"; g.preisE4 = 600000
            try db.speicherePreisgruppe(g, historie: [GruppenPreisStand(zeitraum: "Preis 2026", reihenfolge: 0, preisE4: 500000, waehrung: altW)] + h, maxHistorie: nil)
            h = try db.preisHistorie(gid)
            pruefe(h.map { "\($0.zeitraum) \($0.waehrung ?? "-")" } == ["Preis 2026 GBP", "Preis 2025 GBP"], "B12 Nach Wechsel auf EUR behalten Einträge GBP: Ist \(h.map { "\($0.zeitraum) \($0.waehrung ?? "-")" })")
            _ = try db.preiseInHistorie("Stabtest Jahr")
            h = try db.preisHistorie(gid)
            pruefe(h.first { $0.zeitraum == "Stabtest Jahr" }?.waehrung == "EUR", "B13 Jahreswechsel schreibt aktuelle Währung (EUR) in die Historie")
            // Zusammenführen: Einträge behalten ihre Währung
            let gid2 = try db.neuePreisgruppe("Stabtest Ziel \(Int(Date().timeIntervalSince1970))")
            _ = try db.fuehreGruppenZusammen(von: gid, nach: gid2)
            let h2 = try db.preisHistorie(gid2)
            pruefe(h2.first { $0.zeitraum == "Preis 2025" }?.waehrung == "GBP", "B14 Zusammenführen: Eintrag Preis 2025 bleibt GBP, Ist \(h2.map { "\($0.zeitraum) \($0.waehrung ?? "-")" })")
            // Hand-Eingabe mit Währung
            _ = try db.setzeBetrag([nr], feld: "preis", wert: 1234500, waehrung: "USD")
            a = zeile()!
            pruefe(a.preisE4 == 1234500 && a.preisWaehrung == "USD", "B15 Hand-Eingabe 123,45 USD: Ist \(PG.text(a.preisE4)) \(a.preisWaehrung)")
            _ = try db.leerePreise([nr], preis: true, max: true)
            pruefe(zahl(db, "SELECT COUNT(*) FROM artikel WHERE article_no=? AND neupreis_waehrung IS NULL AND max_gebot_waehrung IS NULL AND neupreis_e4 IS NULL", [.text(nr)]) == 1, "B16 Leeren entfernt Betrag und Währung")
            let ohneW = zahl(db, "SELECT COUNT(*) FROM gruppenpreis_historie WHERE waehrung IS NULL") + zahl(db, "SELECT COUNT(*) FROM maxgebot_historie WHERE waehrung IS NULL")
            pruefe(ohneW == 0, "B17 Keine Historienzeile ohne Währung: Ist \(ohneW)")

            // ---------- C: angenommenes Ende ----------
            print("== C Angenommenes Ende")
            if let lauf = text(db, "SELECT article_no FROM artikel WHERE COALESCE(finished,0)=0 AND ends > datetime('now','+2 days') AND kaufoptionen LIKE '%FIXED_PRICE%' AND ordner_id=6 AND article_no<>? LIMIT 1", [.text(nr)]) {
                try db.alsBeendetAngenommen(lauf)
                pruefe(zahl(db, "SELECT COUNT(*) FROM artikel WHERE article_no=? AND finished=1 AND ende_angenommen=1", [.text(lauf)]) == 1, "C1 Als beendet angenommen: finished=1 und ende_angenommen=1 (\(lauf))")
                let l = try db.artikelFuerAbgleich(.angenommen, ordnerIds: [6], ordnerNamen: [:])
                pruefe(l.contains { $0.nummer == lauf }, "C2 Erscheint in \"Als beendet angenommene erneut prüfen\"")
                if let d = try await z.ebay.artikel(lauf) {
                    try db.abgleich(d)
                    pruefe(zahl(db, "SELECT COUNT(*) FROM artikel WHERE article_no=? AND COALESCE(finished,0)=0 AND ende_angenommen=0", [.text(lauf)]) == 1,
                           "C3 Echte eBay-Daten (läuft noch, beendet=\(d.treffer.beendet)) heben die Annahme auf: Soll finished=0")
                } else { pruefe(false, "C3 eBay liefert \(lauf) nicht") }
            } else { pruefe(false, "C kein laufender Festpreisartikel in 00 Laufend") }
            // Bestätigt beendete Artikel bleiben beendet
            if let fertig = text(db, "SELECT article_no FROM artikel WHERE finished=1 AND COALESCE(ende_angenommen,0)=0 AND ends > datetime('now','-30 days') LIMIT 1"),
               let d = try await z.ebay.artikel(fertig) {
                try db.abgleich(d)
                pruefe(zahl(db, "SELECT finished FROM artikel WHERE article_no=?", [.text(fertig)]) == 1 || !d.treffer.beendet, "C4 Bestätigt beendeter Artikel bleibt beendet (\(fertig), eBay beendet=\(d.treffer.beendet))")
            }
            print("   Ereignis: " + (text(db, "SELECT text FROM ereignisprotokoll WHERE text LIKE 'Spalte ende_angenommen angelegt%' ORDER BY rowid DESC LIMIT 1") ?? "keins"))

            // ---------- F: abhängige Tabellen ----------
            print("== F Aufräumen abhängiger Tabellen")
            let waisenVor = zahl(db, "SELECT COUNT(*) FROM artikel_extra WHERE article_no NOT IN (SELECT article_no FROM artikel)")
            if let weg = text(db, "SELECT e.article_no FROM artikel_extra e JOIN artikel a ON a.article_no=e.article_no WHERE a.article_no<>? LIMIT 1", [.text(nr)]) {
                _ = try db.verschiebe([weg], nach: Datenbank.ordnerGeloescht)
                let o = AufraeumOptionen(beendeteIgnorierte: false, beschreibungenIgnorierte: false, geloeschteLeeren: true, komprimieren: false, neuFlag: false)
                let teile = try db.aufraeumen(o, jetzt: Datenbank.jetzt)
                print("   Aufräumen: " + teile.joined(separator: ", "))
                pruefe(zahl(db, "SELECT COUNT(*) FROM artikel_extra WHERE article_no=?", [.text(weg)]) == 0, "F1 artikel_extra des endgültig gelöschten Artikels \(weg) entfernt")
                let waisenNach = zahl(db, "SELECT COUNT(*) FROM artikel_extra WHERE article_no NOT IN (SELECT article_no FROM artikel)")
                pruefe(waisenNach == 0, "F2 artikel_extra ohne Artikel: vorher \(waisenVor), nachher \(waisenNach)")
            }

            // ---------- L: Lokale Suche mit Preisgruppen (15.11.2026) ----------
            print("== L Lokale Suche Preisgruppen")
            var ls = LokaleSuche(); ls.ignorierenGeloeschteEinbeziehen = true
            ls.auktion = true; ls.shop = true; ls.festpreis = true; ls.multiauktion = true; ls.anzeige = true; ls.unterlegene = true
            ls.laufend = true; ls.ueberfaellig = true; ls.verkauft = true; ls.nichtVerkauft = true; ls.ungueltig = true
            func treffer(_ k: LokaleSuche) throws -> [Zeile] { try db.lokaleSuche(k, ordnerIds: nil, ordnerNamen: [:]).zeilen }
            let lgid = zahl(db, "SELECT artikelgruppe_id FROM artikel WHERE artikelgruppe_id IS NOT NULL GROUP BY 1 HAVING count(*) < 5000 AND sum(COALESCE(max_gebot_e4,0)>0) > 0 ORDER BY count(*) DESC LIMIT 1")
            // gemischte Testlage: drei Artikel der Gruppe ohne Vergleichspreis (nur Testkopie)
            try db.abfrage("UPDATE artikel SET neupreis_e4=NULL, neupreis_waehrung=NULL WHERE article_no IN (SELECT article_no FROM artikel WHERE artikelgruppe_id=? ORDER BY article_no LIMIT 3)", [.int(lgid)])
            var k = ls; k.pgGruppe = 3; k.pgGruppeId = lgid
            let gruppe = try treffer(k)
            let sollG = zahl(db, "SELECT count(*) FROM artikel WHERE artikelgruppe_id=?", [.int(lgid)])
            pruefe(Int64(gruppe.count) == sollG, "L1 Preisgruppe \(lgid): Soll \(sollG), Ist \(gruppe.count)")
            k = ls; k.pgGruppe = 2
            let sollMit = zahl(db, "SELECT count(*) FROM artikel WHERE artikelgruppe_id IS NOT NULL")
            let istMit = try treffer(k).count
            pruefe(Int64(istMit) == min(sollMit, 5000), "L2 mit Preisgruppe: Soll \(sollMit) (Anzeige höchstens 5000), Ist \(istMit)")
            k = ls; k.pgGruppe = 1; k.suchtext = "a"
            let ohne = try treffer(k)
            pruefe(!ohne.isEmpty && ohne.allSatisfy { zahl(db, "SELECT artikelgruppe_id IS NULL FROM artikel WHERE article_no=?", [.text($0.nummer)]) == 1 }, "L3 ohne Preisgruppe (Suchtext a): \(ohne.count) Treffer, alle ohne Gruppe")
            k = ls; k.pgGruppe = 3; k.pgGruppeId = lgid; k.pgVergleich = 2
            let sollV = zahl(db, "SELECT count(*) FROM artikel WHERE artikelgruppe_id=? AND COALESCE(neupreis_e4,0)>0", [.int(lgid)])
            pruefe(Int64(try treffer(k).count) == sollV, "L4 Gruppe und Vergleichspreis belegt: Soll \(sollV)")
            k.pgVergleich = 1
            pruefe(Int64(try treffer(k).count) == sollG - sollV, "L5 Gruppe und Vergleichspreis leer: Soll \(sollG - sollV)")
            k.pgVergleich = 0; k.pgMax = 2
            let sollM = zahl(db, "SELECT count(*) FROM artikel WHERE artikelgruppe_id=? AND COALESCE(max_gebot_e4,0)>0", [.int(lgid)])
            pruefe(Int64(try treffer(k).count) == sollM, "L6 Gruppe und Max-Gebot belegt: Soll \(sollM)")
            k.pgMax = 0; k.pgErsparnisVon = "10"
            let sollE = Set(gruppe.filter { ($0.ersparnis ?? -1) * 100 >= 10 }.map(\.nummer)), istE = Set(try treffer(k).map(\.nummer))
            pruefe(sollE == istE, "L7 Ersparnis ab 10 %: Soll \(sollE.count) (aus Spalte Ersparnis), Ist \(istE.count)")
            k.pgErsparnisVon = ""; k.pgErsparnisBis = "0"
            let sollE2 = Set(gruppe.filter { ($0.ersparnis ?? 1) * 100 <= 0 }.map(\.nummer)), istE2 = Set(try treffer(k).map(\.nummer))
            pruefe(sollE2 == istE2, "L8 Ersparnis bis 0 %: Soll \(sollE2.count), Ist \(istE2.count)")
            k.pgErsparnisBis = ""; k.pgUeberMax = true
            let sollU = Set(gruppe.filter { $0.ueberMaxGebot == true }.map(\.nummer)), istU = Set(try treffer(k).map(\.nummer))
            pruefe(sollU == istU, "L9 Gebot über Max-Gebot: Soll \(sollU.count) (aus Liste), Ist \(istU.count)")
            let alt = LokaleSuche.aus(json: "{\"suchtext\":\"test\"}")
            pruefe(alt?.pgGruppe == 0 && alt?.pgVergleich == 0 && alt?.pgUeberMax == false && alt?.suchtext == "test", "L10 Gespeicherte Suche ohne Preisgruppenfelder: Standardwerte")

            // ---------- L11: Auswahl "Alle laufenden Artikel abgleichen" (15.11.2026) ----------
            let laufend = try db.artikelFuerAbgleich(.laufend, ordnerIds: nil, ordnerNamen: [:])
            let sollLaufend = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id NOT IN (1,2) AND COALESCE(finished,0)=0 AND COALESCE(invalid,0)=0 AND (ends IS NULL OR ends='' OR ends>=?)", [.text(Datenbank.jetztText())])
            pruefe(Int64(laufend.count) == sollLaufend && laufend.allSatisfy { !$0.beendet }, "L11 Alle laufenden: Soll \(sollLaufend) (SQL), Ist \(laufend.count), keiner beendet")

            // ---------- R: Reihenfolge halten nach "Alle speichern" (Wunsch Nutzer 19.11.2026) ----------
            do {
                func zr(_ nr: String, _ gespeichert: String?) -> Zeile {
                    Zeile(nummer: nr, titel: "t" + nr, ende: "", gebotE4: 0, sofortE4: 0, waehrungId: -1, gebote: 0, beobachtet: false, bildURL: nil, verkaeufer: "v",
                          versandE4: nil, beendet: false, kaufoptionen: "", gespeichertIn: gespeichert, aktualisiert: nil, istTreffer: true)
                }
                let k = ArtikelListe.Koordinator()
                k.z = z
                k.spalten = [Spalte(id: "daten", titel: "Daten", breite: 58, rechts: false, text: { _ in "" }, wert: { .zahl($0.ungespeichert ? 0 : 1) })]
                k.sortierung = [("daten", true)]
                k.setze([zr("A", "X"), zr("B", nil), zr("C", "X"), zr("D", nil)], auswahl: [], stand: "treffer#1")
                let r1 = k.zeilen.map(\.nummer).joined()
                k.setze([zr("A", "X"), zr("B", "Y"), zr("C", "X"), zr("D", "Y")], auswahl: [], stand: "treffer#1")
                let r2 = k.zeilen.map(\.nummer).joined()
                k.setze([zr("A", "X"), zr("B", "Y"), zr("D", "Y")], auswahl: [], stand: "treffer#1")
                let r3 = k.zeilen.map(\.nummer).joined()
                k.setze([zr("A", "X"), zr("B", "Y"), zr("C", "X"), zr("D", "Y"), zr("E", nil)], auswahl: [], stand: "treffer#1")
                let r4 = k.zeilen.map(\.nummer).joined()
                k.setze([zr("A", "X"), zr("B", "Y"), zr("C", "X"), zr("D", "Y")], auswahl: [], stand: "treffer#2")
                let r5 = k.zeilen.map(\.nummer).joined()
                pruefe(r1 == "BDAC", "R1 Sortierung Daten: nicht gespeicherte oben (\(r1))")
                pruefe(r2 == "BDAC", "R2 nach Alle speichern bleibt die Reihenfolge (\(r2))")
                pruefe(r3 == "BDA", "R3 Artikel entfernt, Rest bleibt in Reihenfolge (\(r3))")
                pruefe(r4 == "EABCD", "R4 neuer Artikel taucht auf: neu sortiert (\(r4))")
                pruefe(r5 == "ABCD", "R5 Klick auf Ordner/Reiter (neuer Anstoß): neu sortiert (\(r5))")
            }

            // ---------- M: Spalte Merker wie BayWotch (Wunsch Nutzer 18.11.2026) ----------
            do {
                func zeile(_ gespeichert: String?, _ beob: Bool) -> Zeile {
                    Zeile(nummer: "1", titel: "t", ende: "", gebotE4: 0, sofortE4: 0, waehrungId: -1, gebote: 0, beobachtet: beob, bildURL: nil, verkaeufer: "v",
                          versandE4: nil, beendet: false, kaufoptionen: "", gespeichertIn: gespeichert, aktualisiert: nil, istTreffer: true)
                }
                let m1 = Status.merker(zeile(nil, false), detailsGeladen: false).0.string
                let m2 = Status.merker(zeile(nil, false), detailsGeladen: true).0.string
                let m3 = Status.merker(zeile("00 Laufend", true), detailsGeladen: false).0.string
                pruefe(m1 == "🚩!" && m2 == "" && m3 == "👁", "M1 Merker: nicht gespeichert \(m1), nach Laden der Daten '\(m2)', gespeichert und beobachtet \(m3)")
            }

            // ---------- PF: Einstellungen "Artikel suchen" im Reiter Preisgruppen bleiben gespeichert (Wunsch Nutzer 20.11.2026) ----------
            do {
                let alt = UserDefaults.standard.data(forKey: PreisFilter.schluessel)
                var f = PreisFilter(); f.ordnerId = 0; f.inklUnterordner = true; f.status = .nichtVerkauft; f.endeAktiv = false
                f.endeVon = "3"; f.endeBis = "30"; f.gruppe = .mit; f.preis = .belegt; f.max = .leer; f.gebotUeberMax = true; f.ersparnisVon = "20"; f.ersparnisBis = "50"
                z.preisFilter = f
                let geladen = PreisFilter.laden()
                pruefe(geladen == f, "PF1 alle Felder gespeichert und wieder geladen (Status \(geladen.status.rawValue), Ersparnis \(geladen.ersparnisVon) bis \(geladen.ersparnisBis))")
                UserDefaults.standard.set(Data("kaputt".utf8), forKey: PreisFilter.schluessel)
                pruefe(PreisFilter.laden() == PreisFilter(), "PF2 unlesbare gespeicherte Einstellung: Vorgaben")
                if let alt { UserDefaults.standard.set(alt, forKey: PreisFilter.schluessel) } else { UserDefaults.standard.removeObject(forKey: PreisFilter.schluessel) }
            }

            // ---------- SP: Speicherorte und Bilderübernahme (Wunsch Nutzer 20.11.2026) ----------
            print("== SP Speicherorte")
            do {
                let fm = FileManager.default
                let t = NSTemporaryDirectory() + "lotscout_sp_\(ProcessInfo.processInfo.processIdentifier)"
                defer { try? fm.removeItem(atPath: t) }
                try fm.createDirectory(atPath: t + "/leer", withIntermediateDirectories: true)
                // Ordnerwahl: leerer Ordner -> neu
                let w1 = try Speicherort.datenbankImOrdner(t + "/leer")
                pruefe(w1 == .neu(t + "/leer/" + Speicherort.dbName), "SP1 leerer Ordner: neue Datenbank \(w1)")
                // Leere Datenbank anlegen
                let neuPfad = t + "/leer/" + Speicherort.dbName
                try db.leereKopieAnlegen(neuPfad)
                let p = try Datenbank.pruefeDatei(neuPfad)
                let nd = try Datenbank(pfad: neuPfad)
                func anz(_ d: Datenbank, _ tab: String) -> Int64 { zahl(d, "SELECT count(*) FROM \(tab)") }
                let tabA = zahl(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"), tabN = zahl(nd, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
                pruefe(p.ok && tabN >= tabA, "SP2 leere Datenbank gültig (\(p.meldung)), Tabellen \(tabN) (Vorlage \(tabA))")
                pruefe(anz(nd, "artikel") == 0 && anz(nd, "suchmaske") == 0 && anz(nd, "artikelgruppe") == 0 && anz(nd, "verkaeufer") == 0 && anz(nd, "ordner") == 2,
                       "SP3 leer: 0 Artikel, 0 Suchmasken, 0 Preisgruppen, 0 Verkäufer, \(anz(nd, "ordner")) Ordner (Gelöschte Objekte, Ignorieren)")
                pruefe(anz(nd, "waehrung") == anz(db, "waehrung") && anz(nd, "kategorie") == anz(db, "kategorie"), "SP4 Währungen \(anz(nd, "waehrung")) und Kategorien \(anz(nd, "kategorie")) übernommen")
                do { try db.leereKopieAnlegen(neuPfad); pruefe(false, "SP5 vorhandene Datei: Soll abgelehnt") } catch { pruefe(true, "SP5 vorhandene Datei nicht überschrieben") }
                // Ordnerwahl: vorhanden; zwei gültige -> Fehler
                pruefe(try Speicherort.datenbankImOrdner(t + "/leer") == .vorhanden(neuPfad, 0), "SP6 Ordner mit Datenbank: wird verwendet (0 Artikel)")
                try fm.createDirectory(atPath: t + "/zwei", withIntermediateDirectories: true)
                try fm.copyItem(atPath: neuPfad, toPath: t + "/zwei/a.sqlite"); try fm.copyItem(atPath: neuPfad, toPath: t + "/zwei/b.sqlite")
                var mehrere = false
                do { _ = try Speicherort.datenbankImOrdner(t + "/zwei") } catch { mehrere = error.localizedDescription.contains("mehrere") }
                pruefe(mehrere, "SP7 zwei Datenbanken im Ordner: Rückfrage statt Raten")
                try "kein sqlite".write(toFile: t + "/leer/x.txt", atomically: true, encoding: .utf8)
                // Bilder kopieren
                let von = t + "/von", nach = t + "/nach"
                try fm.createDirectory(atPath: von, withIntermediateDirectories: true); try fm.createDirectory(atPath: nach, withIntermediateDirectories: true)
                try Data(repeating: 1, count: 1000).write(to: URL(fileURLWithPath: von + "/111.jpg"))
                try Data(repeating: 2, count: 500).write(to: URL(fileURLWithPath: von + "/222.png"))
                try Data(repeating: 3, count: 10).write(to: URL(fileURLWithPath: von + "/333.jpg"))
                try Data(repeating: 4, count: 10).write(to: URL(fileURLWithPath: nach + "/222.jpg"))
                let liste = Speicherort.bilderZumKopieren(nummern: ["111", "222"], von: von, nach: nach)
                pruefe(liste == ["111.jpg"], "SP8 zu kopieren: \(liste) (222 liegt schon da, 333 hat keinen Artikel)")
                let r = try Speicherort.kopiereBilder(liste, von: von, nach: nach)
                let groesse = (try fm.attributesOfItem(atPath: nach + "/111.jpg")[.size] as? Int64) ?? 0
                pruefe(r.kopiert == 1 && r.fehler.isEmpty && groesse == 1000 && fm.fileExists(atPath: von + "/111.jpg"), "SP9 kopiert \(r.kopiert), Größe \(groesse), Quelle unverändert")
                pruefe(Speicherort.bilderZumKopieren(nummern: ["111", "222"], von: von, nach: nach).isEmpty, "SP10 zweiter Lauf: nichts mehr zu kopieren")
                let ohnePics = Bilder(ordner: nil, zusatz: URL(fileURLWithPath: nach))
                pruefe(ohnePics.vorhanden("111") && ohnePics.vorhanden("222") && !ohnePics.vorhanden("333"), "SP11 ohne BayWotch-Ordner: Bilder nur aus dem LotScout-Ordner")
            }

            // ---------- NV: Beendete, nicht verkaufte nach Gelöschte Objekte (Wunsch Nutzer 20.11.2026) ----------
            print("== NV Beendete, nicht verkaufte")
            do {
                let namen = ["01 Eingestellt", "Meins gekauft", "Meins verkauft"]
                let schutz = namen.compactMap { n in z.ordner.first { $0.name == n }?.id }
                pruefe(schutz.count == 3, "NV0 die drei Ordner gefunden: \(schutz)")
                for id in schutz { z.setzeAufraeumSchutz(id, true) }
                // Unterordner unter "Meins verkauft" mit einem nicht verkauften Artikel aus einem ungeschützten Ordner
                let unter = try db.neuerOrdner(name: "NV Testunterordner", ueberordner: schutz[2])
                let nvBed = "COALESCE(finished,0)=1 AND NOT (COALESCE(quant_sold,0)>0 OR COALESCE(bid_count,0)>0)"
                var einer = text(db, "SELECT article_no FROM artikel WHERE \(nvBed) AND COALESCE(ende_angenommen,0)=0 AND ordner_id NOT IN (1,2,\(schutz.map(String.init).joined(separator: ","))) LIMIT 1") ?? ""
                // Korrektur 22.11.2026: Hat die Kopie keinen solchen Artikel (Betrieb aufgeräumt), einen Testartikel anlegen
                if einer.isEmpty {
                    let frei = zahl(db, "SELECT MIN(id) FROM ordner WHERE id NOT IN (1,2,\(schutz.map(String.init).joined(separator: ",")))")
                    try db.abfrage("INSERT INTO artikel (article_no, ordner_id, article_name, finished, quant_sold, bid_count, ende_angenommen) VALUES ('NV-TEST-1', ?, 'Stabtest NV', 1, 0, 0, 0)", [.int(frei)])
                    einer = "NV-TEST-1"
                }
                _ = try db.verschiebe([einer], nach: unter)
                z.neuLaden()
                let geschuetzt = z.aufraeumGeschuetzt
                pruefe(geschuetzt.contains(unter) && z.ordner.first { $0.id == unter }.map { z.geerbterSchutz($0) } == true, "NV1 Unterordner erbt den Schutz (offenes Schloss)")
                let aus = ([1, 2] + Array(geschuetzt)).map(String.init).joined(separator: ",")
                let soll = zahl(db, "SELECT count(*) FROM artikel WHERE \(nvBed) AND COALESCE(ende_angenommen,0)=0 AND ordner_id NOT IN (\(aus))")
                let angenommen = zahl(db, "SELECT count(*) FROM artikel WHERE \(nvBed) AND COALESCE(ende_angenommen,0)=1 AND ordner_id NOT IN (\(aus))")
                let inSchutz = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id IN (\(geschuetzt.map(String.init).joined(separator: ",")))")
                let gel0 = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=1")
                let v = try db.nichtVerkaufteVorschau(ausgenommen: geschuetzt)
                pruefe(Int64(v.jeOrdner.reduce(0) { $0 + $1.1 }) == soll && Int64(v.angenommen) == angenommen, "NV2 Vorschau \(v.jeOrdner.reduce(0) { $0 + $1.1 }) Artikel in \(v.jeOrdner.count) Ordnern = SQL \(soll); angenommene ausgenommen \(v.angenommen)")
                let beginnNV = Datenbank.jetzt
                let n = try db.verschiebeNichtVerkaufte(ausgenommen: geschuetzt, ordnerNamen: z.ordnerNamen)
                let rest = zahl(db, "SELECT count(*) FROM artikel WHERE \(nvBed) AND COALESCE(ende_angenommen,0)=0 AND ordner_id NOT IN (\(aus))")
                pruefe(Int64(n) == soll && rest == 0 && zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=1") == gel0 + soll, "NV3 \(n) verschoben, danach im ungeschützten Bereich 0, Gelöschte Objekte \(gel0) -> \(gel0 + Int64(n))")
                pruefe(zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id IN (\(geschuetzt.map(String.init).joined(separator: ",")))") == inSchutz && zahl(db, "SELECT ordner_id FROM artikel WHERE article_no=?", [.text(einer)]) == unter,
                       "NV4 geschützte Ordner unverändert (\(inSchutz) Artikel), Artikel \(einer) im geschützten Unterordner geblieben")
                pruefe(zahl(db, "SELECT count(*) FROM artikel WHERE \(nvBed) AND COALESCE(ende_angenommen,0)=1 AND ordner_id NOT IN (\(aus))") == angenommen, "NV5 \(angenommen) Artikel mit nur angenommenem Ende nicht verschoben")
                let verkauftBewegt = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=1 AND finished=1 AND (COALESCE(quant_sold,0)>0 OR COALESCE(bid_count,0)>0) AND update_date >= ?", [.text(beginnNV)])
                pruefe(verkauftBewegt == 0, "NV6 kein verkaufter Artikel verschoben")
            }

            // ---------- N: nach einer Aktion den nächsten Artikel markieren (Wunsch Nutzer 20.11.2026) ----------
            do {
                let r = ["A", "B", "C", "D", "E"]
                let f = [(Set(["B", "C"]), "D"), (Set(["E"]), "D"), (Set(["D", "B"]), "E"), (Set(["A"]), "B"), (Set(r), nil as String?)]
                for (betroffen, soll) in f {
                    let ist = z.naechsterNach(betroffen, reihe: r)
                    pruefe(ist == soll, "N1 betroffen \(betroffen.sorted()): nächster \(ist ?? "keiner") (Soll \(soll ?? "keiner"))")
                }
            }

            // ---------- Z: Artikel auf einen Ordner ziehen (Wunsch Nutzer 17.11.2026) ----------
            print("== Z Ziehen")
            if let quelle = text(db, "SELECT ordner_id FROM artikel WHERE ordner_id NOT IN (1,2) GROUP BY ordner_id HAVING count(*)>=3 ORDER BY count(*) LIMIT 1").flatMap({ Int64($0) }),
               let ziel = text(db, "SELECT id FROM ordner WHERE id NOT IN (1,2,?) ORDER BY id LIMIT 1", [.int(quelle)]).flatMap({ Int64($0) }) {
                z.waehle(quelle, abgleich: false)
                let vorher = z.artikel.count
                let zwei = Array(z.artikel.prefix(2).map(\.nummer))
                ArtikelZiehen.nummern = []
                pruefe(z.ablegen(auf: ziel) == false, "Z1 Loslassen ohne gezogene Artikel ändert nichts")
                ArtikelZiehen.nummern = zwei
                pruefe(z.ablegen(auf: quelle) == false && z.artikel.count == vorher, "Z2 Loslassen auf dem angezeigten Ordner ändert nichts")
                ArtikelZiehen.nummern = zwei
                let ok = z.ablegen(auf: ziel)
                let imZiel = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=? AND article_no IN (?,?)", [.int(ziel), .text(zwei[0]), .text(zwei[1])])
                let weg = !z.artikel.contains { zwei.contains($0.nummer) }
                pruefe(ok && imZiel == 2 && weg && z.artikel.count == vorher - 2 && ArtikelZiehen.nummern.isEmpty,
                       "Z3 zwei Artikel von Ordner \(quelle) nach \(ziel) gezogen: in DB \(imZiel), aus der Liste weg \(weg), Liste \(vorher) -> \(z.artikel.count)")
                _ = try db.verschiebe(zwei, nach: quelle)
                z.neuLaden()
                pruefe(z.artikel.count == vorher, "Z4 zurückverschoben, Liste wieder \(z.artikel.count)")
            } else { pruefe(false, "Z keine passenden Ordner gefunden") }

            // ---------- D: Versand-Heuristik ohne Überschreiben bekannter Angaben (15.11.2026 Abend) ----------
            print("== D Versand")
            if let nrV = text(db, "SELECT article_no FROM artikel WHERE COALESCE(finished,0)=0 AND ordner_id NOT IN (1,2) LIMIT 1") {
                func treffer(abholung: Bool) -> Treffer {
                    var t = Treffer(nummer: nrV, titel: "Stabtest", gebotE4: 0, sofortE4: 100000, waehrung: "EUR", gebote: 0, ende: "2099-01-01 00:00:00", start: nil,
                                    verkaeufer: "x", verkaeuferBewertung: nil, bildURL: nil, versandE4: nil, kaufoptionen: "FIXED_PRICE", zustand: nil, webURL: nil, land: nil)
                    t.nurAbholung = abholung; return t
                }
                for (vorher, abholung, soll) in [(77 as Int64?, true, 77 as Int64?), (-1, true, -3), (nil, true, -3), (-3, false, nil), (77, false, 77)] {
                    try db.abfrage("UPDATE artikel SET shipping_to=? WHERE article_no=?", [Datenbank.i(vorher), .text(nrV)])
                    try db.auffrischen(treffer(abholung: abholung))
                    let ist = text(db, "SELECT shipping_to FROM artikel WHERE article_no=?", [.text(nrV)]).flatMap { Int64($0) }
                    pruefe(ist == soll, "D1 shipping_to vorher \(vorher.map(String.init) ?? "leer"), eBay ohne Versandangabe \(abholung): Soll \(soll.map(String.init) ?? "leer"), Ist \(ist.map(String.init) ?? "leer")")
                }
                // D2 Versandart shipping_cost_prop (22.11.2026): 1 bekannt, 3 versandkostenfrei, 7 Selbstabholer, ohne Angabe unverändert
                func mitVersand(_ v: Int64?, abholung: Bool) -> Treffer {
                    var t = Treffer(nummer: nrV, titel: "Stabtest", gebotE4: 0, sofortE4: 100000, waehrung: "EUR", gebote: 0, ende: "2099-01-01 00:00:00", start: nil,
                                    verkaeufer: "x", verkaeuferBewertung: nil, bildURL: nil, versandE4: v, kaufoptionen: "FIXED_PRICE", zustand: nil, webURL: nil, land: nil)
                    t.nurAbholung = abholung; return t
                }
                for (toVorher, propVorher, versand, abholung, soll) in [(77 as Int64?, 3 as Int64?, 150000 as Int64?, false, 1 as Int64?),
                                                                        (77, 0, 0, false, 3), (-1, 1, nil, true, 7), (-1, 7, nil, false, 7), (77, 6, nil, false, 6)] {
                    try db.abfrage("UPDATE artikel SET shipping_to=?, shipping_cost_prop=? WHERE article_no=?", [Datenbank.i(toVorher), Datenbank.i(propVorher), .text(nrV)])
                    try db.auffrischen(mitVersand(versand, abholung: abholung))
                    let ist = text(db, "SELECT shipping_cost_prop FROM artikel WHERE article_no=?", [.text(nrV)]).flatMap { Int64($0) }
                    pruefe(ist == soll, "D2 Versandart vorher \(propVorher.map(String.init) ?? "leer"), Versand \(versand.map { String($0 / 10000) } ?? "keine Angabe"), nur Abholung \(abholung): Soll \(soll.map(String.init) ?? "leer"), Ist \(ist.map(String.init) ?? "leer")")
                }
            }

            // ---------- A3: Stop innerhalb der Suche (15.11.2026 Abend) ----------
            if let oid = Int64(CommandLine.arguments.firstIndex(of: "-aordner").map { CommandLine.arguments[$0 + 1] } ?? "") {
                let scanVorher = text(db, "SELECT last_scan FROM ordner WHERE id=?", [.int(oid)])
                let anzahlVorher = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=?", [.int(oid)])
                z.abbruch = true
                do { _ = try await z.neueArtikelHinzufuegen(oid); pruefe(false, "A3 Stop während der Suche: Soll Abbruch") }
                catch {
                    let scan = text(db, "SELECT last_scan FROM ordner WHERE id=?", [.int(oid)]), anzahl = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id=?", [.int(oid)])
                    pruefe(scan == scanVorher && anzahl == anzahlVorher, "A3 Stop nach der ersten Seite: \(error.localizedDescription); letztes Einlesen unverändert \(scan ?? "leer"), Artikel \(anzahlVorher) -> \(anzahl)")
                }
                z.abbruch = false
            }

            // ---------- V: Suche nur nach Verkäufer (Fehler gemeldet 18.11.2026), nur mit -vtest <ordner>, ruft eBay auf ----------
            if let oid = Int64(CommandLine.arguments.firstIndex(of: "-vtest").map { CommandLine.arguments[$0 + 1] } ?? "") {
                print("== V Verkäufersuche")
                func setze(_ name: String, _ wert: String?) throws {
                    try db.abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name=?", [.int(oid), .text(name)])
                    if let wert { try db.abfrage("INSERT INTO suchmaske (filter_name, filter_value, folder_id) VALUES (?,?,?)", [.text(name), .text(wert), .int(oid)]) }
                }
                try setze("max_hits", "3")
                for (verkaeufer, mindestens) in [("pummel1980", 0), ("klang_und_design", 1)] {
                    try setze("seller_1", "1,\(verkaeufer)")
                    z.ordner = (try? db.ordner()) ?? z.ordner
                    do {
                        let r = try await z.neueArtikelHinzufuegen(oid)
                        pruefe((r?.treffer ?? 0) >= mindestens, "V1 nur Verkäufer \(verkaeufer), ohne Suchtext und Kategorie: kein eBay-Fehler, Treffer \(r?.treffer ?? -1)")
                    } catch { pruefe(false, "V1 nur Verkäufer \(verkaeufer): \(error.localizedDescription)") }
                }
                try setze("seller_1", nil)
                z.ordner = (try? db.ordner()) ?? z.ordner
                let aufrufeVorher = db.apiAufrufeHeute()
                do { let r = try await z.neueArtikelHinzufuegen(oid); pruefe(r == nil && db.apiAufrufeHeute() == aufrufeVorher, "V2 ganz leere Suchmaske: keine Suche, kein eBay-Aufruf (Ergebnis \(r == nil ? "keins" : "Treffer"))") }
                catch { pruefe(error.localizedDescription.contains("Suchtext, eine Kategorie oder einen Verkäufer"), "V2 ganz leere Suchmaske: \(error.localizedDescription)") }
            }

            // ---------- AA: Alles abgleichen (Wunsch Nutzer 20.11.2026), nur mit -atest <ordner>, ruft eBay auf ----------
            if let oid = Int64(CommandLine.arguments.firstIndex(of: "-atest").map { CommandLine.arguments[$0 + 1] } ?? "") {
                print("== AA Alles abgleichen")
                var t = Date()
                let nb = try z.fehlendeBilderNummern(ordnerIds: nil).count
                print("   fehlende Bilder ganze Datenbank: \(nb), gezählt in \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
                z.waehle(oid, abgleich: false)
                let ids = [oid]
                let soll = (try db.artikelFuerAbgleich(.ueberfaellig, ordnerIds: ids, ordnerNamen: [:]).count,
                            try db.artikelFuerAbgleich(.laufend, ordnerIds: ids, ordnerNamen: [:]).count,
                            try db.artikelFuerAbgleich(.unvollstaendig, ordnerIds: ids, ordnerNamen: [:]).count,
                            try z.fehlendeBilderNummern(ordnerIds: ids).count)
                let aufrufe0 = db.apiAufrufeHeute()
                t = Date()
                await z.fuehreAufgabenAus(flags: false, neue: false, ueberfaellig: true, laufend: true, unvollstaendig: true, bilderNachladen: true, bereich: 1)
                let st = z.status
                print("   vorher: überfällig \(soll.0), laufend \(soll.1), unvollständig \(soll.2), fehlende Bilder \(soll.3); eBay-Abrufe \(db.apiAufrufeHeute() - aufrufe0); \(String(format: "%.0f", Date().timeIntervalSince(t))) s")
                print("   Status: \(st)")
                let teile = ["Überfällige", "aufend", "Unvollständige", "Bilder"].filter { st.contains($0) }
                pruefe(st.hasPrefix("Aufgaben fertig") && teile.count >= 3 && z.fehler == nil, "AA1 alle vier Abgleiche nacheinander im Ordner \(oid) gelaufen, im Bericht erwähnt: \(teile)")
                let nach = (try db.artikelFuerAbgleich(.ueberfaellig, ordnerIds: ids, ordnerNamen: [:]).count, try z.fehlendeBilderNummern(ordnerIds: ids).count)
                pruefe(nach.0 <= soll.0 && nach.1 <= soll.3, "AA2 danach überfällig \(nach.0) (vorher \(soll.0)), fehlende Bilder \(nach.1) (vorher \(soll.3))")
            }

            // ---------- EZ: eBay-Zugang (21.11.2026), eigener Testeintrag im Schlüsselbund, kein eBay-Abruf ----------
            print("== EZ eBay-Zugang")
            let dienstVorher = EbayZugang.testDienst, quelleVorher = EbayZugang.quelle
            EbayZugang.testDienst = "LotScout eBay-Zugang STABTEST"
            try? EbayZugang.entfernen()
            pruefe(EbayZugang.lesen() == nil && EbayZugang.quelle == .keiner, "EZ1 Testeintrag leer, Datei im Test nicht gelesen: Quelle keiner")
            var gerufen = false
            z.ebay.zugangGeaendert(); z.ebay.zugangFehlt = { gerufen = true }
            do { _ = try await z.ebay.kategorieVersion(markt: "EBAY_DE"); pruefe(false, "EZ2 eBay-Abruf ohne Schlüssel: Soll Fehler, Ist erfolgreich") }
            catch { pruefe(gerufen && error.localizedDescription == EbayZugang.fehltText, "EZ2 eBay-Abruf ohne Schlüssel: Hinweis und Assistent, Ist \(gerufen ? "Assistent gerufen" : "kein Assistent"), \(error.localizedDescription)") }
            z.ebay.zugangFehlt = { [weak z] in DispatchQueue.main.async { z?.ebayZugangOffen = true } }
            pruefe(EbayZugang.formFehler(appId: "", certId: "x") != nil, "EZ3 leere App ID abgelehnt")
            pruefe(EbayZugang.formFehler(appId: "A B-PRD-1", certId: "x") != nil, "EZ4 Leerzeichen abgelehnt")
            pruefe(EbayZugang.formFehler(appId: "Test-LotScout-SBX-0123456789ab", certId: "SBX-0123") != nil, "EZ5 Sandbox-Schlüssel abgelehnt")
            pruefe(EbayZugang.formFehler(appId: "Test-LotScout-PRD-0123456789ab", certId: "PRD-0123456789ab-cdef") == nil, "EZ6 Production-Form angenommen")
            let w1 = EbayZugang.Werte(app_id: "Test-LotScout-PRD-111111111111", cert_id: "PRD-111111111111-aaaa")
            let w2 = EbayZugang.Werte(app_id: "Test-LotScout-PRD-222222222222", cert_id: "PRD-222222222222-bbbb")
            do {
                try EbayZugang.speichern(w1)
                pruefe(EbayZugang.ausSchluesselbund() == w1 && EbayZugang.quelle == .schluesselbund, "EZ7 Testwerte gespeichert und gelesen, Quelle Schlüsselbund")
                try EbayZugang.speichern(w2)
                pruefe(EbayZugang.ausSchluesselbund() == w2, "EZ8 erneutes Speichern ersetzt den Eintrag")
                try EbayZugang.entfernen()
                pruefe(EbayZugang.ausSchluesselbund() == nil && EbayZugang.quelle == .keiner, "EZ9 Testeintrag entfernt")
            } catch { pruefe(false, "EZ7 bis EZ9 Schlüsselbund: \(error.localizedDescription)") }
            EbayZugang.testDienst = dienstVorher; z.ebay.zugangGeaendert()
            pruefe(EbayZugang.quelle == quelleVorher, "EZ10 echter Zugang unverändert: Quelle \(quelleVorher)")

            // ---------- ND: neue leere Datenbank ohne Vorlage (21.11.2026) ----------
            print("== ND neue Datenbank")
            let ndPfad = NSTemporaryDirectory() + "lotscout_nd_\(ProcessInfo.processInfo.processIdentifier)/unterordner/neu.sqlite"
            do {
                try NeueDatenbank.anlegen(ndPfad)
                let nd = try Datenbank(pfad: ndPfad)
                func schema(_ x: Datenbank) -> [String] {
                    var l: [String] = []
                    _ = try? x.abfrage("SELECT type||' '||name||' '||sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type, name") { st in l.append(Datenbank.text(st, 0) ?? "") }
                    return l
                }
                let sNeu = schema(nd), sAlt = schema(db)
                pruefe(sNeu == sAlt, "ND1 Schema gleich der Testkopie: \(sNeu.count) Objekte, Unterschiede \(Set(sNeu).symmetricDifference(Set(sAlt)).count)")
                pruefe(zahl(nd, "SELECT count(*) FROM artikel") == 0 && zahl(nd, "SELECT count(*) FROM ordner") == 2 && zahl(nd, "SELECT count(*) FROM waehrung") == 5,
                       "ND2 0 Artikel, Ordner Gelöschte Objekte und Ignorieren, 5 Währungen")
                pruefe(nd.kategorieVersion(seite: 77) == nil && zahl(nd, "SELECT count(*) FROM kategorie") == 0, "ND3 kein Kategoriebaum (wird mit eBay-Zugang geladen)")
                pruefe((try? nd.ordner())?.map(\.name).sorted() == ["Gelöschte Objekte", "Ignorieren"], "ND4 Ordnerliste lesbar")
                do { try NeueDatenbank.anlegen(ndPfad); pruefe(false, "ND5 vorhandene Datei überschrieben") } catch { pruefe(true, "ND5 vorhandene Datei wird nicht überschrieben") }
            } catch { pruefe(false, "ND Abbruch: \(error.localizedDescription)") }
            try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "lotscout_nd_\(ProcessInfo.processInfo.processIdentifier)")

            // ---------- AE: Aufräumen und einsortieren (22.11.2026) ----------
            print("== AE Aufräumen und einsortieren")
            do {
                var geschuetzt = Set<Int64>()
                _ = try? db.abfrage("WITH RECURSIVE s(id) AS (SELECT id FROM ordner WHERE COALESCE(aufraeumen_schutz,0)=1 UNION SELECT o.id FROM ordner o JOIN s ON o.ueberordner_id=s.id) SELECT id FROM s") { st in geschuetzt.insert(sqlite3_column_int64(st, 0)) }
                let schutzListe = geschuetzt.isEmpty ? "-1" : geschuetzt.map(String.init).joined(separator: ",")
                let namen = Dictionary(uniqueKeysWithValues: ((try? db.ordner()) ?? []).map { ($0.id, $0.name) })
                let gesamt0 = zahl(db, "SELECT count(*) FROM artikel")
                let schutz0 = zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id IN (\(schutzListe))")
                let prot0 = zahl(db, "SELECT count(*) FROM aenderungsprotokoll WHERE feld='ordner'")
                let nv = try db.nichtVerkaufteVorschau(ausgenommen: geschuetzt), es = try db.einsortierenVorschau(ausgenommen: geschuetzt)
                let n1 = nv.jeOrdner.reduce(0) { $0 + $1.1 }, n2 = es.jeZiel.reduce(0) { $0 + $1.1 }
                let soll2 = zahl(db, """
                    SELECT count(*) FROM artikel a JOIN artikelgruppe g ON g.id=a.artikelgruppe_id WHERE a.ordner_id NOT IN (1,2,\(schutzListe))
                    AND COALESCE(a.finished,0)=1 AND (COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0) AND COALESCE(a.ende_angenommen,0)=0
                    AND (SELECT MIN(o.id) FROM ordner o WHERE o.name=g.name) IS NOT NULL AND a.ordner_id<>(SELECT MIN(o.id) FROM ordner o WHERE o.name=g.name)
                    """)
                pruefe(Int64(n2) == soll2, "AE1 Vorschau Einsortieren gleich Gegenabfrage: \(n2) Artikel in \(es.jeZiel.count) Ordner, ohne Ordner \(es.ohneOrdner.count) Preisgruppen")
                let m1 = try db.verschiebeNichtVerkaufte(ausgenommen: geschuetzt, ordnerNamen: namen)
                let m2 = try db.verschiebeVerkaufteInGruppenordner(ausgenommen: geschuetzt, ordnerNamen: namen)
                let nachNv = try db.nichtVerkaufteVorschau(ausgenommen: geschuetzt).jeOrdner.count, nachEs = try db.einsortierenVorschau(ausgenommen: geschuetzt).jeZiel.count
                pruefe(m1 == n1 && m2 == n2 && nachNv == 0 && nachEs == 0, "AE2 ausgeführt: \(m1) nach Gelöschte Objekte, \(m2) einsortiert; danach nichts mehr offen")
                pruefe(zahl(db, "SELECT count(*) FROM artikel") == gesamt0 && zahl(db, "SELECT count(*) FROM artikel WHERE ordner_id IN (\(schutzListe))") >= schutz0,
                       "AE3 keine Artikel verloren (\(gesamt0)), Ordner mit Schloss nicht geleert (vorher \(schutz0))")
                pruefe(zahl(db, "SELECT count(*) FROM aenderungsprotokoll WHERE feld='ordner'") - prot0 == Int64(m2), "AE4 jedes Einsortieren im Änderungsprotokoll")
                let zweimal = try db.verschiebeVerkaufteInGruppenordner(ausgenommen: geschuetzt, ordnerNamen: namen)
                pruefe(zweimal == 0, "AE5 zweiter Lauf verschiebt nichts mehr")
            } catch { pruefe(false, "AE Abbruch: \(error.localizedDescription)") }

            // ---------- SA: alte Sicherungen aufräumen (22.11.2026) ----------
            print("== SA Sicherungen aufbewahren")
            do {
                let fm = FileManager.default
                let o = NSTemporaryDirectory() + "lotscout_sa_\(ProcessInfo.processInfo.processIdentifier)"
                try fm.createDirectory(atPath: o, withIntermediateDirectories: true)
                func lege(_ name: String, _ tageAlt: Double, ordner: Bool = false) throws {
                    let p = o + "/" + name
                    if ordner { try fm.createDirectory(atPath: p, withIntermediateDirectories: true); try Data([1]).write(to: URL(fileURLWithPath: p + "/" + Gesamtsicherung.inhaltDatei)) } else { try Data([1]).write(to: URL(fileURLWithPath: p)) }
                    let d = Date().addingTimeInterval(-tageAlt * 86400)
                    try fm.setAttributes([.creationDate: d, .modificationDate: d], ofItemAtPath: p)
                }
                try lege("LotScout_Sicherung_alt1.sqlite", 3); try lege("LotScout_Sicherung_alt2.sqlite", 2); try lege("LotScout_Sicherung_neu.sqlite", 0)
                try lege("LotScout_Gesamtsicherung_alt", 5, ordner: true); try lege("LotScout_Gesamtsicherung_neu", 0, ordner: true)
                try lege("LotScout_vor_Update_alt.sqlite", 4); try lege("LotScout_vor_Update_neu.sqlite", 0)
                try lege("Eigene_Notiz.sqlite", 9); try lege("LotScout_Sicherung_falsche_Endung.txt", 9)
                let w1 = SicherungsAufbewahrung.aufraeumen(ordner: o, art: .datenbank, behalten: 1, papierkorb: false)
                let w2 = SicherungsAufbewahrung.aufraeumen(ordner: o, art: .gesamt, behalten: 1, papierkorb: false)
                let w3 = SicherungsAufbewahrung.aufraeumen(ordner: o, art: .vorUpdate, papierkorb: false)
                let rest = Set((try? fm.contentsOfDirectory(atPath: o)) ?? [])
                pruefe(Set(w1) == ["LotScout_Sicherung_alt1.sqlite", "LotScout_Sicherung_alt2.sqlite"] && Set(w2) == ["LotScout_Gesamtsicherung_alt"] && w3 == ["LotScout_vor_Update_alt.sqlite"],
                       "SA1 je Art nur die neueste behalten: weg \(w1.count + w2.count + w3.count)")
                pruefe(rest == ["LotScout_Sicherung_neu.sqlite", "LotScout_Gesamtsicherung_neu", "LotScout_vor_Update_neu.sqlite", "Eigene_Notiz.sqlite", "LotScout_Sicherung_falsche_Endung.txt"],
                       "SA2 neueste und fremde Dateien bleiben: \(rest.sorted().joined(separator: ", "))")
                try lege("LotScout_Sicherung_mitte.sqlite", 1)
                let w4 = SicherungsAufbewahrung.aufraeumen(ordner: o, art: .datenbank, behalten: 2, papierkorb: false)
                pruefe(w4.isEmpty, "SA3 Einstellung 2: zwei Datenbanksicherungen bleiben")
                // SA4: unfertige neuere Gesamtsicherung (ohne Inhalt.txt) zählt nicht; die fertige bleibt, die unfertige wird nicht angefasst
                let unfertig = o + "/LotScout_Gesamtsicherung_unfertig"
                try fm.createDirectory(atPath: unfertig, withIntermediateDirectories: true)
                try Data([1]).write(to: URL(fileURLWithPath: unfertig + "/Datenbank.sqlite"))
                let w5 = SicherungsAufbewahrung.aufraeumen(ordner: o, art: .gesamt, behalten: 1, papierkorb: false)
                pruefe(w5.isEmpty && fm.fileExists(atPath: o + "/LotScout_Gesamtsicherung_neu") && fm.fileExists(atPath: unfertig),
                       "SA4 unfertige Gesamtsicherung zählt nicht: fertige bleibt, unfertige unberührt (weg: \(w5))")
                try? fm.removeItem(atPath: o)
            } catch { pruefe(false, "SA Abbruch: \(error.localizedDescription)") }

            // ---------- SV: Datenbank bei Updates behalten (22.11.2026) ----------
            print("== SV Schemastand und Update")
            let svOrdner = NSTemporaryDirectory() + "lotscout_sv_\(ProcessInfo.processInfo.processIdentifier)"
            do {
                let svPfad = svOrdner + "/alt.sqlite"
                try NeueDatenbank.anlegen(svPfad)
                do {
                    let neu = try Datenbank(pfad: svPfad)
                    pruefe(neu.schemaStand() == Datenbank.schemaVersion, "SV1 neue Datenbank bekommt Schemastand \(Datenbank.schemaVersion), Ist \(neu.schemaStand())")
                    // Alte Fassung simulieren: ein Artikel, Stand 0, eine später ergänzte Spalte fehlt noch
                    try neu.ausfuehren("INSERT INTO artikel (article_no, ordner_id, article_name) VALUES ('SV-1', 1, 'Testartikel SV')")
                    try neu.ausfuehren("ALTER TABLE ordner DROP COLUMN aufraeumen_schutz")
                    try neu.ausfuehren("PRAGMA user_version = 0")
                }
                let jetzt = try Datenbank(pfad: svPfad)
                let sicherungen = ((try? FileManager.default.contentsOfDirectory(atPath: svOrdner + "/Sicherungen")) ?? []).filter { $0.hasPrefix("LotScout_vor_Update_Schema0") }
                var spalte = false
                _ = try? jetzt.abfrage("PRAGMA table_info(ordner)") { st in if Datenbank.text(st, 1) == "aufraeumen_schutz" { spalte = true } }
                pruefe(sicherungen.count == 1, "SV2 vor dem Anheben Sicherung angelegt: \(sicherungen.first ?? "keine")")
                pruefe(jetzt.schemaStand() == Datenbank.schemaVersion && spalte && zahl(jetzt, "SELECT count(*) FROM artikel WHERE article_no='SV-1'") == 1,
                       "SV3 angehoben, fehlende Spalte ergänzt, Artikel erhalten")
                if let s = sicherungen.first, let alt = try? Datenbank(pfad: svOrdner + "/Sicherungen/" + s, nurLesen: true) {
                    pruefe(zahl(alt, "SELECT count(*) FROM artikel WHERE article_no='SV-1'") == 1, "SV4 Sicherung enthält den Artikel")
                }
                try jetzt.ausfuehren("PRAGMA user_version = 99")
                let vorher = try Data(contentsOf: URL(fileURLWithPath: svPfad))
                do { _ = try Datenbank(pfad: svPfad); pruefe(false, "SV5 neuere Datenbank wurde geöffnet") }
                catch { pruefe((try? Data(contentsOf: URL(fileURLWithPath: svPfad))) == vorher, "SV5 neuere Datenbank (Stand 99) abgelehnt und unverändert: \(error.localizedDescription.prefix(60))") }
            } catch { pruefe(false, "SV Abbruch: \(error.localizedDescription)") }
            try? FileManager.default.removeItem(atPath: svOrdner)

            // ---------- ZU: Zustand einheitlich (22.11.2026 abends) ----------
            print("== ZU Zustand")
            pruefe(EbayClient.zustandCode("1000") == 1 && EbayClient.zustandCode("1500") == 1 && EbayClient.zustandCode("2010") == 2
                   && EbayClient.zustandCode("3000") == 2 && EbayClient.zustandCode("5000") == 2 && EbayClient.zustandCode("7000") == 11
                   && EbayClient.zustandCode(nil) == nil, "ZU1 eBay conditionId: 1000/1500 Neu, 2010/3000/5000 Gebraucht, 7000 Ersatzteil, fehlend leer")
            let zuOrdner = NSTemporaryDirectory() + "lotscout_zu_\(ProcessInfo.processInfo.processIdentifier)"
            do {
                let zuPfad = zuOrdner + "/zu.sqlite"
                try NeueDatenbank.anlegen(zuPfad)
                do {
                    let d = try Datenbank(pfad: zuPfad)
                    for (i, c) in [0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11].enumerated() {
                        try d.ausfuehren("INSERT INTO artikel (article_no, ordner_id, article_name, condition) VALUES ('ZU-\(i)', 1, 'Test', \(c))")
                    }
                    try d.ausfuehren("PRAGMA user_version = 1")
                }
                let d = try Datenbank(pfad: zuPfad)
                var w: [String: String] = [:]
                _ = try? d.abfrage("SELECT article_no, COALESCE(CAST(condition AS TEXT),'leer') FROM artikel") { st in w[Datenbank.text(st, 0) ?? ""] = Datenbank.text(st, 1) }
                let soll = ["ZU-0": "leer", "ZU-1": "1", "ZU-2": "2", "ZU-3": "2", "ZU-4": "1", "ZU-5": "2", "ZU-6": "2", "ZU-7": "2", "ZU-8": "2", "ZU-9": "2", "ZU-10": "11"]
                pruefe(w == soll, "ZU2 alte Codes vereinheitlicht (0 leer, 4 Neu, 3/6/7/8/9/10 Gebraucht, 1/2/11 bleiben): \(w == soll ? "ja" : "\(w)")")
                pruefe(d.schemaStand() == Datenbank.schemaVersion, "ZU3 Schemastand \(Datenbank.schemaVersion)")
                pruefe(zahl(db, "SELECT count(*) FROM artikel WHERE condition IS NOT NULL AND condition NOT IN (1,2,11)") == 0,
                       "ZU4 Prüfkopie: nur noch Neu, Gebraucht, Ersatzteil oder leer")
            } catch { pruefe(false, "ZU Abbruch: \(error.localizedDescription)") }
            try? FileManager.default.removeItem(atPath: zuOrdner)

            // ---------- NA: eBay 404, als beendet annehmen (28.11.2026, Fall <Artikelnummer>) ----------
            print("== NA eBay nicht abrufbar")
            do {
                let j = Date(), tag = 86400.0
                let f = { (t: Double, o: String, g: Int) in EbayClient.nichtAbrufbarBeendet(ende: j.addingTimeInterval(-t * tag), kaufoptionen: o, schonGeschoben: g, jetzt: j) }
                pruefe(f(84, "FIXED_PRICE", 0) && f(32, "FIXED_PRICE,BEST_OFFER", 0) && f(40, "FIXED_PRICE,SHOP", 0),
                       "NA1 Festpreis, Ende 32 bis 84 Tage vorbei: als beendet angenommen")
                pruefe(!f(84, "AUCTION", 0) && !f(84, "FIXED_PRICE,AUCTION", 0) && !f(84, "", 0),
                       "NA2 Auktion, Auktion mit Sofortkauf, unbekannt, 84 Tage: noch nicht angenommen (Regel 90 Tage)")
                pruefe(!f(20, "FIXED_PRICE", 0) && !f(30.9, "FIXED_PRICE", 0), "NA3 Festpreis unter 31 Tage: nicht angenommen (wird weitergeschoben)")
                pruefe(f(91, "AUCTION", 0) && f(91, "", 0) && f(1, "AUCTION", 3) && !f(-5, "FIXED_PRICE", 0),
                       "NA4 bisherige Regeln: über 90 Tage, dreimal geschoben; Ende in der Zukunft nie")
                let za = (try? db.artikel(wo: "a.auction_type=3 AND a.kaufoptionen IS NULL", ordnerNamen: [:]))?.first
                pruefe(za?.kaufoptionen == "FIXED_PRICE" && EbayClient.nichtAbrufbarBeendet(ende: j.addingTimeInterval(-84 * tag), kaufoptionen: za?.kaufoptionen ?? "", schonGeschoben: 0, jetzt: j),
                       "NA5 BayWotch-Artikel Typ 3 ohne Kaufoptionen (\(za?.nummer ?? "keiner")) gilt beim Laden als Festpreis: \(za?.kaufoptionen ?? "-")")
            }

            // ---------- VB: verwaiste Bilder und Bilder in Gelöschte Objekte/Ignorieren beim Beenden (28.11.2026) ----------
            print("== VB Bilder aufräumen")
            do {
                // VB1 alte gespeicherte Einstellungen ohne die neuen Schlüssel behalten ihre Werte
                let alt = #"{"beendeteIgnorierte":false,"beschreibungenIgnorierte":true,"geloeschteLeeren":true,"komprimieren":false,"neuFlag":true}"#
                let o1 = try? JSONDecoder().decode(AufraeumOptionen.self, from: Data(alt.utf8))
                pruefe(o1 != nil && o1!.beendeteIgnorierte == false && o1!.komprimieren == false && o1!.geloeschteLeeren && !o1!.verwaisteBilder && !o1!.bilderGeloeschteIgnorieren,
                       "VB1 alte Einstellungen bleiben, neue Schalter Vorgabe aus")
                // VB2 Erkennung verwaister Dateien in einem Testordner
                let vbOrdner = NSTemporaryDirectory() + "lotscout_vb_\(ProcessInfo.processInfo.processIdentifier)"
                let fm = FileManager.default
                try? fm.removeItem(atPath: vbOrdner); try fm.createDirectory(atPath: vbOrdner + "/neu", withIntermediateDirectories: true)
                try fm.createDirectory(atPath: vbOrdner + "/pics", withIntermediateDirectories: true)
                let vorhanden = text(db, "SELECT article_no FROM artikel LIMIT 1") ?? ""
                // "Be.jpg" gehört zu einem echten BayWotch-Artikel mit Nummer "Be" (Befund 28.11.2026), "Xyz.jpg" zu keinem
                let mitBe = (try? db.alleArtikelnummern())?.contains("Be") ?? false
                for n in ["\(vorhanden).jpg", "999999999999.png", "Xyz.jpg", ".DS_Store", "notiz.txt"] + (mitBe ? ["Be.jpg"] : []) { fm.createFile(atPath: vbOrdner + "/neu/" + n, contents: Data([1])) }
                fm.createFile(atPath: vbOrdner + "/pics/888888888888.jpg", contents: Data([1]))
                let alle = try db.alleArtikelnummern()
                let b = Bilder(ordner: URL(fileURLWithPath: vbOrdner + "/pics"), zusatz: URL(fileURLWithPath: vbOrdner + "/neu"))
                let v = b.verwaisteDateien(artikel: alle)
                pruefe(!vorhanden.isEmpty && v == ["999999999999.png", "Xyz.jpg"], "VB2 verwaist nur Bilddateien ohne Artikel im eigenen Ordner (Be.jpg mit Artikel \"Be\" bleibt), pics und Nicht-Bilder unberührt: \(v)")
                pruefe(b.verwaisteDateien(artikel: []).isEmpty, "VB3 leere Datenbank: nichts gilt als verwaist (Schutz)")
                let gleich = Bilder(ordner: URL(fileURLWithPath: vbOrdner + "/neu"), zusatz: URL(fileURLWithPath: vbOrdner + "/neu"))
                pruefe(gleich.verwaisteDateien(artikel: alle).isEmpty, "VB4 eigener Ordner gleich BayWotch-Ordner: nichts (Schutz)")
                pruefe(Bilder.verwaistZuViele(218, gesamt: 36057) == false && Bilder.verwaistZuViele(30000, gesamt: 36057) && Bilder.verwaistZuViele(60, gesamt: 80) == false,
                       "VB5 Schutzgrenze: 218 von 36.057 erlaubt, 30.000 von 36.057 gesperrt, kleine Ordner bis 100 erlaubt")
                try? fm.removeItem(atPath: vbOrdner)
                // VB6 Bilder der Artikel in Gelöschte Objekte und Ignorieren: Artikel bleiben, pic_saved 0
                _ = try db.abfrage("UPDATE artikel SET pic_saved=1 WHERE article_no IN (SELECT article_no FROM artikel WHERE ordner_id IN (1,2) LIMIT 3)")
                let artikelVor = zahl(db, "SELECT COUNT(*) FROM artikel")
                let inBeiden = zahl(db, "SELECT COUNT(*) FROM artikel WHERE ordner_id IN (1,2)")
                let nur = AufraeumOptionen(beendeteIgnorierte: false, beschreibungenIgnorierte: false, geloeschteLeeren: false, komprimieren: false, neuFlag: false,
                                           verwaisteBilder: false, bilderGeloeschteIgnorieren: true)
                let nummern = try db.aufraeumBildNummern(nur, jetzt: Datenbank.jetzt)
                let teile = try db.aufraeumen(nur, jetzt: Datenbank.jetzt)
                pruefe(Int64(nummern.count) == inBeiden && zahl(db, "SELECT COUNT(*) FROM artikel") == artikelVor
                       && zahl(db, "SELECT COUNT(*) FROM artikel WHERE ordner_id IN (1,2) AND pic_saved=1") == 0,
                       "VB6 \(nummern.count) Bildnummern aus Gelöschte Objekte und Ignorieren, Artikel bleiben (\(artikelVor)), pic_saved dort 0: \(teile.joined(separator: ", "))")
            } catch { pruefe(false, "VB Abbruch: \(error.localizedDescription)") }

            // ---------- TR, EX: Transaktionen und CSV-Export (22.11.2026) ----------
            print("== TR Transaktionen, EX Export")
            let trNr = text(db, "SELECT article_no FROM transaktion GROUP BY article_no ORDER BY COUNT(*) DESC LIMIT 1") ?? ""
            let tr = db.transaktionen(trNr)
            pruefe(!trNr.isEmpty && Int64(tr.count) == zahl(db, "SELECT COUNT(*) FROM transaktion WHERE article_no=?", [.text(trNr)]) && tr.first?.preisE4 != nil,
                   "TR1 Artikel \(trNr): \(tr.count) Transaktionen gelesen, sortiert ab \(tr.first?.kaufdatum ?? "-")")
            pruefe(db.transaktionen("000000000000").isEmpty, "TR2 Artikel ohne Transaktionen: leer")
            let sp = CSVExport.felder(ArtikelListe.spalten(waehrungen: z.waehrungen))
            pruefe(!sp.contains { $0.id == "daten" || $0.id == "merker" } && sp.contains { $0.id == "nummer" }, "EX1 Felder ohne Symbolspalten Daten und Merker: \(sp.count) Felder")
            if let zl = (try? db.artikel(wo: "a.article_no='\(trNr)'", ordnerNamen: [:]))?.first {
                var t = zl; t.notiz = "Notiz; mit \"Anführung\"\nZeile 2"
                let wahl = sp.filter { ["nummer", "titel", "notiz", "status"].contains($0.id) }
                let csv = CSVExport.text([t], wahl, nummerAlsText: true)
                let zeilen = csv.components(separatedBy: "\r\n")
                pruefe(zeilen.first == wahl.map(\.titel).joined(separator: ";"), "EX2 Kopfzeile: \(zeilen.first ?? "-")")
                pruefe(csv.contains("=\"\(trNr)\"") && csv.contains("\"Notiz; mit \"\"Anführung\"\"\nZeile 2\""), "EX3 Nummer als Text, Feld mit Semikolon, Anführung und Zeilenumbruch maskiert")
                let datei = NSTemporaryDirectory() + "lotscout_ex_\(ProcessInfo.processInfo.processIdentifier).csv"
                try CSVExport.schreiben(csv, nach: URL(fileURLWithPath: datei))
                let d = try Data(contentsOf: URL(fileURLWithPath: datei)); try? FileManager.default.removeItem(atPath: datei)
                pruefe(d.prefix(3) == Data([0xEF, 0xBB, 0xBF]) && String(data: d.dropFirst(3), encoding: .utf8) == csv, "EX4 Datei mit UTF-8-BOM, Inhalt gleich")
                if let vs = ArtikelListe.spalten(waehrungen: [:]).first(where: { $0.id == "versand" }), let zeile = (try? db.artikel(wo: "a.article_no=(SELECT article_no FROM artikel WHERE shipping_cost=0 AND COALESCE(shipping_to,0)<>-3 LIMIT 1)", ordnerNamen: [:]))?.first {
                    let w = CSVExport.wert(vs, zeile, nummerAlsText: true)
                    pruefe(!w.contains("📦") && !w.contains("🚗"), "EX5 Versand ohne Symbol: \(w)")
                }
            } else { pruefe(false, "EX2 Testartikel \(trNr) nicht lesbar") }

            // ---------- VG, BP: Varianten-Mengen und eBay-Bildplatzhalter (22.11.2026) ----------
            print("== VG Varianten, BP Bildplatzhalter")
            func variante(_ v: Int?, _ f: Int?, _ st: String) -> [String: Any] {
                var e: [String: Any] = ["estimatedAvailabilityStatus": st]; if let v { e["estimatedSoldQuantity"] = v }; if let f { e["estimatedAvailableQuantity"] = f }
                return ["estimatedAvailabilities": [e]]
            }
            let vs = [variante(2, 1, "IN_STOCK"), variante(5, 4, "IN_STOCK"), variante(1, 0, "OUT_OF_STOCK")]
            pruefe(EbayClient.variantenSumme(vs, "estimatedSoldQuantity") == 8 && EbayClient.variantenSumme(vs, "estimatedAvailableQuantity") == 5,
                   "VG1 verkauft und verfügbar als Summe über alle Varianten (8 und 5, wie <Artikelnummer>)")
            pruefe(EbayClient.variantenSumme([variante(nil, nil, "IN_STOCK")], "estimatedSoldQuantity") == nil, "VG2 ohne Angaben: nil (alter Wert bleibt)")
            func jpeg(_ b: Int, _ h: Int) -> (Data, NSImage) {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: b, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                let d = rep.representation(using: .jpeg, properties: [:])!
                return (d, NSImage(data: d)!)
            }
            let klein = jpeg(80, 80), gross = jpeg(400, 300)
            pruefe(!EbayBild.istPlatzhalter(klein.0, klein.1), "BP1 beliebiges Bild 80 x 80 unter 2.000 Byte ist kein Platzhalter (\(klein.0.count) Byte)")
            pruefe(!EbayBild.istPlatzhalter(gross.0, gross.1), "BP2 400 x 300 Pixel ist kein Platzhalter")
            // Optionale Prüfdateien (Startargument -bildprobe <Ordner>): platzhalter.jpg und echte kleine Fotos *.jpg
            if let i = CommandLine.arguments.firstIndex(of: "-bildprobe"), i + 1 < CommandLine.arguments.count {
                let ordner = CommandLine.arguments[i + 1]
                let dateien = ((try? FileManager.default.contentsOfDirectory(atPath: ordner)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
                for d in dateien {
                    guard let daten = FileManager.default.contents(atPath: ordner + "/" + d) else { continue }
                    let soll = d.hasPrefix("platzhalter")
                    pruefe(EbayBild.istPlatzhalter(daten) == soll, "BP3 \(d) (\(daten.count) Byte): Soll \(soll ? "Platzhalter" : "echtes Bild"), Ist \(EbayBild.istPlatzhalter(daten) ? "Platzhalter" : "echtes Bild")")
                }
            }

            // ---------- PH: Preis- und Mengenhistorie für alle Angebote (27.12.2026) ----------
            print("== PH Historie mit Geboten")
            let phOrdner = NSTemporaryDirectory() + "lotscout_ph_\(ProcessInfo.processInfo.processIdentifier)"
            do {
                let phPfad = phOrdner + "/ph.sqlite"
                try NeueDatenbank.anlegen(phPfad)
                func tr(_ nr: String, _ opt: String, gebot: Int64 = 0, sofort: Int64 = 0, gebote: Int = 0, frei: Int? = nil, verkauft: Int? = nil) -> Treffer {
                    var t = Treffer(nummer: nr, titel: "Test " + nr, gebotE4: gebot, sofortE4: sofort, waehrung: "EUR", gebote: gebote,
                                    ende: "2099-01-01 12:00:00", start: "2026-12-01 12:00:00", verkaeufer: "", verkaeuferBewertung: nil, bildURL: nil,
                                    versandE4: nil, kaufoptionen: opt, zustand: nil, webURL: nil, land: nil)
                    t.verfuegbar = frei; t.verkauft = verkauft; return t
                }
                do {
                    let d = try Datenbank(pfad: phPfad)
                    func zeilen(_ nr: String) -> [String] {
                        d.preisMengenHistorie(nr).map { h in [h.waehrung ?? "-"] .joined() + "|" + [h.preisE4, h.gebotE4, h.gebote, h.angeboten, h.verkauft].map { $0.map(String.init) ?? "-" }.joined(separator: "|") }
                    }
                    func soll(_ nr: String, _ s: [String], _ text: String) { let i = zeilen(nr); pruefe(i == s, "\(text): Ist \(i)") }
                    _ = try d.speichere([tr("900000000001", "AUCTION", gebot: 10000, frei: 1, verkauft: 0)], inOrdner: 1, beobachten: false)
                    soll("900000000001", ["EUR|-|10000|0|1|0"], "PH1 neue Auktion: erster Stand mit Gebot und 0 Geboten")
                    try d.auffrischen(tr("900000000001", "AUCTION", gebot: 25000, gebote: 2))
                    try d.auffrischen(tr("900000000001", "AUCTION", gebot: 25000, gebote: 2))
                    soll("900000000001", ["EUR|-|10000|0|1|0", "EUR|-|25000|2|1|0"], "PH2 neues Gebot: eine vollständige Zeile, ohne Änderung keine weitere")
                    _ = try d.speichere([tr("900000000002", "FIXED_PRICE", sofort: 500000, frei: 5, verkauft: 1)], inOrdner: 1, beobachten: false)
                    try d.auffrischen(tr("900000000002", "FIXED_PRICE", sofort: 450000))
                    soll("900000000002", ["EUR|500000|-|-|6|1", "EUR|450000|-|-|6|1"], "PH3 Festpreis: neuer Preis, Stückzahlen stehen mit in der Zeile, Gebote leer")
                    _ = try d.speichere([tr("900000000003", "FIXED_PRICE,AUCTION", gebot: 10000, sofort: 90000, frei: 1, verkauft: 0)], inOrdner: 1, beobachten: false)
                    for _ in 1...2 { try d.auffrischen(tr("900000000003", "AUCTION", gebot: 11000, gebote: 1)) }
                    soll("900000000003", ["EUR|90000|10000|0|1|0", "EUR|-|11000|1|1|0"], "PH4 Auktion mit Sofortkauf: Sofortkaufpreis fällt nach dem ersten Gebot weg, nur eine Zeile")
                    try d.abfrage("DELETE FROM preis_menge_historie WHERE article_no='900000000002'")
                    try d.auffrischen(tr("900000000002", "FIXED_PRICE", sofort: 450000))
                    soll("900000000002", ["EUR|450000|-|-|6|1"], "PH5 Artikel ohne eigenen Stand: einmal voller Stand auch ohne Änderung")
                    try d.abfrage("DELETE FROM preis_menge_historie WHERE article_no='900000000001'")
                    try d.auffrischen(tr("900000000001", "AUCTION", gebot: 30000, gebote: 3))
                    pruefe(Set(zeilen("900000000001")) == ["EUR|-|25000|2|1|0", "EUR|-|30000|3|1|0"], "PH6 erster erkannter Wechsel: alter und neuer Stand vollständig: Ist \(zeilen("900000000001"))")
                    _ = try d.speichere([tr("900000000004", "FIXED_PRICE", sofort: 70000)], inOrdner: 1, beobachten: false)
                    try d.auffrischen(tr("900000000004", "FIXED_PRICE", sofort: 70000, frei: 3, verkauft: 2))
                    soll("900000000004", ["EUR|70000|-|-|5|2"], "PH9 Suchtreffer ohne Stückzahlen: erste Zeile wird vervollständigt, keine zweite")
                    try d.abfrage("UPDATE preis_menge_historie SET menge_angeboten=NULL, menge_verkauft=NULL, zeitpunkt='2026-12-01 10:00:00' WHERE article_no='900000000004'")
                    try d.auffrischen(tr("900000000004", "FIXED_PRICE", sofort: 70000, frei: 3, verkauft: 2))
                    soll("900000000004", ["EUR|70000|-|-|-|-", "EUR|70000|-|-|5|2"], "PH10 Stückzahlen erst viel später bekannt: eigene Zeile")
                    // Schemastand 2 simulieren: Spalten fehlen
                    try d.ausfuehren("ALTER TABLE preis_menge_historie DROP COLUMN gebot_e4; ALTER TABLE preis_menge_historie DROP COLUMN gebote; PRAGMA user_version = 2")
                }
                let d = try Datenbank(pfad: phPfad)
                let gesichert = ((try? FileManager.default.contentsOfDirectory(atPath: phOrdner + "/Sicherungen")) ?? []).filter { $0.hasPrefix("LotScout_vor_Update_Schema2") }
                pruefe(d.schemaStand() == Datenbank.schemaVersion && gesichert.count == 1 && d.preisMengenHistorie("900000000001").count == 2,
                       "PH7 Schemastand 2 angehoben auf \(d.schemaStand()), Sicherung angelegt, Historie erhalten")
                try d.auffrischen(tr("900000000001", "AUCTION", gebot: 30000, gebote: 3))
                pruefe(d.preisMengenHistorie("900000000001").last?.gebote == 3, "PH8 nach dem Update: Gebote werden nachgetragen")
            } catch { pruefe(false, "PH Abbruch: \(error)") }
            try? FileManager.default.removeItem(atPath: phOrdner)

            // ---------- RM: Rechtsklick-Menü der Artikelliste (27.12.2026) ----------
            print("== RM Rechtsklick-Menü")
            do {
                let merk = (z.modus, z.lokal, z.auswahl, z.treffer, z.gewaehlterOrdner)
                var nummern: [String] = []
                _ = try? db.abfrage("SELECT article_no FROM artikel WHERE ordner_id NOT IN (1,2) AND artikelgruppe_id IS NOT NULL ORDER BY article_no LIMIT 2") { st in nummern.append(Datenbank.text(st, 0) ?? "") }
                guard nummern.count == 2 else { throw Datenbank.Fehler("keine Testartikel") }
                z.ordner = (try? db.ordner()) ?? z.ordner
                z.lokal = try db.artikel(nummern: nummern, ordnerNamen: z.ordnerNamen); z.modus = .lokal
                func an(_ m: NSMenu, _ t: String) -> Bool? { m.items.first { $0.title.hasPrefix(t) }?.isEnabled }
                func waehle(_ m: NSMenu?, _ t: String) { (m?.items.first { $0.title.hasPrefix(t) } as? AktionsEintrag)?.ausfuehren() }
                let n1 = nummern[0]
                z.auswahl = [n1]
                var m = ArtikelMenue.menue(z, angeklickt: n1)
                pruefe(["Bei eBay", "Preis- und", "Transaktionen", "Notiz", "Preisgruppe", "In Ordner", "Artikel ignorieren", "Löschen", "Exportieren"].allSatisfy { an(m, $0) == true } && an(m, "Alle speichern") == nil,
                       "RM1 ein gespeicherter Artikel: alle Einträge aktiv, kein Speichern (\(m.items.filter { !$0.isSeparatorItem }.count) Einträge)")
                z.auswahl = Set(nummern); m = ArtikelMenue.menue(z, angeklickt: n1)
                pruefe(m.items[0].title == "2 Artikel markiert" && an(m, "Preis- und") == false && an(m, "Transaktionen") == false && an(m, "Notiz") == false && an(m, "Löschen") == true,
                       "RM2 zwei Artikel: Historie, Transaktionen und Notiz grau")
                func ordnerTitel(_ m: NSMenu) -> Int { m.items.reduce(0) { $0 + ($1.submenu.map { ordnerTitel($0) } ?? ($1.isSeparatorItem ? 0 : 1)) } }
                let om = ArtikelMenue.ordnerMenue(z), sollOrdner = z.ordner.filter { !$0.istSystem }.count
                pruefe(ordnerTitel(om) == sollOrdner, "RM3 Untermenü Ordner enthält jeden Ordner genau einmal: Soll \(sollOrdner), Ist \(ordnerTitel(om))")
                let beob = { zahl(db, "SELECT COALESCE(watch,0) FROM artikel WHERE article_no=?", [.text(n1)]) }
                z.auswahl = [n1]; m = ArtikelMenue.menue(z, angeklickt: n1)
                let b0 = beob(); waehle(m, b0 == 1 ? "Nicht mehr beobachten" : "Beobachten")
                pruefe(beob() == 1 - b0, "RM4 Beobachten über das Menü: vorher \(b0), nachher \(beob())")
                waehle(m.items.first { $0.title == "Preisgruppe" }?.submenu, "Entfernen")
                pruefe(zahl(db, "SELECT COUNT(*) FROM artikel WHERE article_no=? AND artikelgruppe_id IS NULL", [.text(n1)]) == 1, "RM5 Preisgruppe entfernen über das Menü")
                // erster Ordner der obersten Ebene ohne Unterordner, der nicht der jetzige ist
                let jetzt = zahl(db, "SELECT ordner_id FROM artikel WHERE article_no=?", [.text(n1)])
                let ziel = ArtikelMenue.ordnerMenue(z).items.first { i in i.submenu == nil && i.isEnabled && z.ordner.contains { $0.name == i.title && $0.id != jetzt } }
                z.auswahl = [n1]; (ziel as? AktionsEintrag)?.ausfuehren()
                let nachher = zahl(db, "SELECT ordner_id FROM artikel WHERE article_no=?", [.text(n1)])
                pruefe(ziel != nil && nachher != jetzt && z.ordnerNamen[nachher] == ziel?.title, "RM6 Verschieben über das Menü: von \(z.ordnerNamen[jetzt] ?? "?") nach \(z.ordnerNamen[nachher] ?? "?"), gewählt \(ziel?.title ?? "keiner")")
                // Suchtreffer: ungespeichert
                z.treffer = [Zeile(nummer: "900000000099", titel: "Test", ende: "2099-01-01 12:00:00", gebotE4: 0, sofortE4: 10000, waehrungId: 7, gebote: 0, beobachtet: false,
                                   bildURL: nil, verkaeufer: "x", versandE4: nil, beendet: false, kaufoptionen: "FIXED_PRICE", gespeichertIn: nil, aktualisiert: nil, istTreffer: true)]
                z.modus = .treffer; z.auswahl = ["900000000099"]; z.gewaehlterOrdner = 6
                m = ArtikelMenue.menue(z, angeklickt: "900000000099")
                pruefe(m.items[0].title.hasPrefix("Speichern in") && m.items[0].isEnabled && an(m, "Alle speichern") == true && an(m, "Löschen") == false && an(m, "Notiz") == false && an(m, "Preisgruppe") == false,
                       "RM7 Suchtreffer: \(m.items[0].title) zuerst; Löschen, Notiz und Preisgruppe grau")
                (z.modus, z.lokal, z.auswahl, z.treffer, z.gewaehlterOrdner) = merk
            } catch { pruefe(false, "RM Abbruch: \(error)") }

            // ---------- OZ: Ordner mit der Maus verschieben (27.12.2026) ----------
            print("== OZ Ordner ziehen")
            do {
                let a = try db.neuerOrdner(name: "ZZ Ziehtest A", ueberordner: nil), b = try db.neuerOrdner(name: "ZZ Ziehtest B", ueberordner: nil)
                let a1 = try db.neuerOrdner(name: "ZZ Ziehtest A1", ueberordner: a)
                z.ordner = try db.ordner()
                func stand(_ id: Int64) -> String { text(db, "SELECT COALESCE(ueberordner_id,0)||'/'||COALESCE(folder_level,0) FROM ordner WHERE id=?", [.int(id)]) ?? "-" }
                pruefe(!z.ordnerZielErlaubt(a, nach: a) && !z.ordnerZielErlaubt(a, nach: a1) && !z.ordnerZielErlaubt(a, nach: nil) && !z.ordnerZielErlaubt(a1, nach: a),
                       "OZ1 abgelehnt: auf sich selbst, in eigenen Unterordner, dorthin wo er schon liegt")
                pruefe(!z.ordnerZielErlaubt(a, nach: Datenbank.ordnerGeloescht) && !z.ordnerZielErlaubt(a, nach: Datenbank.ordnerIgnorieren) && !z.ordnerZielErlaubt(Datenbank.ordnerIgnorieren, nach: a),
                       "OZ2 abgelehnt: Systemordner als Ziel oder Quelle")
                let r1 = z.ordnerAblegen(a, auf: b)
                pruefe(r1 && stand(a) == "\(b)/1" && stand(a1) == "\(a)/2", "OZ3 A nach B: A \(stand(a)), Unterordner A1 geht mit \(stand(a1)); \(z.status)")
                let r2 = z.ordnerAblegen(a1, auf: nil)
                pruefe(r2 && stand(a1) == "0/0", "OZ4 A1 auf oberste Ebene: \(stand(a1)); \(z.status)")
                for o in [a1, a, b] { try db.abfrage("DELETE FROM ordner WHERE id=?", [.int(o)]) }
                z.ordner = try db.ordner()
            } catch { pruefe(false, "OZ Abbruch: \(error)") }

            // ---------- A: Teilliste bei "nur neu eingestellte" ----------
            print("== A Suchfortsetzung")
            if let oid = Int64(CommandLine.arguments.firstIndex(of: "-aordner").map { CommandLine.arguments[$0 + 1] } ?? "") {
                let vorher = "2026-11-08 00:00:00"
                try db.abfrage("UPDATE ordner SET last_scan=? WHERE id=?", [.text(vorher), .int(oid)])
                try db.abfrage("DELETE FROM suchmaske WHERE folder_id=? AND filter_name='max_hits'", [.int(oid)])
                try db.abfrage("INSERT INTO suchmaske (filter_name, filter_value, folder_id) VALUES ('max_hits','3',?)", [.int(oid)])
                z.ordner = (try? db.ordner()) ?? z.ordner
                let r1 = try await z.neueArtikelHinzufuegen(oid)
                let nach1 = text(db, "SELECT last_scan FROM ordner WHERE id=?", [.int(oid)])
                pruefe(nach1 == vorher, "A1 Max. Treffer 3, mehr Treffer bei eBay: letztes Einlesen bleibt \(vorher), Ist \(nach1 ?? "-") (Treffer \(r1?.treffer ?? -1))")
                print("   Ereignis: " + (text(db, "SELECT text FROM ereignisprotokoll WHERE art='Warnung' ORDER BY rowid DESC LIMIT 1") ?? "keins"))
                try db.abfrage("UPDATE suchmaske SET filter_value='0' WHERE folder_id=? AND filter_name='max_hits'", [.int(oid)])
                let beginn = Datenbank.jetzt
                z.ordner = (try? db.ordner()) ?? z.ordner
                let r2 = try await z.neueArtikelHinzufuegen(oid)
                let nach2 = text(db, "SELECT last_scan FROM ordner WHERE id=?", [.int(oid)]) ?? ""
                pruefe(nach2 >= beginn && nach2 <= Datenbank.jetzt, "A2 Vollständige Liste (\(r2?.treffer ?? -1) Treffer): letztes Einlesen = Beginn der Suche, Ist \(nach2), Beginn \(beginn)")
            } else { print("   übersprungen (ohne -aordner <id>)") }
        } catch { pruefe(false, "Abbruch: \(error)") }
        print(fehler == 0 ? "ERGEBNIS: alle Prüfungen OK" : "ERGEBNIS: \(fehler) Fehler")
        exit(fehler == 0 ? 0 : 1)
    }
}
