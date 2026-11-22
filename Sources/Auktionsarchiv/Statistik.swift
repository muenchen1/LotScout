import Foundation
import SQLite3

/// Statistik wie BayWotch (Bilder 013, 072 bis 086, 220 bis 239). Rechenregeln am Ordner "Avant" (id 1032) gegen die BayWotch-Zahlen
/// der Bilder 222 bis 239 geprüft (Projekt_Tracking.md, 14.11.2026). Preise in Euro über exchange_rate, Preiswerte je verkauftem Stück.
/// Zwei Sichten je Tabellenzeile wie in BayWotch:
///   Verkäufe (Verkauf Stückzahl, Umsatz, Durchschnitt, Sofortkäufe) nach dem Verkaufszeitpunkt,
///   Angebote (Angebote gesamt bis Durchschnitt Angebote) nach dem Angebot (Ende, Laufzeit, Merkmal).
/// Verkaufszeitpunkt: Auktion = Angebotsende. Festpreis mit Stückzahl 1 und nicht "nicht vorrätig" = Angebotsende,
/// sonst unbekannt (Zeile "Unbekannt"), außer mit "Transaktionen nutzen" (Kaufdatum der Transaktion).
enum StatistikAuswahl: String, CaseIterable, Identifiable {
    case ordner = "Ausgewählter Ordner", ordnerUnter = "Ausgewählter Ordner inkl. Unterordner", liste = "Alle Artikel der Artikelliste",
         markiert = "Selektierte Artikel der Artikelliste", lokal = "Treffer der gespeicherten lokalen Suche", preisgruppe = "Preisgruppe", alle = "Komplette Datenbank"
    var id: String { rawValue }
}

enum StatZeitraum: String, CaseIterable, Identifiable {
    case alle = "Alle", tage7 = "Letzte 7 Tage", tage30 = "Letzte 30 Tage", tage90 = "Letzte 90 Tage", monate12 = "Letzte 12 Monate",
         jahr = "Dieses Jahr", vorjahr = "Letztes Jahr", eigener = "Eigener Zeitraum"
    var id: String { rawValue }
    /// Grenzen [von, bis) in Europe/Berlin; nil = alles
    func grenzen(von: Date, bis: Date, jetzt: Date = Date()) -> (Date, Date)? {
        let k = StatZeit.kalender
        let morgen = k.date(byAdding: .day, value: 1, to: k.startOfDay(for: jetzt))!
        let j = k.component(.year, from: jetzt)
        func jahr(_ y: Int) -> Date { k.date(from: DateComponents(year: y, month: 1, day: 1))! }
        switch self {
        case .alle: return nil
        case .tage7: return (k.date(byAdding: .day, value: -7, to: morgen)!, morgen)
        case .tage30: return (k.date(byAdding: .day, value: -30, to: morgen)!, morgen)
        case .tage90: return (k.date(byAdding: .day, value: -90, to: morgen)!, morgen)
        case .monate12: return (k.date(byAdding: .month, value: -12, to: morgen)!, morgen)
        case .jahr: return (jahr(j), jahr(j + 1))
        case .vorjahr: return (jahr(j - 1), jahr(j))
        case .eigener:
            let a = k.startOfDay(for: min(von, bis)), b = k.date(byAdding: .day, value: 1, to: k.startOfDay(for: max(von, bis)))!
            return (a, b)
        }
    }
}

struct StatOptionen {
    var zeitraum: StatZeitraum = .alle
    var von = Date(), bis = Date()
    var transaktionen = false
}

enum StatZeit {
    static let zone = TimeZone(identifier: "Europe/Berlin")!
    static let kalender: Calendar = { var k = Calendar(identifier: .gregorian); k.timeZone = zone; k.firstWeekday = 2; return k }()
    static let leser: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
    static let tag: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.timeZone = zone; f.dateFormat = "dd.MM.yyyy"; return f }()
    static let zeit: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.timeZone = zone; f.dateFormat = "dd.MM.yyyy HH:mm:ss"; return f }()
    static let schluessel: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd"; return f }()
    static let kurzTage = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
    static func datum(_ s: String?) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        return s.count >= 19 ? leser.date(from: String(s.prefix(19))) : leser.date(from: String(s.prefix(10)) + " 00:00:00")
    }
    /// Sekunden nach Ortszeit (Wanduhr), damit die Zeitumstellung keine Stunde dazurechnet
    static func wand(_ d: Date) -> Double { d.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: d)) }
    /// 0 = Montag ... 6 = Sonntag
    static func wochentag(_ d: Date) -> Int { (kalender.component(.weekday, from: d) + 5) % 7 }
    static func tageZwischen(_ a: Date, _ b: Date) -> Int {
        kalender.dateComponents([.day], from: kalender.startOfDay(for: a), to: kalender.startOfDay(for: b)).day ?? 0
    }
}

/// eBay Länderseiten (Site-IDs der eBay Trading API)
enum StatSeite {
    static let liste: [(Int, String, String)] = [
        (77, "Deutschland", "DE"), (16, "Österreich", "AT"), (193, "Schweiz", "CH"), (0, "USA", "US"), (2, "Kanada", "CA"),
        (3, "Großbritannien", "UK"), (15, "Australien", "AU"), (23, "Belgien (French)", "BEFR"), (71, "Frankreich", "FR"),
        (100, "Motors US", "MOTORS"), (101, "Italien", "IT"), (123, "Belgien (Dutch)", "BENL"), (146, "Niederlande", "NL"),
        (186, "Spanien", "ES"), (196, "Taiwan", "TW"), (201, "Hong Kong", "HK"), (203, "Indien", "IN"), (205, "Irland", "IE"),
        (207, "Malaysia", "MY"), (210, "Kanada (French)", "CAFR"), (211, "Philippinen", "PH"), (212, "Polen", "PL"),
        (216, "Singapur", "SG"), (218, "Schweden", "SE"), (223, "China", "CN")]
    static func name(_ id: Int) -> String { liste.first { $0.0 == id }?.1 ?? "Unbekannt (\(id))" }
    static func kuerzel(_ id: Int) -> String { liste.first { $0.0 == id }?.2 ?? "\(id)" }
}

struct Verkauf { let zeit: Date?; let stueck: Int; let preis: Double; let sofort: Bool; let vorschlag: Bool }

