import Foundation
import SQLite3

/// Prüflauf für den Reiter Preisgruppen (14.11.2026). Läuft nur mit -pgtest und nur auf einer Datenbank-Kopie
/// (Startargument -datenbank <Pfad>); bricht ab, wenn die echte Prototyp-Datenbank geöffnet ist. Ergebnis in Testdaten/pgtest.txt.
enum PGTest {
    static func lauf(db: Datenbank, ordnerNamen: [Int64: String]) {
        var aus: [String] = []
        var fehler = 0
        func log(_ s: String) { aus.append(s); print(s) }
        func pruefe(_ ok: Bool, _ s: String) { if !ok { fehler += 1 }; log((ok ? "OK    " : "FEHLER ") + s) }
        func w(_ sql: String, _ p: [Datenbank.Wert] = []) -> String? { var r: String?; try? db.abfrage(sql, p) { st in r = Datenbank.text(st, 0) }; return r }
        func werte(_ nr: String) -> String { w("SELECT COALESCE(artikelgruppe_id,'-')||'|'||COALESCE(neupreis_e4,'-')||'|'||COALESCE(max_gebot_e4,'-')||'|'||ordner_id FROM artikel WHERE article_no=?", [.text(nr)]) ?? "?" }
        defer {
            log("Ergebnis: \(fehler) Fehler")
            try? aus.joined(separator: "\n").write(toFile: Pfade.projekt + "/Testdaten/pgtest.txt", atomically: true, encoding: .utf8)
        }
        guard Pfade.testErlaubt else { log("Abbruch: -pgtest nur mit -datenbank <Kopie>"); fehler += 1; return }
        log("Datenbank: \(Pfade.datenbank)")
        do {
            // a) Gruppe anlegen, doppelter Name wird abgelehnt
            let gid = try db.neuePreisgruppe("Testgruppe LotScout")
            var doppelt = false
            do { _ = try db.neuePreisgruppe("testgruppe lotscout") } catch { doppelt = true }
            pruefe(doppelt, "a) doppelter Gruppenname wird abgelehnt (Groß/klein egal)")
            // b) Gruppe speichern mit Preis 100, Max 80, Historie Preis 2024 = 90
            try db.speicherePreisgruppe(Preisgruppe(id: gid, name: "Testgruppe LotScout", preisE4: 1_000_000, maxE4: 800_000, anzahl: 0, ordnerId: nil),
                                        historie: [GruppenPreisStand(zeitraum: "Preis 2024", reihenfolge: 0, preisE4: 900_000), GruppenPreisStand(zeitraum: "Preis 2023", reihenfolge: 1, preisE4: nil)])
            let g = try db.preisgruppen().first { $0.id == gid }
            pruefe(g?.preisE4 == 1_000_000 && g?.maxE4 == 800_000, "b) Gruppe gespeichert: Preis \(PG.text(g?.preisE4)), Max \(PG.text(g?.maxE4))")
            let h = try db.preisHistorie(gid)
            pruefe(h.count == 1 && h[0].zeitraum == "Preis 2024" && h[0].preisE4 == 900_000, "b) Historie: \(h.map { "\($0.zeitraum)=\(PG.text($0.preisE4))" })")
            // b2) Währung und Bezeichnung des Vergleichspreises, Historie mit doppelter oder fehlender Bezeichnung wird abgelehnt
            try db.speicherePreisgruppe(Preisgruppe(id: gid, name: "Testgruppe LotScout", preisE4: 1_000_000, maxE4: 800_000, anzahl: 0, ordnerId: nil, waehrung: "GBP", bezeichnung: "Preis 2025"),
                                        historie: try db.preisHistorie(gid))
            let gb = try db.preisgruppen().first { $0.id == gid }
            pruefe(gb?.waehrung == "GBP" && gb?.bezeichnung == "Preis 2025", "b2) Währung \(gb?.waehrung ?? "-"), Bezeichnung \(gb?.bezeichnung ?? "-") gespeichert")
            var doppelHist = false, ohneName = false
            do { try db.speicherePreisgruppe(gb!, historie: [GruppenPreisStand(zeitraum: "Preis 2024", reihenfolge: 0, preisE4: 1), GruppenPreisStand(zeitraum: "preis 2024 ", reihenfolge: 1, preisE4: 2)]) } catch { doppelHist = true }
            do { try db.speicherePreisgruppe(gb!, historie: [GruppenPreisStand(zeitraum: "  ", reihenfolge: 0, preisE4: 1)]) } catch { ohneName = true }
            let hAnz = try db.preisHistorie(gid).count
            pruefe(doppelHist && ohneName && hAnz == 1, "b2) doppelte oder fehlende Bezeichnung in der Historie abgelehnt, Historie unverändert")
            try db.speicherePreisgruppe(Preisgruppe(id: gid, name: "Testgruppe LotScout", preisE4: 1_000_000, maxE4: 800_000, anzahl: 0, ordnerId: nil), historie: try db.preisHistorie(gid))
            // b3) Max-Gebot mit eigener Währung, Bezeichnung und eigener Historie (Tabelle maxgebot_historie)
            try db.speicherePreisgruppe(Preisgruppe(id: gid, name: "Testgruppe LotScout", preisE4: 1_000_000, maxE4: 800_000, anzahl: 0, ordnerId: nil, maxWaehrung: "USD", maxBezeichnung: "Max 2026"),
                                        historie: try db.preisHistorie(gid), maxHistorie: [GruppenPreisStand(zeitraum: "Max 2025", reihenfolge: 0, preisE4: 700_000)])
            let gm = try db.preisgruppen().first { $0.id == gid }
            let mh = try db.preisHistorie(gid, art: .max), vh = try db.preisHistorie(gid)
            pruefe(gm?.maxWaehrung == "USD" && gm?.maxBezeichnung == "Max 2026" && mh.count == 1 && mh[0].zeitraum == "Max 2025" && mh[0].preisE4 == 700_000 && vh.count == 1,
                   "b3) Max-Gebot USD \"Max 2026\", Max-Gebot-Historie \(mh.map { "\($0.zeitraum)=\(PG.text($0.preisE4))" }), Vergleichspreis-Historie unberührt (\(vh.count))")
            try db.speicherePreisgruppe(gm!, historie: vh)        // ohne maxHistorie: Max-Historie bleibt
            let mh2 = try db.preisHistorie(gid, art: .max)
            pruefe(mh2.count == 1, "b3) Speichern ohne Max-Gebot-Historie lässt sie unverändert (\(mh2.count))")
            // c) zwei Artikel aus 00 Laufend ohne Gruppe, Preis und Max leer
            var nr: [String] = []
            try db.abfrage("SELECT article_no FROM artikel WHERE ordner_id=6 AND artikelgruppe_id IS NULL AND COALESCE(neupreis_e4,0)=0 AND COALESCE(max_gebot_e4,0)=0 ORDER BY article_no LIMIT 2") { st in nr.append(Datenbank.text(st, 0) ?? "") }
            guard nr.count == 2 else { pruefe(false, "c) keine zwei Testartikel gefunden"); return }
            let (a, b) = (nr[0], nr[1])
            log("Testartikel A \(a) vorher \(werte(a)), B \(b) vorher \(werte(b))")
            _ = try db.setzeBetrag([a], feld: "max_gebot", wert: 500_000)          // A hat schon ein Max-Gebot von Hand
            let r = try db.setzeGruppe([a, b], gruppe: gid)
            pruefe(r == (2, 2, 1), "c) Gruppe zugewiesen: Gruppe \(r.0), Preis \(r.1), Max \(r.2) (erwartet 2, 2, 1)")
            pruefe(werte(a) == "\(gid)|1000000|500000|6", "c) A: Preis aus Gruppe, Max-Gebot von Hand bleibt 50: \(werte(a))")
            pruefe(werte(b) == "\(gid)|1000000|800000|6", "c) B: Preis und Max aus Gruppe: \(werte(b))")
            // d) Gruppenpreis ändern: belegter Preis bleibt (historischer Preis), erst nach Leeren kommt der neue
            try db.speicherePreisgruppe(Preisgruppe(id: gid, name: "Testgruppe LotScout", preisE4: 1_200_000, maxE4: 800_000, anzahl: 0, ordnerId: nil),
                                        historie: try db.preisHistorie(gid))
            let r2 = try db.preiseAusGruppe([a, b])
            pruefe(r2 == (0, 0) && werte(b) == "\(gid)|1000000|800000|6", "d) neuer Gruppenpreis 120 überschreibt belegte Preise nicht: \(werte(b))")
            let k = try db.leerePreise([b], preis: true, max: false)
            pruefe(k == 1 && werte(b) == "\(gid)|-|800000|6", "d) Preis von B geleert: \(werte(b))")
            _ = try db.preiseAusGruppe([b])
            pruefe(werte(b) == "\(gid)|1200000|800000|6", "d) nach Leeren aktueller Gruppenpreis 120 übernommen: \(werte(b))")
            // e) Ersparnis wie Access-Abfrage 1
            if let z = try db.artikel(nummern: [b], ordnerNamen: ordnerNamen).first {
                let erw = Double(1_200_000 - z.aktuellE4) / 1_200_000
                pruefe(z.gruppe == "Testgruppe LotScout" && z.preisE4 == 1_200_000 && abs((z.ersparnis ?? -99) - erw) < 1e-9,
                       "e) Liste: Gruppe \(z.gruppe ?? "-"), Preis \(PG.text(z.preisE4)), aktuell \(PG.text(z.aktuellE4)), Ersparnis \(PG.prozent(z.ersparnis))")
            }
            // f) Preise in die Historie, zweimal (zweites Mal nur ersetzen)
            let n1 = try db.preiseInHistorie("Preis 2026")
            let n2 = try db.preiseInHistorie("Preis 2026")
            let h2 = try db.preisHistorie(gid)
            pruefe(n1 == n2 && h2.count == 2 && h2[0].zeitraum == "Preis 2026" && h2[0].preisE4 == 1_200_000 && h2[1].zeitraum == "Preis 2024" && h2[1].reihenfolge == 1,
                   "f) Historie nach 2x Preis 2026 (\(n1) Gruppen): \(h2.map { "\($0.reihenfolge):\($0.zeitraum)=\(PG.text($0.preisE4))" })")
            var hdoppelt = 0
            try db.abfrage("SELECT COUNT(*) FROM (SELECT artikelgruppe_id, reihenfolge FROM gruppenpreis_historie GROUP BY 1,2 HAVING COUNT(*)>1)") { st in hdoppelt = Int(sqlite3_column_int64(st, 0)) }
            pruefe(hdoppelt == 0, "f) keine doppelte Reihenfolge in der Historie aller Gruppen")
            // g) Verschieben: Testgruppe hat keinen Ordner; Gruppe mit gleichnamigem Ordner nur bei passendem Status
            let v0 = try db.verschiebeInGruppenordner([a, b], status: .alle)
            pruefe(v0.0 == 0 && v0.1 == ["Testgruppe LotScout"], "g) ohne gleichnamigen Ordner nichts verschoben, gemeldet: \(v0.1)")
            guard let bal = try db.preisgruppen().first(where: { $0.name == "Balance" }), let ziel = bal.ordnerId else { pruefe(false, "g) Gruppe Balance mit Ordner fehlt"); return }
            var verkauft: String?, laeuft: String?
            try db.abfrage("SELECT article_no FROM artikel WHERE ordner_id=6 AND finished<>0 AND (COALESCE(quant_sold,0)>0 OR COALESCE(bid_count,0)>0) LIMIT 1") { st in verkauft = Datenbank.text(st, 0) }
            try db.abfrage("SELECT article_no FROM artikel WHERE ordner_id=6 AND COALESCE(finished,0)=0 AND ends > ? AND artikelgruppe_id IS NULL LIMIT 1", [.text(Datenbank.jetzt)]) { st in laeuft = Datenbank.text(st, 0) }
            guard let verkauft, let laeuft else { pruefe(false, "g) Testartikel für Status fehlen"); return }
            _ = try db.setzeGruppe([verkauft, laeuft], gruppe: bal.id)
            let v1 = try db.verschiebeInGruppenordner([verkauft, laeuft], status: .nichtVerkauft)
            pruefe(v1.0 == 0, "g) Status nicht verkauft: \(v1.0) verschoben (erwartet 0)")
            let v2 = try db.verschiebeInGruppenordner([verkauft, laeuft], status: .verkauft)
            pruefe(v2.0 == 1 && werte(verkauft).hasSuffix("|\(ziel)") && werte(laeuft).hasSuffix("|6"), "g) Status verkauft: nur der verkaufte Artikel nach Ordner \(ziel) (\(ordnerNamen[ziel] ?? "")): \(werte(verkauft)), laufender bleibt: \(werte(laeuft))")
            let v3 = try db.verschiebeInGruppenordner([laeuft], status: .laeuft)
            pruefe(v3.0 == 1 && werte(laeuft).hasSuffix("|\(ziel)"), "g) Status läuft: laufender Artikel verschoben: \(werte(laeuft))")
            let v4 = try db.verschiebeInGruppenordner([laeuft], status: .alle)
            pruefe(v4.0 == 0, "g) schon im Zielordner: nicht nochmal verschoben")
            // s) Sortierung der Gruppenliste (Wunsch Nutzer 17.11.2026)
            do {
                typealias K = KeyPathComparator<Preisgruppe>
                let A = PreisgruppenAnsicht.self
                let name = K(\Preisgruppe.nameSort), preisAuf = K(\Preisgruppe.preisSort), maxAuf = K(\Preisgruppe.maxSort), anzAuf = K(\Preisgruppe.anzahl)
                func txt(_ l: [K]) -> String { l.map { A.spaltenName($0.keyPath) + ($0.order == .forward ? "↑" : "↓") }.joined(separator: ",") }
                var st = [name]
                st = A.neueSortierung(alt: st, neu: [maxAuf, name], mitAlt: false)
                pruefe(txt(st) == "Max-Gebot↓", "s) Klick Max-Gebot: zuerst groß nach klein (\(txt(st)))")
                var umg = st[0]; umg.order = .forward
                st = A.neueSortierung(alt: st, neu: [umg], mitAlt: false)
                pruefe(txt(st) == "Max-Gebot↑", "s) nochmal Klick Max-Gebot: umgedreht (\(txt(st)))")
                st = A.neueSortierung(alt: st, neu: [st[0]], mitAlt: false)
                pruefe(txt(st) == "Max-Gebot↓", "s) dritter Klick: wieder groß nach klein, auch wenn die Tabelle die Richtung nicht dreht (\(txt(st)))")
                st = A.neueSortierung(alt: st, neu: [preisAuf] + st, mitAlt: false)
                pruefe(txt(st) == "Vergleichspreis↓", "s) Klick Vergleichspreis ersetzt Max-Gebot (\(txt(st)))")
                st = A.neueSortierung(alt: st, neu: [anzAuf] + st, mitAlt: true)
                pruefe(txt(st) == "Vergleichspreis↓,Art.↓", "s) alt-Klick Art.: zweites Kriterium (\(txt(st)))")
                st = A.neueSortierung(alt: st, neu: [anzAuf, st[0]], mitAlt: true)
                pruefe(txt(st) == "Vergleichspreis↓,Art.↑", "s) nochmal alt-Klick Art.: zweites Kriterium umgedreht (\(txt(st)))")
                st = A.neueSortierung(alt: st, neu: [name] + st, mitAlt: false)
                pruefe(txt(st) == "Preisgruppe↑", "s) Klick Preisgruppe: A bis Z, Zusatzkriterium weg (\(txt(st)))")
                let gr = try db.preisgruppen()
                let sortiert = gr.sorted(using: [K(\Preisgruppe.maxSort, order: .reverse), K(\Preisgruppe.nameSort)])
                let soll = w("SELECT name FROM artikelgruppe ORDER BY COALESCE(max_gebot_e4,-9e18) DESC, lower(name) LIMIT 1")
                pruefe(sortiert.first?.name == soll, "s) Max-Gebot absteigend, oben: \(sortiert.first?.name ?? "-") \(PG.text(sortiert.first?.maxE4)) (SQL \(soll ?? "-"))")
                let s2 = gr.sorted(using: [K(\Preisgruppe.preisSort, order: .reverse), K(\Preisgruppe.anzahl, order: .reverse), K(\Preisgruppe.nameSort)])
                let ok2 = zip(s2, s2.dropFirst()).allSatisfy { x, y in x.preisSort > y.preisSort || (x.preisSort == y.preisSort && x.anzahl >= y.anzahl) }
                pruefe(ok2, "s) Vergleichspreis absteigend, bei gleichem Preis Art. absteigend: Reihenfolge stimmt (\(s2.count) Gruppen)")
            }
            // h) Filter gegen direktes SQL
            var f = PreisFilter(); f.ordnerId = 6; f.endeAktiv = false
            let soll = Int(w("SELECT COUNT(*) FROM artikel WHERE ordner_id=6 AND artikelgruppe_id IS NULL AND finished<>0 AND (COALESCE(quant_sold,0)>0 OR COALESCE(bid_count,0)>0)") ?? "-1") ?? -1
            let ist = try db.preisFilter(f, ordnerIds: [6], gewaehlteGruppe: nil, ordnerNamen: ordnerNamen).zeilen.count
            pruefe(ist == soll, "h) Filter 00 Laufend, verkauft, ohne Gruppe: \(ist) (SQL \(soll))")
            f.status = .alle; f.gruppe = .gewaehlt
            let ist2 = try db.preisFilter(f, ordnerIds: nil, gewaehlteGruppe: gid, ordnerNamen: ordnerNamen).zeilen.count
            pruefe(ist2 == 2, "h) Filter Gruppe Testgruppe, alle Ordner: \(ist2) (erwartet 2)")
            f.gruppe = .mit; f.max = .belegt; f.gebotUeberMax = true; f.ordnerId = 0
            let ist3 = try db.preisFilter(f, ordnerIds: nil, gewaehlteGruppe: nil, ordnerNamen: ordnerNamen).zeilen.count
            let soll3 = Int(w("SELECT COUNT(*) FROM artikel a WHERE a.artikelgruppe_id IS NOT NULL AND COALESCE(a.max_gebot_e4,0)>0 AND (CASE WHEN COALESCE(a.current_bid,0)>0 THEN a.current_bid ELSE COALESCE(a.buyitnow_price,0) END) > a.max_gebot_e4") ?? "-1") ?? -1
            pruefe(ist3 == min(soll3, 5000), "h) Filter Gebot über Max-Gebot: \(ist3) (SQL \(soll3))")
            var f4 = PreisFilter(); f4.ordnerId = 0; f4.status = .alle; f4.endeAktiv = false; f4.gruppe = .egal; f4.ersparnisVon = "50"; f4.ersparnisBis = "60"
            let z4 = try db.preisFilter(f4, ordnerIds: nil, gewaehlteGruppe: nil, ordnerNamen: ordnerNamen).zeilen
            pruefe(!z4.isEmpty && z4.allSatisfy { ($0.ersparnis ?? -1) >= 0.5 - 1e-9 && ($0.ersparnis ?? 2) <= 0.6 + 1e-9 }, "h) Filter Ersparnis 50 bis 60 %: \(z4.count) Artikel, alle im Bereich")
            // i) Löschen nur ohne Artikel
            var abgelehnt = false
            do { try db.loeschePreisgruppe(gid) } catch { abgelehnt = true }
            pruefe(abgelehnt, "i) Gruppe mit Artikeln wird nicht gelöscht")
            _ = try db.setzeGruppe([a, b], gruppe: nil)
            pruefe(werte(a) == "-|1000000|500000|6", "i) Gruppe entfernt, Preis und Max bleiben: \(werte(a))")
            try db.loeschePreisgruppe(gid)
            let restMax = try db.preisHistorie(gid, art: .max).count
            pruefe(try db.preisgruppen().first { $0.id == gid } == nil && (try db.preisHistorie(gid)).isEmpty && restMax == 0, "i) leere Gruppe gelöscht, beide Historien mit")
            // k) Zusammenführen und Löschen mit Leeren (Wunsch Nutzer 14.11.2026, Beispiel Remote One -> RemoteOne)
            let g1 = try db.neuePreisgruppe("Test Quelle"), g2 = try db.neuePreisgruppe("Test Ziel")
            try db.speicherePreisgruppe(Preisgruppe(id: g1, name: "Test Quelle", preisE4: 3_000_000, maxE4: nil, anzahl: 0, ordnerId: nil),
                                        historie: [GruppenPreisStand(zeitraum: "Preis 2019", reihenfolge: 0, preisE4: 2_500_000), GruppenPreisStand(zeitraum: "Preis 2024", reihenfolge: 1, preisE4: 2_800_000)])
            try db.speicherePreisgruppe(Preisgruppe(id: g2, name: "Test Ziel", preisE4: 4_000_000, maxE4: 100_000, anzahl: 0, ordnerId: nil),
                                        historie: [GruppenPreisStand(zeitraum: "Preis 2024", reihenfolge: 0, preisE4: 3_900_000)])
            _ = try db.setzeGruppe([a], gruppe: g1)                     // A: Preis 100 bleibt (belegt), Max 50 bleibt
            _ = try db.leerePreise([b], preis: true, max: true)
            _ = try db.setzeGruppe([b], gruppe: g1)                     // B: Preis 300 aus Quelle
            try db.speicherePreisgruppe((try db.preisgruppen().first { $0.id == g1 })!, historie: try db.preisHistorie(g1), maxHistorie: [GruppenPreisStand(zeitraum: "Max 2020", reihenfolge: 0, preisE4: 111)])
            let zf = try db.fuehreGruppenZusammen(von: g1, nach: g2)
            pruefe(try db.preisHistorie(g2, art: .max).first { $0.zeitraum == "Max 2020" }?.preisE4 == 111, "k) Max-Gebot-Historie beim Zusammenführen übernommen")
            pruefe(zf.0 == 2 && werte(a) == "\(g2)|1000000|500000|6" && werte(b) == "\(g2)|3000000|100000|6",
                   "k) zusammengeführt: \(zf.0) Artikel; A behält Preis 100/Max 50: \(werte(a)); B behält Preis 300, Max 10 aus Ziel neu: \(werte(b))")
            let hz = try db.preisHistorie(g2)
            pruefe(try db.preisgruppen().first { $0.id == g1 } == nil && hz.count == 2 && hz.first { $0.zeitraum == "Preis 2024" }?.preisE4 == 3_900_000 && hz.first { $0.zeitraum == "Preis 2019" }?.preisE4 == 2_500_000,
                   "k) Quelle gelöscht, Historie Ziel: \(hz.map { "\($0.zeitraum)=\(PG.text($0.preisE4))" }) (2024 vom Ziel bleibt, 2019 übernommen)")
            var gesperrt = false
            do { try db.loeschePreisgruppe(g2) } catch { gesperrt = true }
            let geleert = try db.loeschePreisgruppe(g2, gruppeLeeren: true)
            pruefe(gesperrt && geleert == 2 && werte(a) == "-|1000000|500000|6" && werte(b) == "-|3000000|100000|6",
                   "k) Löschen mit Artikeln: ohne Bestätigung gesperrt, mit Leeren \(geleert) Artikel, Preise bleiben: \(werte(a)) \(werte(b))")
            var proto = 0
            try db.abfrage("SELECT COUNT(*) FROM aenderungsprotokoll WHERE feld IN ('gruppe','preis','max_gebot','ordner') AND article_no IN (?,?,?,?)", [.text(a), .text(b), .text(verkauft), .text(laeuft)]) { st in proto = Int(sqlite3_column_int64(st, 0)) }
            pruefe(proto > 0, "j) Änderungsprotokoll: \(proto) Einträge für die Testartikel")
        } catch { pruefe(false, "Ausnahme: \(error.localizedDescription)") }
    }
}
