import Foundation
import SQLite3

// Statistik mit den Angaben aus den Preisgruppen (Wunsch Nutzer 15.11.2026, Vorschläge 1 bis 6):
// Auswahl "Preisgruppe", Reiter "Preisgruppen" und "Ersparnis-Bereiche", Abschnitt "Preisgruppen" in Gesamt,
// Linien Vergleichspreis und Max-Gebot im Preisverlauf, Vorschlag Max-Gebot.
// Verkauft zählt wie in der übrigen Statistik (Verkäufe aus Datenbank.verkaeufe, Preis je Stück in Euro).
// Ersparnis je verkauftem Stück = 1 - Verkaufspreis / Vergleichspreis (wie die Spalte Ersparnis der Artikelliste, ohne Versand).
// Vergleichspreis und Max-Gebot in Euro: Währung EUR direkt; in der Artikelwährung über den eBay-Kurs (exchange_rate);
// sonst nicht umrechenbar (nicht berücksichtigt, gezählt als "ohne Kurs").

/// Angaben einer Preisgruppe für die Statistik
struct StatGruppe {
    let id: Int64
    let name: String
    let preisE4: Int64?
    let waehrung: String
    let maxE4: Int64?
    let maxWaehrung: String
    /// Vergleichspreis-Historie mit erkanntem Jahr (Bezeichnung "Preis 2024" = 2024, "Preise 12/11" = 2011, vom Nutzer bestätigt 15.11.2026)
    var historie: [(jahr: Int, e4: Int64, waehrung: String, bezeichnung: String)] = []

    var preisEUR: Double? { waehrung == "EUR" ? preisE4.map { Double($0) / 10000 } : nil }
    var maxEUR: Double? { maxWaehrung == "EUR" ? maxE4.map { Double($0) / 10000 } : nil }

    static func jahr(_ bezeichnung: String) -> Int? {
        if let r = bezeichnung.range(of: #"(19|20)\d\d"#, options: .regularExpression) { return Int(bezeichnung[r]) }
        if let r = bezeichnung.range(of: #"\d\d/\d\d"#, options: .regularExpression) {
            let t = bezeichnung[r].split(separator: "/").compactMap { Int($0) }
            if t.count == 2 { return 2000 + min(t[0], t[1]) }
        }
        return nil
    }
}

/// Abschnitt "Preisgruppen" in Gesamt
struct PGGesamt {
    var artikel = 0, mitGruppe = 0, mitVergleich = 0, ohneKurs = 0, gruppen = 0
    var stueckMitVergleich = 0, ersparnisSchnitt: Double? = nil, ersparnisMedian: Double? = nil, ersparnisGesamt: Double? = nil
    var stueckMitMax = 0, stueckZuMax = 0
}

extension Datenbank {
    func statGruppen() throws -> [Int64: StatGruppe] {
        try pgSchemaPruefen()
        var g: [Int64: StatGruppe] = [:]
        try abfrage("SELECT id, name, NULLIF(neupreis_e4,0), COALESCE(preis_waehrung,'EUR'), NULLIF(max_gebot_e4,0), COALESCE(max_waehrung,'EUR') FROM artikelgruppe") { st in
            let id = sqlite3_column_int64(st, 0)
            g[id] = StatGruppe(id: id, name: Datenbank.text(st, 1) ?? "", preisE4: Datenbank.zahl(st, 2), waehrung: Datenbank.text(st, 3) ?? "EUR",
                               maxE4: Datenbank.zahl(st, 4), maxWaehrung: Datenbank.text(st, 5) ?? "EUR")
        }
        try abfrage("SELECT artikelgruppe_id, zeitraum, preis_e4, COALESCE(waehrung,'EUR') FROM gruppenpreis_historie") { st in
            let id = sqlite3_column_int64(st, 0), b = Datenbank.text(st, 1) ?? ""
            guard let j = StatGruppe.jahr(b), let p = Datenbank.zahl(st, 2), p > 0 else { return }
            g[id]?.historie.append((j, p, Datenbank.text(st, 3) ?? "EUR", b))
        }
        return g
    }
}

extension StatistikErgebnis {
    /// Ersparnis eines Verkaufs (nil ohne Vergleichspreis in Euro)
    static func ersparnis(_ a: StatArtikel, _ preis: Double) -> Double? {
        guard let v = a.vergleichEUR, v > 0 else { return nil }
        return 1 - preis / v
    }

    static func quantil(_ w: [Double], _ q: Double) -> Double? {
        guard !w.isEmpty else { return nil }
        let s = w.sorted(), pos = q * Double(s.count - 1), i = Int(pos), r = pos - Double(i)
        return i + 1 < s.count ? s[i] * (1 - r) + s[i + 1] * r : s[i]
    }