struct StatArtikel {
    var nummer = "", name = "", ordnerId: Int64 = 0
    var verkaeufer = "", vkTyp = 0, vkProfil: Int? = nil, vkPrivatProfil = false
    var typ = 0, verkauft = 0, gesamt = 0, gebote = 0
    var kurs = 1.0
    var preisEUR = 0.0, sofortEUR = 0.0, startEUR = 0.0, versandEUR: Double? = nil, vorschlagEUR = 0.0, vorschlagStueck = 0
    var beendet = false, ausverkauft = false, kombiSofort = false, ueberfaellig = false
    var start: Date? = nil, ende: Date? = nil
    var site = -1, katId = 0, katPfad = "", katKurz = "", zustand = 0
    var optionen: [String] = []
    var waehrung = "€", waehrungOK = true
    var ueberarbeitet = false
    var beobachten = false, neuGespeichert = false, ungueltig = false, unvollstaendig = false
    var mindestNichtErreicht = false, vorschlagAkzeptiert = false, bilder = 0, bildGespeichert = false
    var variante = false, varianteOben = 0.0, mengeBekannt = true
    var verkaeufe: [Verkauf] = []
    /// Preisgruppe, Vergleichspreis und Max-Gebot in Euro (15.11.2026, StatistikPreisgruppen.swift); OhneKurs = Fremdwährung ohne Kurs
    var gruppeId: Int64? = nil, vergleichEUR: Double? = nil, maxEUR: Double? = nil, vergleichOhneKurs = false, maxOhneKurs = false
    var verkauftStueck: Int { verkaeufe.reduce(0) { $0 + $1.stueck } }
    var umsatz: Double { verkaeufe.reduce(0) { $0 + Double($1.stueck) * $1.preis } }
    /// Verkaufspreis je Stück; ohne Verkauf der aktuelle Preis
    var stueckpreis: Double { let s = verkauftStueck; return s > 0 ? umsatz / Double(s) : preisEUR }
    var istAuktion: Bool { typ == 1 || typ == 4 }
}

/// Eine Tabellenzeile (Spalten wie BayWotch, ohne Besucherzähler)
struct StatWert: Identifiable {
    var id = 0
    var name = "", extra: [String] = [], kurz = "", grau = false, datum: Date? = nil, ordnung = 0
    var extraZahl: [Double?] = []   // Zahlenwert je Zusatzspalte zum Sortieren und für den Export
    var vkStueck = 0, umsatz = 0.0, sofort = 0
    var angebote = 0, erfolgreich = 0, stueckGesamt = 0, stueckVerkauft = 0, gebote = 0, umsatzAngebote = 0.0
    var anteil = 0.0
    var schnitt: Double { vkStueck == 0 ? 0 : umsatz / Double(vkStueck) }
    var erfolgsquote: Double { angebote == 0 ? 0 : Double(erfolgreich) / Double(angebote) }
    var quoteStueck: Double { stueckGesamt == 0 ? 0 : Double(stueckVerkauft) / Double(stueckGesamt) }
    var schnittAngebote: Double { stueckVerkauft == 0 ? 0 : umsatzAngebote / Double(stueckVerkauft) }
    mutating func angebot(_ a: StatArtikel) {
        angebote += 1; stueckGesamt += a.gesamt; stueckVerkauft += a.verkauft; gebote += a.gebote; umsatzAngebote += a.umsatz
        if a.verkauft > 0 { erfolgreich += 1 }
    }
    mutating func verkauf(_ v: Verkauf) { vkStueck += v.stueck; umsatz += Double(v.stueck) * v.preis; if v.sofort { sofort += v.stueck } }
}

struct Preisreihe {
    let name: String
    var werte: [Double] = []      // je verkauftem Stück
    var angebote = 0
    var schnitt: Double? { werte.isEmpty ? nil : werte.reduce(0, +) / Double(werte.count) }
    var median: Double? {
        guard !werte.isEmpty else { return nil }
        let s = werte.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
    var streuung: Double? {
        guard let m = schnitt else { return nil }
        return (werte.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(werte.count)).squareRoot()
    }
    var haeufigster: (Double, Int)? {
        var z: [Int64: Int] = [:]
        for w in werte { z[Int64((w * 100).rounded()), default: 0] += 1 }
        return z.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }.map { (Double($0.key) / 100, $0.value) }
    }
}

enum Diagrammart { case standard, preisbereich, preisverlauf, uhrzeit, seiten, torten, ersparnis }

struct StatTabelle: Identifiable {
    let id: String
    var kopf: String
    var extraKoepfe: [String] = []
    var zeilen: [StatWert]
    var infos: [(String, String)] = []
    var hinweis = ""
    var art: Diagrammart = .standard
    var achse: [String] = []          // kurze Achsenbeschriftung je Zeile (feste Reihenfolge)
    var uhrzeitWochentag: [[Double]] = []  // Umsatz je Stunde (0...24, 24 = unbekannt) und Wochentag (0...7)
    var verlauf: [(Date, Double, Double)] = []  // Preisverlauf: Tag, Preis ohne Versand, Preis inkl. Versand
    var verlaufSchnitt: (Double, Double) = (0, 0)
    var verlaufText = ""
    var extraArten: [String] = []    // je Zusatzspalte: t Text, g Geld, p Prozent, z Zahl
    var linien: [(String, [(Date, Double)])] = []   // Preisverlauf: Vergleichspreis und Max-Gebot einer Preisgruppe
}

struct StatistikErgebnis {
    var titel = ""
    var anzahl = 0
    var gesamt = StatWert()
    var laufend = 0, laufendMitGeboten = 0, beendet = 0, nichtErfolgreich = 0, nichtVorraetig = 0
    var summeAlle = 0.0, umsatzLaufend = 0.0, summeRest = 0.0, versandAlle = 0.0, summeLaufend = 0.0, summeNichtErfolgreich = 0.0
    var restStueck = 0, nichtVerkauftStueck = 0
    var toleranz = 0.0, genauigkeitHistorie = 1.0, genauigkeitSofort = 1.0
    var preise: [Preisreihe] = []
    var zeitVon: Date? = nil, zeitBis: Date? = nil, zeitraumText = "Alles"
    var gebote: [(String, Int, Int, Int, Int)] = []
    var waehrungen: [String] = [], unpassend = 0
    var merkmale: [(String, Int)] = []
    var tabellen: [StatTabelle] = []
    var pg: PGGesamt? = nil

    static let optionsListe = ["Keine Zusatzoption", "Bilderservice", "Untertitel", "Highlight", "Fett", "Rahmen", "Galerie",
                               "Top-Angebot Startseite", "Top-Angebot Kat./Suche", "Top-Angebot Galerie", "Galerie Plus", "Bilderschau", "XXL Bild",
                               "Angebotsvorlage", "Mindestpreis", "Sofortkaufen-Option", "PayPal", "Nicht öffentliche Bieter", "Preisvorschlag möglich",
                               "Als Posten eingestellt", "Versandkostenfrei", "Premium-Angebot Kat./Suche", "Varianten-Angebot"]
    static let typen: [(Int, String, String)] = [(1, "Auktion", "Auktion"), (3, "Festpreis", "Festpreis"), (4, "Multiauktion", "Multiauktion"),
                                                 (5, "Anzeige", "Anzeige"), (2, "Shop-Artikel", "Shop-Artikel"), (6, "Angebot an Unterlegene", "Angebot a.U.")]

