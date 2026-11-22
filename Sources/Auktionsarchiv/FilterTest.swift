import Foundation

/// Prüflauf für die eBay-Filter der Suchmaske (Start mit Argument -filtertest; schreibt Ergebnis in Prototyp/Testdaten/filtertest_<Datum>.txt).
/// Nutzt denselben Weg wie die Suche in der App (EbayClient.suche) und prüft die Treffer gegen das jeweilige Kriterium.
enum FilterTest {
    /// Diagnose 22.11.2026: GBP-Treffer außerhalb 10 bis 20 mit Kaufoption, Gebot, Sofortkauf, Versand
    static func gbpAusserhalb(_ t: [Treffer]) -> String {
        var r: [String] = []
        for x in t where x.waehrung == "GBP" {
            let w = Double(x.sofortE4 > 0 ? x.sofortE4 : x.gebotE4) / 10000
            if w >= 10 && w <= 20 { continue }
            let v = Double(x.versandE4 ?? -10000) / 10000
            r.append("\(x.nummer) \(x.kaufoptionen) Gebot \(Double(x.gebotE4) / 10000) Sofort \(Double(x.sofortE4) / 10000) Versand \(v)")
        }
        return r.joined(separator: "; ")
    }
    static func lauf(_ ebay: EbayClient) async {
        var zeilen: [String] = ["Filtertest " + Datenbank.jetzt]
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func maske(_ w: [String: String]) -> Suchmaske {
            var r = ["search_text1": "shelly"]; for (k, v) in w { r[k] = v }
            return Suchmaske(r)
        }
        let faelle: [(String, [String: String], ([Treffer]) -> String)] = [
            ("Ohne Filter", [:], { t in "AUCTION: \(t.filter { $0.kaufoptionen.contains("AUCTION") }.count), FIXED_PRICE: \(t.filter { $0.kaufoptionen.contains("FIXED_PRICE") }.count) von \(t.count)" }),
            ("Gebote ab 1", ["ls_gebote": "1,"], { t in "Gebote >= 1: \(t.filter { $0.gebote >= 1 }.count) von \(t.count)" }),
            ("Gebote ab 3", ["ls_gebote": "3,"], { t in "Gebote >= 3: \(t.filter { $0.gebote >= 3 }.count) von \(t.count)" }),
            ("Auktion und Gebote ab 1", ["buy_type": "1", "ls_gebote": "1,"], { t in "Gebote >= 1: \(t.filter { $0.gebote >= 1 }.count) von \(t.count)" }),
            ("Preis aufsteigend inkl. Versand", ["sort_prop": "2"], { t in
                let p = t.map { ($0.sofortE4 > 0 ? $0.sofortE4 : $0.gebotE4) + ($0.versandE4 ?? 0) }
                let fehl = zip(p, p.dropFirst()).filter { $0 > $1 }.count
                return "Paare absteigend: \(fehl) von \(max(0, p.count - 1))" }),
            ("Ort 77,2,77 Versand nach Deutschland", ["location": "77,2,77"], { t in "Länder: \(Dictionary(grouping: t, by: { $0.land ?? "?" }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \($0.value)" }.joined(separator: ", "))" }),
            ("Ort 77,0,77 Nur eBay Deutschland", ["location": "77,0,77"], { t in "Länder: \(Dictionary(grouping: t, by: { $0.land ?? "?" }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \($0.value)" }.joined(separator: ", "))" }),
            ("Ort 3,0,77 Nur eBay Großbritannien", ["location": "3,0,77"], { t in "Währungen: \(Dictionary(grouping: t, by: \.waehrung).mapValues(\.count).map { "\($0.key) \($0.value)" }.joined(separator: ", ")); Länder: \(Dictionary(grouping: t, by: { $0.land ?? "?" }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) \($0.value)" }.joined(separator: ", "))" }),
            ("Ende in 24 Stunden", ["ls_ende": "24"], { t in
                let grenze = f.string(from: Date().addingTimeInterval(24 * 3600))
                return "Ende <= +24h: \(t.filter { ($0.ende ?? "9999") <= grenze }.count) von \(t.count)" }),
            ("Zustand Gebraucht", ["condition": "2"], { t in "Zustand gebraucht: \(t.filter { ($0.zustand ?? "").lowercased().contains("gebraucht") }.count) von \(t.count); Werte: \(Set(t.compactMap(\.zustand)).sorted().joined(separator: ", "))" }),
            ("Zustand Neu", ["condition": "1"], { t in "Zustand neu: \(t.filter { ($0.zustand ?? "").lowercased().hasPrefix("neu") }.count) von \(t.count); Werte: \(Set(t.compactMap(\.zustand)).sorted().joined(separator: ", "))" }),
            ("Verkäufertyp Gewerblich", ["business_type": "2"], { t in "Anzahl \(t.count) (Typ steht nicht in der Trefferliste)" }),
            ("Gebote ab 3", ["ls_gebote": "3,"], { t in "Gebote >= 3: \(t.filter { $0.gebote >= 3 }.count) von \(t.count)" }),
            ("Auktionstyp Auktion", ["buy_type": "1"], { t in "AUCTION: \(t.filter { $0.kaufoptionen.contains("AUCTION") }.count) von \(t.count)" }),
            ("Auktionstyp Sofortkauf", ["buy_type": "2"], { t in "FIXED_PRICE: \(t.filter { $0.kaufoptionen.contains("FIXED_PRICE") }.count) von \(t.count)" }),
            ("Versandkostenfrei", ["shipping_free_mode": "-1"], { t in "Versand 0: \(t.filter { $0.versandE4 == 0 }.count) von \(t.count), ohne Angabe: \(t.filter { $0.versandE4 == nil }.count)" }),
            ("Reihenfolge Preis aufsteigend", ["sort_prop": "2"], { t in
                let p = t.map { $0.sofortE4 > 0 ? $0.sofortE4 : $0.gebotE4 }
                return "aufsteigend: \(p == p.sorted() ? "ja" : "nein"); erster \(p.first ?? 0), letzter \(p.last ?? 0)" }),
            ("Max. Treffer 30", ["max_hits": "30"], { t in "Anzahl \(t.count) (erwartet höchstens 30)" }),
            ("Kategorie 96907 (Mehrfachstecker)", ["cat": "96907,77"], { t in "Anzahl \(t.count)" }),
            ("Suche auch in Beschreibung", ["search_in_desc": "-1"], { t in "Anzahl \(t.count) (Vergleich ohne Filter oben)" }),
            ("Nähe 80331, 50 km (Abholung)", ["ls_naehe": "80331,50"], { t in "Anzahl \(t.count)" }),
            // Ergänzt 12.11.2026 nach Prüfbericht Codex (Start mit -filtertest -nurneu führt nur diese Fälle aus)
            ("NEU Max. Treffer 201", ["max_hits": "201"], { t in "Anzahl \(t.count) (erwartet höchstens 201), verschiedene Nummern \(Set(t.map(\.nummer)).count)" }),
            ("NEU eBay UK, Preis 10 bis 20 GBP", ["location": "3,0,77", "currency_id": "3", "price": "10,20"], { t in
                let p = t.filter { $0.waehrung == "GBP" }.map { Double($0.sofortE4 > 0 ? $0.sofortE4 : $0.gebotE4) / 10000 }
                return "Währungen: \(Dictionary(grouping: t, by: \.waehrung).mapValues(\.count).map { "\($0.key) \($0.value)" }.joined(separator: ", ")); GBP-Angebote im Bereich 10 bis 20: \(p.filter { $0 >= 10 && $0 <= 20 }.count) von \(p.count); min \(p.min() ?? 0), max \(p.max() ?? 0); außerhalb (Diagnose 22.11.2026): " + gbpAusserhalb(t) }),
            ("NEU eBay DE, Auktionen aus GB (Währung aus currentBidPrice)", ["location": "77,2,77", "buy_type": "1", "search_text1": "bang olufsen"], { t in
                let gb = t.filter { $0.land == "GB" }
                return "GB-Angebote \(gb.count): Währungen \(Dictionary(grouping: gb, by: \.waehrung).mapValues(\.count).map { "\($0.key) \($0.value)" }.joined(separator: ", ")); mit Kurs \(gb.filter { $0.kurs != nil }.count); Beispiel \(gb.first.map { "\($0.nummer) \(Double($0.gebotE4) / 10000) \($0.waehrung) Kurs \($0.kurs ?? 0)" } ?? "-")" }),
        ]
        for (name, w, pruefe) in faelle where !CommandLine.arguments.contains("-nurlokal") && (!CommandLine.arguments.contains("-nurneu") || name.hasPrefix("NEU")) {
            do {
                let (t, h) = try await ebay.suche(maske(w), maximal: name.contains("Max. Treffer") ? 1000 : 200) { _, _ in }
                zeilen.append("\(name): \(t.count) Treffer; \(pruefe(t))" + (h.isEmpty ? "" : " | Hinweise: " + h.joined(separator: " / ")))
            } catch {
                zeilen.append("\(name): FEHLER \(error.localizedDescription)")
            }
        }
        // Lokale Suche: Anzahl je Kriterium (Vergleich mit eigener SQL-Abfrage außerhalb der App)
        if let db = try? Datenbank(pfad: Pfade.datenbank) {
            func lk(_ f: (inout LokaleSuche) -> Void) -> LokaleSuche { var k = LokaleSuche(); f(&k); return k }
            let lokal: [(String, LokaleSuche)] = [
                ("lokal Alle", lk { _ in }),
                ("lokal Ort Deutschland", lk { $0.ort = 1 }),
                ("lokal Kategorie 111422", lk { $0.kategorie = "111422" }),
                ("lokal Zustand Gebraucht", lk { $0.zustand = 2 }),
                ("lokal Gebote 3 bis 10", lk { $0.geboteVon = "3"; $0.geboteBis = "10" }),
                ("lokal Menge ab 2", lk { $0.mengeVon = "2" }),
                ("lokal Versandkostenfrei", lk { $0.versandfrei = true }),
                ("lokal Als Posten", lk { $0.alsPosten = true }),
                ("lokal mit Notiz", lk { $0.notiz = 1 }),
                ("lokal Versand 0 bis 5", lk { $0.versandVon = "0"; $0.versandBis = "5" }),
                ("lokal Ende in 24 Stunden", lk { $0.ende = 24 }),
                // Ergänzt 14.11.2026 (BayWotch-Bilder 203 bis 206)
                ("lokal nur Shop", lk { $0.auktion = false; $0.festpreis = false; $0.multiauktion = false; $0.anzeige = false; $0.unterlegene = false }),
                ("lokal nur Multiauktion", lk { $0.auktion = false; $0.festpreis = false; $0.shop = false; $0.anzeige = false; $0.unterlegene = false }),
                ("lokal nur Angebot an Unterlegene", lk { $0.auktion = false; $0.festpreis = false; $0.shop = false; $0.anzeige = false; $0.multiauktion = false }),
                ("lokal Vollständig", lk { $0.nurVollstaendig = true }),
                ("lokal Menge ab 1 (verkauft)", lk { $0.mengeVon = "1" }),
                ("lokal Gesamtmenge ab 2", lk { $0.gesamtVon = "2" }),
                ("lokal nicht öffentlich", lk { $0.nichtOeffentlich = true }),
                ("lokal aktivierte Ordner", lk { $0.nurAktivierte = true }),
                ("lokal gespeichert letzte 7 Tage", lk { $0.gespeichertTage = 7 }),
                ("lokal aktualisiert letzte 24 Stunden", lk { $0.aktualisiertTage = 1 }),
                ("lokal Start letzte 30 Tage", lk { $0.startTage = 30 }),
            ] + LokaleSuche.ebayOptionen.filter { $0.0 != "versandfrei" && $0.0 != "posten" }.map { o in ("lokal Option " + o.0, lk { $0.optionen = [o.0] }) }
            var lokalAlle = lokal
            lokalAlle.append(("lokal nur in Ordner 6 (00 Laufend)", lk { $0.nurOrdner = 6 }))
            for (name, k) in lokalAlle {
                let n = name.contains("Ordner 6") ? (try? db.lokaleSuche(k, ordnerIds: nil, ordnerNamen: [:], nurOrdnerIds: [6])) : (try? db.lokaleSuche(k, ordnerIds: nil, ordnerNamen: [:]))
                zeilen.append("\(name): \(n.map { String($0.zeilen.count) + ($0.begrenzt ? " (begrenzt)" : "") } ?? "FEHLER")")
            }
        }
        let datei = Pfade.projekt + "/Prototyp/Testdaten/filtertest_" + String(Datenbank.jetzt.prefix(16)).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "_") + ".txt"
        try? zeilen.joined(separator: "\n").write(toFile: datei, atomically: true, encoding: .utf8)
    }
}