    static func pgGesamt(_ l: [StatArtikel]) -> PGGesamt? {
        guard l.contains(where: { $0.gruppeId != nil }) else { return nil }
        var g = PGGesamt(); g.artikel = l.count
        var ers: [Double] = [], summeP = 0.0, summeV = 0.0
        g.gruppen = Set(l.compactMap(\.gruppeId)).count
        for a in l {
            if a.gruppeId != nil { g.mitGruppe += 1 }
            if a.vergleichEUR != nil { g.mitVergleich += 1 }
            if a.vergleichOhneKurs || a.maxOhneKurs { g.ohneKurs += 1 }
            for v in a.verkaeufe {
                if let e = ersparnis(a, v.preis) {
                    g.stueckMitVergleich += v.stueck; ers += Array(repeating: e, count: v.stueck)
                    summeP += Double(v.stueck) * v.preis; summeV += Double(v.stueck) * (a.vergleichEUR ?? 0)
                }
                if let m = a.maxEUR { g.stueckMitMax += v.stueck; if v.preis <= m + 0.005 { g.stueckZuMax += v.stueck } }
            }
        }
        if !ers.isEmpty { g.ersparnisSchnitt = ers.reduce(0, +) / Double(ers.count); g.ersparnisMedian = quantil(ers, 0.5) }
        if summeV > 0 { g.ersparnisGesamt = 1 - summeP / summeV }
        return g
    }

    /// Reiter "Preisgruppen": eine Zeile je Gruppe
    static func preisgruppenTabelle(_ l: [StatArtikel], _ gruppen: [Int64: StatGruppe], jetzt: Date) -> StatTabelle {
        let ohne = "Ohne Preisgruppe"
        func name(_ a: StatArtikel) -> String { a.gruppeId.flatMap { gruppen[$0]?.name } ?? ohne }
        let d = verteile(l, schluessel: { [name($0)] })
        let jahrVorher = StatZeit.kalender.date(byAdding: .month, value: -12, to: jetzt) ?? jetzt
        var proGruppe: [String: (ers: [Double], zuMax: Int, mitMax: Int, letzter: (Date, Double)?, preise12: [Double], id: Int64?)] = [:]
        for a in l {
            let n = name(a)
            var w = proGruppe[n] ?? ([], 0, 0, nil, [], a.gruppeId)
            for v in a.verkaeufe {
                if let e = ersparnis(a, v.preis) { w.ers += Array(repeating: e, count: v.stueck) }
                if let m = a.maxEUR { w.mitMax += v.stueck; if v.preis <= m + 0.005 { w.zuMax += v.stueck } }
                // Nur bekannte Verkaufszeitpunkte (ohne Zeitpunkt, z. B. Festpreis mit mehreren Stück: nicht für "Letzter Verkauf" und den Vorschlag)
                if let t = v.zeit, t <= jetzt {
                    if w.letzter == nil || t > w.letzter!.0 { w.letzter = (t, v.preis) }
                    if t >= jahrVorher { w.preise12 += Array(repeating: v.preis, count: v.stueck) }
                }
            }
            proGruppe[n] = w
        }
        func betrag(_ e4: Int64?, _ w: String) -> String { e4.map { EUR.zahl(Double($0) / 10000) + " " + w } ?? "" }
        var zeilen = d.values.sorted { ($0.name == ohne ? 1 : 0, -$0.umsatz, $0.name) < ($1.name == ohne ? 1 : 0, -$1.umsatz, $1.name) }
        for i in zeilen.indices {
            let n = zeilen[i].name, p = proGruppe[n], g = p?.id.flatMap { gruppen[$0] }
            let schnitt = (p?.ers.isEmpty ?? true) ? nil : p!.ers.reduce(0, +) / Double(p!.ers.count)
            let median = quantil(p?.ers ?? [], 0.5)
            // Vorschlag Max-Gebot: 25 % der Verkäufe der letzten 12 Monate lagen darunter (erst ab 5 verkauften Stück)
            let vorschlag = (p?.preise12.count ?? 0) >= 5 ? quantil(p!.preise12, 0.25) : nil
            zeilen[i].extra = [betrag(g?.preisE4, g?.waehrung ?? ""), betrag(g?.maxE4, g?.maxWaehrung ?? ""),
                               schnitt.map(EUR.p) ?? "", median.map(EUR.p) ?? "",
                               (p?.mitMax ?? 0) > 0 ? "\(EUR.n(p!.zuMax)) von \(EUR.n(p!.mitMax))" : "",
                               p?.letzter.map { StatZeit.tag.string(from: $0.0) + ": " + EUR.t($0.1) } ?? "",
                               vorschlag.map { EUR.t($0) + " (\(p!.preise12.count) Stück)" } ?? ""]
            // Geldspalten nur in Euro als Zahl (sonst bleibt im Export der Text mit Währung)
            zeilen[i].extraZahl = [g?.waehrung == "EUR" ? g?.preisE4.map { Double($0) / 10000 } : nil, g?.maxWaehrung == "EUR" ? g?.maxE4.map { Double($0) / 10000 } : nil, schnitt, median,
                                   (p?.mitMax ?? 0) > 0 ? Double(p!.zuMax) : nil, p?.letzter.map { $0.0.timeIntervalSince1970 }, vorschlag]
            zeilen[i].grau = n == ohne
        }
        var t = StatTabelle(id: "Preisgruppen", kopf: "Preisgruppe",
                            extraKoepfe: ["Vergleichspreis", "Max-Gebot", "ø Ersparnis", "Median Ersparnis", "Verkäufe zu oder unter Max-Gebot",
                                          "Letzter Verkauf", "Vorschlag Max-Gebot"],
                            zeilen: zeilen, art: .torten)
        t.extraArten = ["g", "g", "p", "p", "z", "t", "g"]
        t.infos = [("Preisgruppen mit Artikeln", EUR.n(zeilen.filter { $0.name != ohne }.count)),
                   ("Artikel ohne Preisgruppe", EUR.n(d[ohne]?.angebote ?? 0))]
        t.hinweis = "Ersparnis je verkauftem Stück: 1 minus Verkaufspreis geteilt durch Vergleichspreis des Artikels (ohne Versand, in Euro). "
            + "Verkäufe zu oder unter Max-Gebot: verkaufte Stück, deren Preis höchstens dem Max-Gebot des Artikels entsprach, von allen verkauften Stück mit Max-Gebot. "
            + "Vorschlag Max-Gebot: Preis, unter dem 25 % der Verkäufe der letzten 12 Monate lagen (ab 5 verkauften Stück); nur ein Hinweis, er wird nicht übernommen. "
            + "Vergleichspreis und Max-Gebot in den Spalten sind die aktuellen Werte der Gruppe; gerechnet wird mit den Werten am Artikel."
        return t
    }