    // MARK: Rechnen

    static func rechne(_ alle: [StatArtikel], ordnerNamen: [Int64: String], titel: String, optionen o: StatOptionen = StatOptionen(), jetzt: Date = Date(),
                       gruppen: [Int64: StatGruppe] = [:], einzelGruppe: StatGruppe? = nil) -> StatistikErgebnis {
        var e = StatistikErgebnis(); e.titel = titel
        var l = alle
        // Zeitraum: Angebote, deren Laufzeit den Zeitraum berührt; Verkäufe mit bekanntem Zeitpunkt nur innerhalb (Vermutung, nicht geprüft)
        if let (von, bis) = o.zeitraum.grenzen(von: o.von, bis: o.bis, jetzt: jetzt) {
            e.zeitraumText = StatZeit.tag.string(from: von) + " bis " + StatZeit.tag.string(from: bis.addingTimeInterval(-1))
            l = l.filter { a in
                let s = a.start ?? a.ende ?? .distantPast, en = a.ende ?? a.start ?? .distantFuture
                return s < bis && en >= von
            }
            for i in l.indices {
                l[i].verkaeufe = l[i].verkaeufe.filter { v in v.zeit.map { $0 >= von && $0 < bis } ?? true }
            }
        }
        e.anzahl = l.count

        // Gesamt
        var vk = Preisreihe(name: "Verkaufspreis"), sp = Preisreihe(name: "Startpreis"), vs = Preisreihe(name: "Versandkosten"),
            sk = Preisreihe(name: "Sofortkaufpreis"), pv = Preisreihe(name: "Preisvorschlag")
        var bekannt = 0, alleStueck = 0, historie = 0
        var gebAuk = (0, 0, 0, 0), gebAlle = (0, 0, 0, 0)  // Summe, Stückzahl gesamt, erfolgreiche, Höchste
        var waehrung = Set<String>(), seiten = Set<Int>()
        for a in l {
            e.gesamt.angebot(a); a.verkaeufe.forEach { e.gesamt.verkauf($0) }
            if a.beendet { e.beendet += 1 } else { e.laufend += 1; e.summeLaufend += a.preisEUR; if a.gebote > 0 { e.laufendMitGeboten += 1 }; e.umsatzLaufend += a.umsatz }
            if a.beendet && a.verkauft == 0 { e.nichtErfolgreich += 1; e.summeNichtErfolgreich += a.preisEUR }
            if a.ausverkauft { e.nichtVorraetig += 1 }
            e.summeAlle += a.preisEUR * Double(max(a.gesamt, 1))   // Angebotspreis mal angebotene Stückzahl (gegen BayWotch Bild 222 geprüft)
            if a.verkauft > 0 { e.restStueck += max(0, a.gesamt - a.verkauft); e.summeRest += Double(max(0, a.gesamt - a.verkauft)) * a.preisEUR }
            e.nichtVerkauftStueck += max(0, a.gesamt - a.verkauft)
            e.versandAlle += Double(a.gesamt) * (a.versandEUR ?? 0)
            if a.variante && a.varianteOben > a.preisEUR { e.toleranz += Double(a.verkauft) * (a.varianteOben - a.preisEUR) }
            alleStueck += a.verkauftStueck
            if a.mengeBekannt { historie += a.verkauftStueck }
            for v in a.verkaeufe {
                if v.zeit != nil { bekannt += v.stueck }
                vk.werte += Array(repeating: v.preis, count: v.stueck)
                if v.vorschlag { pv.werte += Array(repeating: v.preis, count: v.stueck) }
                else if v.sofort && a.sofortEUR > 0 { sk.werte += Array(repeating: a.sofortEUR, count: v.stueck) }
            }
            if a.verkauftStueck > 0 {
                vk.angebote += 1
                if a.istAuktion && a.startEUR > 0 { sp.angebote += 1; sp.werte += Array(repeating: a.startEUR, count: a.verkauftStueck) }
                if let v = a.versandEUR { vs.angebote += 1; vs.werte += Array(repeating: v, count: a.verkauftStueck) }
                if a.verkaeufe.contains(where: { $0.sofort && !$0.vorschlag }) && a.sofortEUR > 0 { sk.angebote += 1 }
            }
            if a.vorschlagAkzeptiert { pv.angebote += 1 }
            seiten.insert(a.site)
            waehrung.insert(a.waehrung); if !a.waehrungOK { e.unpassend += 1 }
            func gb(_ t: inout (Int, Int, Int, Int)) { t.0 += a.gebote; t.1 += a.gesamt; if a.verkauft > 0 { t.2 += 1 }; t.3 = max(t.3, a.gebote) }
            gb(&gebAlle); if a.istAuktion { gb(&gebAuk) }
            if let s = a.start { e.zeitVon = min(e.zeitVon ?? s, s) }
            if let en = a.ende { e.zeitBis = max(e.zeitBis ?? en, en) }
        }
        e.genauigkeitHistorie = alleStueck == 0 ? 1 : Double(historie) / Double(alleStueck)
        e.genauigkeitSofort = alleStueck == 0 ? 1 : Double(bekannt) / Double(alleStueck)
        e.preise = [vk, sp, vs, sk, pv]
        // Durchschnitte: Gebote je angebotenem Stück und je erfolgreichem Angebot, gerundet (am Ordner Avant gegen BayWotch geprüft)
        func r(_ a: Int, _ b: Int) -> Int { b == 0 ? 0 : Int((Double(a) / Double(b)).rounded()) }
        e.gebote = [("Gebote bei Auktionen/Multiauktionen", gebAuk.0, r(gebAuk.0, gebAlle.1), r(gebAuk.0, gebAlle.2), gebAuk.3),
                    ("Gebote bei allen Auktionstypen", gebAlle.0, r(gebAlle.0, gebAlle.1), r(gebAlle.0, gebAlle.2), gebAlle.3)]
        e.waehrungen = waehrung.sorted()
        e.merkmale = [("BayWotch Beobachten-Flag", l.filter(\.beobachten).count), ("Neu gespeichert", l.filter(\.neuGespeichert).count),
                      ("Überfällige Angebote", l.filter(\.ueberfaellig).count), ("Unvollständige Angebote", l.filter(\.unvollstaendig).count),
                      ("Ungültige Angebote", l.filter(\.ungueltig).count)]

        e.tabellen = [
            preisbereich(l), preisverlauf(l), zusatzoptionen(l), auktionstypen(l), laufzeiten(l), wochentage(l), uhrzeit(l),
            ebaySeiten(l), kategorien(l), keywords(l), verkaeufer(l), artikel(l), ordner(l, ordnerNamen)
        ] + (l.contains { $0.gruppeId != nil } ? [preisgruppenTabelle(l, gruppen, jetzt: jetzt), ersparnisBereiche(l)] : [])
        e.tabellen = e.tabellen.map { var t = $0; t.zeilen = t.zeilen.enumerated().map { var z = $0.element; z.id = $0.offset; z.ordnung = $0.offset; z.anteil = l.isEmpty ? 0 : Double(z.angebote) / Double(l.count); return z }; return t }
        e.pg = pgGesamt(l)
        if let g = einzelGruppe, let i = e.tabellen.firstIndex(where: { $0.id == "Preisverlauf" }), let a = e.tabellen[i].verlauf.first?.0, let b = e.tabellen[i].verlauf.last?.0 {
            e.tabellen[i].linien = linien(g, von: a, bis: b)
        }
        return e
    }

    /// Verteilt Angebote und Verkäufe auf Zeilen. schluessel liefert die Zeilen eines Angebots,
    /// verkaufSchluessel die Zeile eines Verkaufs (nil = wie das Angebot).
    static func verteile(_ l: [StatArtikel], feste: [String] = [], schluessel: (StatArtikel) -> [String],
                         verkaufSchluessel: ((StatArtikel, Verkauf) -> String)? = nil) -> [String: StatWert] {
        var d: [String: StatWert] = [:]
        for k in feste { d[k] = StatWert(name: k) }
        for a in l {
            let ks = schluessel(a)
            for k in ks { d[k, default: StatWert(name: k)].angebot(a) }
            for v in a.verkaeufe {
                if let vs = verkaufSchluessel { let k = vs(a, v); d[k, default: StatWert(name: k)].verkauf(v) }
                else { for k in ks { d[k, default: StatWert(name: k)].verkauf(v) } }
            }
        }
        return d
    }

    static func preisbereich(_ l: [StatArtikel]) -> StatTabelle {
        let p = l.map(\.stueckpreis)
        guard let lo = p.min(), let hi = p.max() else { return StatTabelle(id: "Preisbereich", kopf: "Preisbereich", zeilen: [], art: .preisbereich) }
        let n = hi > lo ? 18 : 1   // 18 gleich breite Bereiche wie BayWotch (Bild 224; Anzahl Vermutung, nicht geprüft)
        let w = n > 1 ? (hi - lo) / Double(n) : 1
        func idx(_ x: Double) -> Int { n == 1 ? 0 : min(n - 1, max(0, Int((x - lo) / w))) }
        let namen = (0..<n).map { i -> String in
            // Anzeige wie BayWotch (Bild 224): Obergrenze gerundet, nächste Untergrenze 1 Cent darüber
            let a = i == 0 ? lo : EUR.rund(lo + Double(i) * w) + 0.01, b = i == n - 1 ? hi : EUR.rund(lo + Double(i + 1) * w)
            return EUR.t(a) + " - " + EUR.zahl(b)
        }
        let d = verteile(l, feste: namen, schluessel: { [namen[idx($0.stueckpreis)]] })
        return StatTabelle(id: "Preisbereich", kopf: "Preisbereich", zeilen: namen.map { d[$0]! }, art: .preisbereich)
    }

    static func preisverlauf(_ l: [StatArtikel]) -> StatTabelle {
        func key(_ d: Date?) -> String { d.map { StatZeit.schluessel.string(from: $0) } ?? "~" }
        let d = verteile(l, schluessel: { [key($0.ende)] }, verkaufSchluessel: { _, v in key(v.zeit) })
        var zeilen = d.keys.sorted().map { k -> StatWert in
            var z = d[k]!
            if k == "~" { z.name = "Unbekannt"; z.grau = true }
            else if let t = StatZeit.leser.date(from: k + " 00:00:00") { z.datum = t; z.name = StatZeit.tag.string(from: t) + " (" + StatZeit.kurzTage[StatZeit.kalender.component(.weekday, from: t) - 1] + ")" }
            return z
        }
        if let i = zeilen.firstIndex(where: { $0.grau }) { zeilen.append(zeilen.remove(at: i)) }
        // Diagramm: je Verkaufstag Durchschnittspreis ohne und inkl. Versand (nur bekannte Verkaufszeitpunkte)
        var tag: [String: (Date, Double, Double, Int)] = [:]
        var ohneVersand = 0, summeV = 0.0, stueckV = 0, summeP = 0.0, stueck = 0
        for a in l {
            if a.versandEUR == nil && a.verkauft > 0 { ohneVersand += 1 }
            for v in a.verkaeufe {
                summeP += Double(v.stueck) * v.preis; stueck += v.stueck
                if let x = a.versandEUR { summeV += Double(v.stueck) * x; stueckV += v.stueck }
                guard let t = v.zeit else { continue }
                let k = key(t); var w = tag[k] ?? (StatZeit.kalender.startOfDay(for: t), 0, 0, 0)
                w.1 += Double(v.stueck) * v.preis; w.2 += Double(v.stueck) * (v.preis + (a.versandEUR ?? 0)); w.3 += v.stueck; tag[k] = w
            }
        }
        var t = StatTabelle(id: "Preisverlauf", kopf: "Datum", zeilen: zeilen, art: .preisverlauf)
        t.verlauf = tag.values.sorted { $0.0 < $1.0 }.map { ($0.0, $0.1 / Double($0.3), $0.2 / Double($0.3)) }
        let sP = stueck == 0 ? 0 : summeP / Double(stueck), sV = stueckV == 0 ? 0 : summeV / Double(stueckV)
        t.verlaufSchnitt = (sP, sP + sV)
        if let a = t.verlauf.first?.0, let b = t.verlauf.last?.0 {
            t.verlaufText = "Zeitraum: \(StatZeit.tag.string(from: a)) bis \(StatZeit.tag.string(from: b)) (\(StatZeit.tageZwischen(a, b) + 1) Tage)"
        }
        t.infos = [("Verkaufte Stückzahl", EUR.n(stueck)), ("Angebote ohne Angabe der Versandkosten", EUR.n(ohneVersand)),
                   ("ø Preis (ohne Versandkosten)", EUR.t(sP)), ("ø Versandkosten", EUR.t(sV)), ("ø Gesamtpreis", EUR.t(sP + sV))]
        t.hinweis = sofortHinweis(l)
        return t
    }