    /// Reiter "Ersparnis-Bereiche": Verkäufe nach Ersparnis gegenüber dem Vergleichspreis
    static func ersparnisBereiche(_ l: [StatArtikel]) -> StatTabelle {
        let namen = ["70 % und mehr", "60 bis 70 %", "50 bis 60 %", "40 bis 50 %", "30 bis 40 %", "20 bis 30 %", "10 bis 20 %", "0 bis 10 %",
                     "teurer als Vergleichspreis", "ohne Vergleichspreis"]
        func bereich(_ e: Double?) -> String {
            guard let e else { return namen[9] }
            if e < 0 { return namen[8] }
            let k = min(7, Int(e * 10))   // 0...7 für 0 bis 70 %
            return k >= 7 ? namen[0] : namen[7 - k]
        }
        let d = verteile(l, feste: namen, schluessel: { [bereich(ersparnis($0, $0.stueckpreis))] }, verkaufSchluessel: { a, v in bereich(ersparnis(a, v.preis)) })
        var t = StatTabelle(id: "Ersparnis-Bereiche", kopf: "Ersparnis", zeilen: namen.map { var z = d[$0]!; z.grau = $0 == namen[9]; return z }, art: .ersparnis)
        t.hinweis = "Ersparnis je verkauftem Stück gegenüber dem Vergleichspreis des Artikels (ohne Versand, in Euro). Die Spalten Angebote ordnen jedes Angebot nach seinem Preis je Stück ein. Grau: Artikel ohne Vergleichspreis oder ohne Kurs für die Umrechnung."
        return t
    }

    /// Linien für den Preisverlauf einer einzelnen Preisgruppe: Vergleichspreis je Jahr (Stufen) und aktuelles Max-Gebot, in Euro
    static func linien(_ g: StatGruppe, von: Date, bis: Date) -> [(String, [(Date, Double)])] {
        let k = StatZeit.kalender
        let j0 = k.component(.year, from: von), j1 = k.component(.year, from: bis)
        var r: [(String, [(Date, Double)])] = []
        let hist = g.historie.filter { $0.waehrung == "EUR" }
        let neuestes = hist.map(\.jahr).max() ?? Int.min
        var stufen: [(Date, Double)] = []
        if j0 <= j1 {
            for j in j0...j1 {
                let wert: Double?
                if let h = hist.first(where: { $0.jahr == j }) { wert = Double(h.e4) / 10000 }
                else if j > neuestes { wert = g.preisEUR }
                else { wert = nil }
                guard let w = wert else { continue }
                let a = max(von, k.date(from: DateComponents(year: j, month: 1, day: 1))!)
                let b = min(bis, k.date(from: DateComponents(year: j, month: 12, day: 31))!)
                stufen += [(a, w), (b, w)]
            }
        }
        if !stufen.isEmpty { r.append(("Vergleichspreis", stufen)) }
        if let m = g.maxEUR { r.append(("Max-Gebot", [(von, m), (bis, m)])) }
        return r
    }
}