    static func sofortHinweis(_ l: [StatArtikel]) -> String {
        let alle = l.reduce(0) { $0 + $1.verkauftStueck }, bek = l.reduce(0) { $0 + $1.verkaeufe.filter { $0.zeit != nil }.reduce(0) { $0 + $1.stueck } }
        let q = alle == 0 ? 1 : Double(bek) / Double(alle)
        return "Sofortkauf-Genauigkeitsquote: \(EUR.p(q)). Anteil der verkauften Stückzahl mit bekanntem Verkaufszeitpunkt. Verkäufe ohne bekannten Zeitpunkt stehen in der grauen Zeile \"Unbekannt\" und fehlen in den zeitbezogenen Diagrammen."
    }

    static func zusatzoptionen(_ l: [StatArtikel]) -> StatTabelle {
        let d = verteile(l, feste: optionsListe, schluessel: { $0.optionen.isEmpty ? ["Keine Zusatzoption"] : $0.optionen })
        var t = StatTabelle(id: "Zusatzoptionen", kopf: "Zusatzoption", zeilen: optionsListe.map { d[$0]! })
        t.infos = [("Angebote mit akzeptiertem Preisvorschlag", EUR.n(l.filter(\.vorschlagAkzeptiert).count)),
                   ("Stückzahl mit Preisvorschlag verkauft", EUR.n(l.reduce(0) { $0 + $1.verkaeufe.filter(\.vorschlag).reduce(0) { $0 + $1.stueck } })),
                   ("Mindestpreis nicht erreicht", EUR.n(l.filter(\.mindestNichtErreicht).count)),
                   ("Anzahl Bilder in Angeboten", EUR.n(l.reduce(0) { $0 + $1.bilder })),
                   ("Anzahl gespeicherte Bilder", EUR.n(l.filter(\.bildGespeichert).count))]
        t.achse = optionsListe
        return t
    }

    static func auktionstypen(_ l: [StatArtikel]) -> StatTabelle {
        let namen = typen.map(\.1)
        let d = verteile(l, feste: namen, schluessel: { a in [typen.first { $0.0 == a.typ }?.1 ?? "Unbekannt"] })
        var zeilen = namen.map { d[$0]! }
        if let u = d["Unbekannt"] { zeilen.append(u) }
        var t = StatTabelle(id: "Auktionstypen", kopf: "Auktionstyp", zeilen: zeilen)
        t.infos = [("Durch Sofortkauf-Option beendete Angebote", EUR.n(l.filter { $0.istAuktion && $0.kombiSofort }.count))]
        t.achse = typen.map(\.2) + (d["Unbekannt"] != nil ? ["??"] : [])
        return t
    }

    static func laufzeiten(_ l: [StatArtikel]) -> StatTabelle {
        let namen = ["<1 Tag", "1 Tag"] + (2...30).map { "\($0) Tage" } + [">30 Tage", "Unbekannt"]
        func k(_ von: Date?, _ bis: Date?) -> String {
            guard let von, let bis else { return "Unbekannt" }
            let t = Int(floor((StatZeit.wand(bis) - StatZeit.wand(von)) / 86400))   // Uhrzeit wie angezeigt, ohne Sommerzeitsprung (Bild 229)
            return t < 1 ? "<1 Tag" : t == 1 ? "1 Tag" : t <= 30 ? "\(t) Tage" : ">30 Tage"
        }
        let d = verteile(l, feste: namen, schluessel: { [k($0.start, $0.ende)] }, verkaufSchluessel: { a, v in k(a.start, v.zeit) })
        var t = StatTabelle(id: "Laufzeiten", kopf: "Laufzeit", zeilen: namen.map { var z = d[$0]!; z.grau = $0 == "Unbekannt"; return z })
        t.achse = ["<", "1"] + (2...30).map(String.init) + [">", "??"]
        t.hinweis = sofortHinweis(l)
        return t
    }

    static let tagNamen = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag", "Unbekannt"]
    static func wochentage(_ l: [StatArtikel]) -> StatTabelle {
        func k(_ d: Date?) -> String { d.map { tagNamen[StatZeit.wochentag($0)] } ?? "Unbekannt" }
        let d = verteile(l, feste: tagNamen, schluessel: { [k($0.ende)] }, verkaufSchluessel: { _, v in k(v.zeit) })
        var t = StatTabelle(id: "Wochentage", kopf: "Tag", zeilen: tagNamen.map { var z = d[$0]!; z.grau = $0 == "Unbekannt"; return z })
        t.achse = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So", "??"]
        t.hinweis = sofortHinweis(l)
        return t
    }

    static func uhrzeit(_ l: [StatArtikel]) -> StatTabelle {
        let namen = (0..<24).map { String(format: "%02d-%02d", $0, $0 + 1) } + ["Unbekannt"]
        func h(_ d: Date?) -> Int { d.map { StatZeit.kalender.component(.hour, from: $0) } ?? 24 }
        let d = verteile(l, feste: namen, schluessel: { [namen[h($0.ende)]] }, verkaufSchluessel: { _, v in namen[h(v.zeit)] })
        var t = StatTabelle(id: "Uhrzeit", kopf: "Stunde", zeilen: namen.map { var z = d[$0]!; z.grau = $0 == "Unbekannt"; return z }, art: .uhrzeit)
        var m = Array(repeating: Array(repeating: 0.0, count: 8), count: 25)
        for a in l { for v in a.verkaeufe { m[h(v.zeit)][v.zeit.map(StatZeit.wochentag) ?? 7] += Double(v.stueck) * v.preis } }
        t.uhrzeitWochentag = m
        t.achse = (0..<24).map { String(format: "%02d", $0) } + ["??"]
        t.hinweis = sofortHinweis(l)
        return t
    }

    static func ebaySeiten(_ l: [StatArtikel]) -> StatTabelle {
        let namen = StatSeite.liste.map(\.1)
        let d = verteile(l, feste: namen, schluessel: { [StatSeite.name($0.site)] })
        let zeilen = d.values.sorted { ($0.angebote, -(namen.firstIndex(of: $0.name) ?? 999)) > ($1.angebote, -(namen.firstIndex(of: $1.name) ?? 999)) }
        var t = StatTabelle(id: "eBay Seiten", kopf: "eBay Seite", zeilen: zeilen, art: .seiten)
        t.achse = zeilen.map(\.name)
        return t
    }

    static func kategorien(_ l: [StatArtikel]) -> StatTabelle {
        var info: [String: (String, String, String, String)] = [:]
        let d = verteile(l, schluessel: { a in
            let k = "\(a.site)#\(a.katId)"
            if info[k] == nil { info[k] = (StatSeite.name(a.site), a.katPfad, "#\(a.katId)", "\(a.katKurz) (\(StatSeite.kuerzel(a.site))#\(a.katId))") }
            return [k]
        })
        let zeilen = d.map { k, w -> StatWert in var z = w; let i = info[k]!; z.name = i.1; z.extra = [i.0, i.2]; z.kurz = i.3; return z }
            .sorted { $0.umsatzAngebote != $1.umsatzAngebote ? $0.umsatzAngebote > $1.umsatzAngebote : $0.angebote > $1.angebote }
        var t = StatTabelle(id: "Kategorien", kopf: "Kategorie", extraKoepfe: ["eBay Seite", "Kategorie ID"], zeilen: zeilen, art: .torten)
        t.infos = [("Unterschiedliche Kategorien", EUR.n(zeilen.count))]
        return t
    }

    /// Schlagwörter aus den Artikelnamen: Wörter aus Buchstaben und Ziffern ab 3 Zeichen, nicht nur Ziffern, klein geschrieben.
    /// Ein Artikel zählt für ein Schlagwort, wenn ein Wort im Namen damit beginnt (am Ordner Avant gegen BayWotch geprüft, Bild 237).
    static func keywords(_ l: [StatArtikel]) -> StatTabelle {
        func istZeichen(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        let namen = l.map { Array($0.name.lowercased()) }
        var schlagwoerter = Set<String>()
        for n in namen {
            var w = ""
            for c in n + [" "] {
                if istZeichen(c) { w.append(c) } else {
                    if w.count >= 3 && !w.allSatisfy(\.isNumber) { schlagwoerter.insert(w) }
                    w = ""
                }
            }
        }
        let maxLaenge = schlagwoerter.map(\.count).max() ?? 0
        var d: [String: StatWert] = [:]
        for (i, a) in l.enumerated() {
            let n = namen[i]; var treffer = Set<String>()
            for p in n.indices where istZeichen(n[p]) && (p == 0 || !n[p - 1].isLetter) {
                var s = ""
                for q in p..<min(n.count, p + maxLaenge) {
                    s.append(n[q])
                    if s.count >= 3 && schlagwoerter.contains(s) { treffer.insert(s) }
                }
            }
            for k in treffer {
                d[k, default: StatWert(name: k)].angebot(a)
                a.verkaeufe.forEach { d[k]!.verkauf($0) }
            }
        }
        let zeilen = d.values.sorted { $0.umsatzAngebote != $1.umsatzAngebote ? $0.umsatzAngebote > $1.umsatzAngebote : ($0.angebote != $1.angebote ? $0.angebote > $1.angebote : $0.name < $1.name) }
        var t = StatTabelle(id: "Keywords", kopf: "Keyword", zeilen: zeilen, art: .torten)
        t.infos = [("Ausgewertete Keywords", EUR.n(zeilen.count))]
        return t
    }

    static func verkaeufer(_ l: [StatArtikel]) -> StatTabelle {
        var typ: [String: Int] = [:], profil: [String: (Int?, Bool)] = [:]
        let d = verteile(l, schluessel: { a in
            let k = a.verkaeufer.isEmpty ? "(unbekannt)" : a.verkaeufer
            typ[k] = a.vkTyp; profil[k] = (a.vkProfil, a.vkPrivatProfil); return [k]
        })
        func typText(_ t: Int?) -> String { t == 1 ? "Privat" : t == 2 ? "Gewerblich" : "" }
        let zeilen = d.map { k, w -> StatWert in var z = w; z.extra = [typText(typ[k])]; return z }
            .sorted { $0.umsatzAngebote != $1.umsatzAngebote ? $0.umsatzAngebote > $1.umsatzAngebote : $0.angebote > $1.angebote }
        var t = StatTabelle(id: "Verkäufer", kopf: "Verkäufer", extraKoepfe: ["Verkäufertyp"], zeilen: zeilen, art: .torten)
        let p = profil.values.compactMap(\.0)
        t.infos = [("Unterschiedliche Verkäufer", EUR.n(zeilen.count)),
                   ("Verkäufer mit privatem Bewertungsprofil", EUR.n(profil.values.filter(\.1).count)),
                   ("Höchstes Verkäufer-Bewertungsprofil", p.max().map(EUR.n) ?? ""),
                   ("Niedrigstes Verkäufer-Bewertungsprofil", p.min().map(EUR.n) ?? ""),
                   ("Verkäufertyp Privat/Gewerblich", "\(typ.values.filter { $0 == 1 }.count)/\(typ.values.filter { $0 == 2 }.count)")]
        return t
    }

    static func artikel(_ l: [StatArtikel]) -> StatTabelle {
        let d = verteile(l, schluessel: { [$0.name] })
        let zeilen = d.values.sorted { $0.umsatzAngebote != $1.umsatzAngebote ? $0.umsatzAngebote > $1.umsatzAngebote : $0.angebote > $1.angebote }
        var t = StatTabelle(id: "Artikel", kopf: "Artikelname", zeilen: zeilen, art: .torten)
        // Zustand: 1 = Neu, 2 = Gebraucht, sonst ohne Angabe (Zuordnung aus den Daten, Vermutung, nicht geprüft)
        t.infos = [("Unterschiedliche Artikel", EUR.n(zeilen.count)),
                   ("Zustand Neu/Gebraucht/Ohne Angabe", "\(l.filter { $0.zustand == 1 }.count)/\(l.filter { $0.zustand == 2 }.count)/\(l.filter { $0.zustand != 1 && $0.zustand != 2 }.count)"),
                   ("Überarbeitet", EUR.n(l.filter(\.ueberarbeitet).count))]
        return t
    }

    static func ordner(_ l: [StatArtikel], _ namen: [Int64: String]) -> StatTabelle {
        let d = verteile(l, schluessel: { [namen[$0.ordnerId] ?? "Ordner \($0.ordnerId)"] })
        let zeilen = d.values.sorted { $0.angebote != $1.angebote ? $0.angebote > $1.angebote : $0.name < $1.name }
        var t = StatTabelle(id: "Ordner", kopf: "Ordner", zeilen: zeilen, art: .torten)
        t.infos = [("Unterschiedliche Ordner", EUR.n(zeilen.count))]
        return t
    }
}

extension Datenbank {
    /// Liest die Felder für die Statistik. ordnerIds oder nummern grenzen ein; beides nil = komplette Datenbank.
    func statistikArtikel(ordnerIds: [Int64]?, nummern: [String]?, nurBeendete: Bool, nurErfolgreiche: Bool, ohneGeloeschteIgnorierte: Bool,
                          transaktionen: Bool = false, jetzt: Date = Date(), gruppeId: Int64? = nil) throws -> [StatArtikel] {
        var bed: [String] = [], werte: [Wert] = []
        if let g = gruppeId { bed.append("a.artikelgruppe_id = \(g)") }
        if let o = ordnerIds { bed.append("a.ordner_id IN (" + (o.isEmpty ? "-1" : o.map(String.init).joined(separator: ",")) + ")") }
        if let n = nummern { bed.append("a.article_no IN (" + (n.isEmpty ? "''" : n.map { _ in "?" }.joined(separator: ",")) + ")"); werte += n.map { .text($0) } }
        if nurBeendete { bed.append("a.finished=1") }
        if nurErfolgreiche { bed.append("COALESCE(a.quant_sold,0)>0") }
        if ohneGeloeschteIgnorierte { bed.append("a.ordner_id NOT IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))") }

        // Kategorienamen aus der Kategoriestruktur (nur geladene eBay Seiten)
        var kat: [String: (String, String)] = [:]
        try abfrage("SELECT cat_site_id, cat_id, COALESCE(cat_path,''), COALESCE(cat_desc,'') FROM kategorie") { st in
            let p = Datenbank.text(st, 2) ?? "", d = Datenbank.text(st, 3) ?? ""
            kat["\(Datenbank.zahl(st, 0) ?? 0)#\(Datenbank.zahl(st, 1) ?? 0)"] = ((p.isEmpty ? "" : p.replacingOccurrences(of: "|", with: "/") + "/") + d, d)
        }
        // Gebühren, Sofortkäufe bei Multi, Wiedereingestellt, Vorzeitig beendet, 2. Kategorie und Sofort & Neu entfernt (Entscheidung Nutzer
        // 15.11.2026: Felder, die eBay nicht mehr liefert, werden gelöscht); an ihrer Stelle stehen Konstanten, damit die Spaltennummern bleiben.
        let sql = """
            SELECT a.article_no, a.ordner_id, COALESCE(a.article_name,''), COALESCE(v.user_name,''), COALESCE(v.businesstype,0), v.profile, COALESCE(v.private_profile,0),
                   COALESCE(a.auction_type,0), COALESCE(a.quant_sold,0), COALESCE(a.quant_total,0), COALESCE(a.bid_count,0),
                   COALESCE(a.current_bid,0), COALESCE(a.buyitnow_price,0), COALESCE(a.start_price,0), a.shipping_cost, COALESCE(a.bestoffer_price,0),
                   COALESCE(a.quant_bestoffersold,0), 0,
                   (CASE WHEN COALESCE(a.exchange_rate,0)>0 THEN a.exchange_rate ELSE 1 END), COALESCE(a.finished,0), COALESCE(a.outofstock,0),
                   COALESCE(a.kombi_ends_buynow,0), a.start, a.ends,
                   COALESCE(a.item_site_id,-1), COALESCE(a.cat_1_id,0), COALESCE(a.kategorie_pfad,''), COALESCE(a.condition,0),
                   0, 0, 0,
                   COALESCE(a.currency_id,7), COALESCE(w.symbol,''), COALESCE(a.exchange_rate,0),
                   COALESCE(a.revised,0), '', 0, COALESCE(a.watch,0), COALESCE(a.newly_saved,0),
                   COALESCE(a.invalid,0), COALESCE(a.completed_data,1),
                   COALESCE(a.reserve_price_set,0), COALESCE(a.reserve_price_met,0), COALESCE(a.bestoffer_prop,0), COALESCE(a.pic_count,0), COALESCE(a.pic_saved,0),
                   COALESCE(a.variation,0), COALESCE(a.vari_upper_price,0),
                   COALESCE(a.picture,0), COALESCE(a.subtitle,''), 0, COALESCE(a.highlight,0), COALESCE(a.bold,0), COALESCE(a.border,0),
                   COALESCE(a.gallery_prop,0), COALESCE(a.top_home,0), COALESCE(a.top_search,0), COALESCE(a.pic_diashow,0), COALESCE(a.pic_xxl,0),
                   COALESCE(a.design_template,0), COALESCE(a.paypal_accept,0), COALESCE(a.private_auction,0), 0,
                   COALESCE(a.pieces_per_lot,1), COALESCE(a.shipping_cost_prop,0), COALESCE(a.premium,0), a.quant_sold,
                   a.artikelgruppe_id, NULLIF(a.neupreis_e4,0), COALESCE(a.neupreis_waehrung,'EUR'), NULLIF(a.max_gebot_e4,0), COALESCE(a.max_gebot_waehrung,'EUR'), COALESCE(w.code,'EUR')
            FROM artikel a LEFT JOIN verkaeufer v ON v.id=a.seller_id LEFT JOIN waehrung w ON w.id=a.currency_id
            WHERE \(bed.isEmpty ? "1" : bed.joined(separator: " AND "))
            """
        var l: [StatArtikel] = []
        try abfrage(sql, werte) { st in
            func i(_ n: Int32) -> Int { Int(Datenbank.zahl(st, n) ?? 0) }
            func s(_ n: Int32) -> String { Datenbank.text(st, n) ?? "" }
            func d(_ n: Int32) -> Double { sqlite3_column_double(st, n) }
            let kurs = d(18)
            func eur(_ n: Int32) -> Double { d(n) * kurs / 10000 }
            var a = StatArtikel(); a.kurs = kurs
            a.nummer = s(0); a.ordnerId = Int64(i(1)); a.name = s(2); a.verkaeufer = s(3); a.vkTyp = i(4)
            a.vkProfil = sqlite3_column_type(st, 5) == SQLITE_NULL ? nil : i(5); a.vkPrivatProfil = i(6) != 0
            a.typ = i(7); a.verkauft = i(8); a.gesamt = i(9); a.gebote = i(10)
            a.preisEUR = i(11) > 0 ? eur(11) : eur(12); a.sofortEUR = eur(12); a.startEUR = eur(13)
            a.versandEUR = sqlite3_column_type(st, 14) == SQLITE_NULL || i(14) < 0 ? nil : eur(14)
            a.vorschlagEUR = eur(15); a.vorschlagStueck = i(16)
            a.beendet = i(19) != 0; a.ausverkauft = i(20) != 0; a.kombiSofort = i(21) != 0
            a.start = StatZeit.datum(Datenbank.text(st, 22)); a.ende = StatZeit.datum(Datenbank.text(st, 23))
            a.ueberfaellig = !a.beendet && (a.ende.map { $0 < jetzt } ?? false)
            a.site = i(24); a.katId = i(25)
            if let k = kat["\(a.site)#\(a.katId)"] { a.katPfad = k.0; a.katKurz = k.1 }
            else if !s(26).isEmpty { a.katPfad = s(26).replacingOccurrences(of: "|", with: "/"); a.katKurz = a.katPfad.components(separatedBy: "/").last ?? a.katPfad }
            else { a.katPfad = "Kategoriestruktur nicht geladen"; a.katKurz = a.katPfad }
            a.zustand = i(27)
            let wid = i(31); a.waehrung = s(32).isEmpty ? "€" : s(32); a.waehrungOK = wid == 7 || d(33) > 0
            a.ueberarbeitet = i(34) != 0
            a.beobachten = i(37) != 0; a.neuGespeichert = i(38) != 0; a.ungueltig = i(39) != 0; a.unvollstaendig = i(40) == 0
            a.mindestNichtErreicht = i(41) != 0 && i(42) == 0 && a.beendet
            a.vorschlagAkzeptiert = i(43) == 3; a.bilder = i(44); a.bildGespeichert = i(45) != 0
            a.variante = i(46) != 0; a.varianteOben = eur(47)
            a.mengeBekannt = sqlite3_column_type(st, 66) != SQLITE_NULL
            // Zusatzoptionen (Spaltenzuordnung aus BayWotch 4; Galerie-Werte 1 und 4 Vermutung, nicht geprüft)
            var o: [String] = []
            let g = i(54)
            if i(48) != 0 { o.append("Bilderservice") }
            if !s(49).isEmpty { o.append("Untertitel") }
            if i(51) != 0 { o.append("Highlight") }
            if i(52) != 0 { o.append("Fett") }
            if i(53) != 0 { o.append("Rahmen") }
            if g == 2 || g == 4 { o.append("Galerie") }
            if i(55) != 0 { o.append("Top-Angebot Startseite") }
            if i(56) != 0 { o.append("Top-Angebot Kat./Suche") }
            if g == 1 { o.append("Top-Angebot Galerie") }
            if g == 5 { o.append("Galerie Plus") }
            if i(57) != 0 { o.append("Bilderschau") }
            if i(58) != 0 { o.append("XXL Bild") }
            if i(59) != 0 { o.append("Angebotsvorlage") }
            if i(41) != 0 { o.append("Mindestpreis") }
            if a.istAuktion && i(12) > 0 { o.append("Sofortkaufen-Option") }
            if i(60) != 0 { o.append("PayPal") }
            if i(61) != 0 { o.append("Nicht öffentliche Bieter") }
            if i(43) != 0 { o.append("Preisvorschlag möglich") }
            if i(63) > 1 { o.append("Als Posten eingestellt") }
            if i(64) == 3 { o.append("Versandkostenfrei") }
            if i(65) != 0 { o.append("Premium-Angebot Kat./Suche") }
            if a.variante { o.append("Varianten-Angebot") }
            a.optionen = o
            // Preisgruppe, Vergleichspreis und Max-Gebot in Euro (15.11.2026)
            a.gruppeId = sqlite3_column_type(st, 67) == SQLITE_NULL ? nil : Int64(i(67))
            func inEUR(_ n: Int32, _ c: Int32) -> (Double?, Bool) {
                guard sqlite3_column_type(st, n) != SQLITE_NULL else { return (nil, false) }
                let b = d(n) / 10000, code = s(c)
                if code == "EUR" { return (b, false) }
                if code == s(72) && d(33) > 0 { return (b * d(33), false) }
                return (nil, true)
            }
            (a.vergleichEUR, a.vergleichOhneKurs) = inEUR(68, 69)
            (a.maxEUR, a.maxOhneKurs) = inEUR(70, 71)
            l.append(a)
        }
        // Transaktionen (nur mit Option "Transaktionen nutzen, anstatt Verkaufshistorie")
        var tr: [String: [(Date?, Int, Double)]] = [:]
        if transaktionen && !l.isEmpty {
            let kurs = Dictionary(l.map { ($0.nummer, $0.kurs) }, uniquingKeysWith: { a, _ in a })
            try abfrage("SELECT article_no, purchase_date, COALESCE(quantity_purchased,1), COALESCE(price,0) FROM transaktion ORDER BY purchase_date") { st in
                let n = Datenbank.text(st, 0) ?? ""
                guard let k = kurs[n] else { return }
                tr[n, default: []].append((StatZeit.datum(Datenbank.text(st, 1)), Int(Datenbank.zahl(st, 2) ?? 1), sqlite3_column_double(st, 3) * k / 10000))
            }
        }
        for i in l.indices { l[i].verkaeufe = Datenbank.verkaeufe(l[i], transaktionen: tr[l[i].nummer]) }
        return l
    }

    /// Verkaufszeitpunkte eines Angebots (Regel am Ordner Avant gegen BayWotch Bild 230 geprüft)
    static func verkaeufe(_ a: StatArtikel, transaktionen: [(Date?, Int, Double)]?) -> [Verkauf] {
        guard a.verkauft > 0 else { return [] }
        if a.istAuktion { return [Verkauf(zeit: a.ende, stueck: a.verkauft, preis: a.preisEUR, sofort: a.kombiSofort, vorschlag: false)] }
        var r: [Verkauf] = []
        var rest = a.verkauft
        if let t = transaktionen {
            for (z, n, p) in t where rest > 0 {
                let m = min(n, rest); rest -= m
                r.append(Verkauf(zeit: z, stueck: m, preis: p > 0 ? p : a.preisEUR, sofort: true, vorschlag: false))
            }
            if rest > 0 { r.append(Verkauf(zeit: nil, stueck: rest, preis: a.preisEUR, sofort: true, vorschlag: false)) }
            return r
        }
        if a.gesamt <= 1 && !a.ausverkauft {
            let vorschlag = a.vorschlagStueck > 0 && a.vorschlagEUR > 0
            return [Verkauf(zeit: a.ende, stueck: a.verkauft, preis: vorschlag ? a.vorschlagEUR : a.preisEUR, sofort: true, vorschlag: vorschlag)]
        }
        return [Verkauf(zeit: nil, stueck: a.verkauft, preis: a.preisEUR, sofort: true, vorschlag: false)]
    }
}

enum EUR {
    static let f2: NumberFormatter = { let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal; f.minimumFractionDigits = 2; f.maximumFractionDigits = 2; return f }()
    static let f0: NumberFormatter = { let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal; return f }()
    /// Kaufmännisch auf Cent runden (BayWotch zeigt 3.055,505 als 3.055,51)
    static func rund(_ d: Double) -> Double { (d * 100).rounded(.toNearestOrAwayFromZero) / 100 }
    static func zahl(_ d: Double) -> String { f2.string(from: NSNumber(value: rund(d))) ?? "" }
    static func t(_ d: Double?) -> String { guard let d else { return "" }; return "€ " + zahl(d) }
    static func p(_ d: Double) -> String { String(format: "%.1f %%", d * 100).replacingOccurrences(of: ".", with: ",") }
    static func p2(_ d: Double) -> String { String(format: "%.2f %%", d * 100).replacingOccurrences(of: ".", with: ",") }
    static func n(_ i: Int) -> String { f0.string(from: NSNumber(value: i)) ?? "\(i)" }
}
