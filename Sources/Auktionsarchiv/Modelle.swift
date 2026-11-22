import Foundation

struct Waehrung { let id: Int64; let code: String; let symbol: String }

struct Ordner: Identifiable, Hashable {
    let id: Int64; let name: String; let ueberordnerId: Int64?; let anzeigen: Bool; let istLaufend: Bool; let funktion: Int; let anzahl: Int
    var aufgeklappt: Bool = false   // BayWotch tblFolder.expanded
    /// Ordner hat eine gespeicherte Suchmaske (BayWotch: Fernglas statt Ordnersymbol, Bild 049; 02 Bang&Olufsen ohne Suchmaske = normales Ordnersymbol).
    var hatSuche: Bool = false
    /// Ordner hat eine gespeicherte Lokale Suche (LotScout, Wunsch Nutzer 10.11.2026).
    var hatLokaleSuche: Bool = false
    /// BayWotch folder_activated: Ordner wird bei "Neue Artikel in allen aktivierten Ordnern hinzufügen" durchsucht (Handbuch Kap. 3.10, 3.11)
    var aktiviert: Bool = false
    /// BayWotch last_scan: letztes Hinzufügen neuer Artikel
    var letzterScan: String? = nil
    /// Ordnereigenschaft "Beim Aufräumen nicht anfassen" (Wunsch Nutzer 20.11.2026); gilt auch für die Unterordner
    var geschuetzt: Bool = false
    var istSystem: Bool { id == Datenbank.ordnerGeloescht || id == Datenbank.ordnerIgnorieren }
}

/// Ein Suchtreffer von eBay (noch nicht oder schon gespeichert).
struct Treffer: Hashable {
    let nummer: String; let titel: String; let gebotE4: Int64; let sofortE4: Int64; let waehrung: String; let gebote: Int
    let ende: String?; let start: String?; let verkaeufer: String; let verkaeuferBewertung: Int64?
    let bildURL: String?; let versandE4: Int64?; let kaufoptionen: String; let zustand: String?; let webURL: String?; let land: String?
    var verkauft: Int? = nil      // estimatedSoldQuantity der Browse API
    var kurs: Double? = nil       // Umrechnungskurs Originalwährung zu EUR laut eBay (nur bei ausländischen Angeboten)
    var beendet: Bool = false     // itemEndDate liegt in der Vergangenheit
    // Weitere Angaben der Browse API (10.11.2026, für Artikeldetails wie BayWotch)
    var ort: String? = nil              // itemLocation.city
    var verfuegbar: Int? = nil          // estimatedAvailabilities.estimatedAvailableQuantity
    var kategorieId: String? = nil      // categoryId
    var kategoriePfad: String? = nil    // categoryPath
    var verkaeuferProzent: Double? = nil // seller.feedbackPercentage
    var posten: Int? = nil              // lotSize
    /// BayWotch-Zustandscode aus conditionId der Browse API; nur belegte Fälle: 1000 Neu = 1, 3000 Gebraucht = 2,
    /// 7000 Als Ersatzteil = 11 (BayWotch-Codes siehe Zeile.zustandText). Andere conditionIds bleiben leer.
    var zustandCode: Int? = nil
    /// Angebotene Stückzahl ≈ noch verfügbar + verkauft (eBay liefert nur Schätzwerte).
    var mengeGesamt: Int? { verfuegbar.map { $0 + (verkauft ?? 0) } }
    /// shipToLocations.regionIncluded (nur beim Einzelabruf getItem), Namen mit Komma getrennt
    var versandNach: String? = nil
    // Nur beim Einzelabruf getItem (geprüft 15.11.2026 an echten Artikeln, Projekt_Tracking)
    var untertitel: String? = nil          // subtitle
    var gtin: String? = nil                // gtin, nur Ziffern (sonst z. B. "NichtZutreffend")
    var paypal: Bool? = nil                // paymentMethods enthält PAYPAL
    var mindestpreisErreicht: Bool? = nil  // reservePriceMet; fehlt, wenn kein Mindestpreis gesetzt ist
    var mindestgebotE4: Int64? = nil       // minimumPriceToBid
    var bieter: Int? = nil                 // uniqueBidderCount
    var kontoTyp: Int64? = nil             // seller.sellerAccountType: INDIVIDUAL = 1, BUSINESS = 2 (wie BayWotch verkaeufer.businesstype)
    var revision: String? = nil            // sellerItemRevision
    var nichtVorraetig = false             // estimatedAvailabilityStatus OUT_OF_STOCK
    var variante = false                   // Angebot mit Varianten (Abruf über die Artikelgruppe)
    /// Nur Abholung: eBay liefert keine shippingOptions (geprüft 15.11.2026 an <Artikelnummer> "Kein Versand - Nur Abholung";
    /// Angebote mit Versand liefern shippingOptions). Gespeichert wie BayWotch als shipping_to = -3 ("Nur Selbstabholer").
    var nurAbholung = false
}

/// Zusätzliche Felder für die Artikeldetails (wie BayWotch, Bild vom Nutzer 10.11.2026).
struct DetailDaten {
    var startpreisE4: Int64? = nil
    var mengeGesamt: Int? = nil
    var mengeVerkauft: Int? = nil
    /// Ergänzt 15.11.2026 wie BayWotch Bild 171: Versand nach, Verkaufsoptionen, geplantes Ende (origin_end) für "Laufzeit (31T)"
    var versandNach: String? = nil
    var verkaufsoptionen: String? = nil
    var geplantesEnde: String? = nil
    /// Ende nur angenommen, nicht von eBay bestätigt (Spalte ende_angenommen, 15.11.2026)
    var endeAngenommen = false
    var ort: String? = nil
    var land: String? = nil
    var seite: String? = nil
    var kategorie1: String? = nil
    var kategorie2: String? = nil
    var posten: Int? = nil
    var verkaeuferPunkte: Int64? = nil
    var verkaeuferProzent: Double? = nil
}

/// eBay-Site-IDs (eBay Developer Program). Für "eBay Seite" (item_site_id) gilt die Liste direkt; für "Land" (countrycode)
/// ist nur 77 = Deutschland belegt (BayWotch-Bild 10.11.2026), die übrigen Zuordnungen sind Vermutung, nicht geprüft.
enum EbaySeite {
    static let namen: [Int64: String] = [0: "USA", 2: "Kanada", 3: "Großbritannien", 15: "Australien", 16: "Österreich", 23: "Belgien (FR)",
        71: "Frankreich", 77: "Deutschland", 100: "eBay Motors (USA)", 101: "Italien", 123: "Belgien (NL)", 146: "Niederlande",
        186: "Spanien", 193: "Schweiz", 201: "Hongkong", 203: "Indien", 205: "Irland", 207: "Malaysia", 210: "Kanada (FR)",
        211: "Philippinen", 212: "Polen", 216: "Singapur"]
    static func name(_ code: Int64?) -> String? {
        guard let code, code > 0 || code == 0 else { return nil }
        return namen[code] ?? "Code \(code)"
    }
    static let kuerzel: [Int64: String] = [77: "DE", 16: "AT", 193: "CH", 3: "UK", 0: "US", 71: "FR", 101: "IT", 186: "ES", 146: "NL"]
}

struct ArtikelDaten {
    let treffer: Treffer; let beschreibung: String?
    var extra = ArtikelExtra()
}

/// Weitere Bilder und Artikelmerkmale von eBay (Browse API: additionalImages, localizedAspects).
/// Kamen beim Abgleich schon mit, wurden bis 09.11.2026 aber nicht gespeichert (Wunsch Nutzer: Ansicht wie bei eBay).
struct ArtikelExtra: Codable, Equatable {
    var bilder: [String] = []          // URLs der weiteren Bilder (ohne Hauptbild)
    var merkmale: [[String]] = []      // [Name, Wert]
    var leer: Bool { bilder.isEmpty && merkmale.isEmpty }
}

/// Felder der wählbaren Spalten (nur bei gespeicherten Artikeln aus der Datenbank gefüllt).
struct ZeilenExtra: Hashable {
    var gespeichert: String? = nil, seite: Int64? = nil, landISO: String? = nil, landCode: Int64? = nil, ort: String? = nil
    var versandNach: String? = nil, versandCode: Int64? = nil, kategoriePfad: String? = nil, kategorieId: Int64? = nil
    var beschreibung = false, posten: Int64? = nil, mengeGesamt: Int64? = nil, mengeVerkauft: Int64? = nil, nichtVorraetig = false
    var kurs: Double? = nil, variante = false, vPunkte: Int64? = nil, vProzent: Int64? = nil, vTyp: Int64? = nil
    var paypal = false, ean: String? = nil, ueberarbeitet = false, preisvorschlag: Int64? = nil
    var mindestpreis: Int64? = nil, mindestpreisErreicht: Int64? = nil, mindestgebotE4: Int64? = nil, bieter: Int64? = nil
    var startpreisE4: Int64? = nil
}

/// Eine Zeile der Artikelliste: gespeicherter Artikel oder Suchtreffer.
struct Zeile: Identifiable, Hashable {
    var id: String { nummer }
    let nummer: String; let titel: String; let ende: String
    let gebotE4: Int64; let sofortE4: Int64; let waehrungId: Int64; let gebote: Int
    var beobachtet: Bool; let bildURL: String?; let verkaeufer: String; let versandE4: Int64?
    let beendet: Bool; let kaufoptionen: String
    var gespeichertIn: String?; let aktualisiert: String?; let istTreffer: Bool
    var notiz: String? = nil   // BayWotch Spalte Notiz-Text (note_text)
    var start: String? = nil
    var zustand: Int? = nil
    var verkauft: Bool = false   // quant_sold > 0 oder (bei Auktion) Gebote, für das Statussymbol
    /// BayWotch-Flag "Vollständig" (completed_data): 0 = nur Daten aus der Suchliste, Beschreibung usw. noch nicht von eBay geladen.
    /// Beleg BayWotch-Datenbank: 469 Artikel mit completed_data = 0, davon nur 1 mit Beschreibung; bei 37.372 mit 1 haben 36.645 eine Beschreibung.
    var vollstaendig: Bool = true
    /// Preisgruppen (Access-Erweiterung des Nutzers, Reiter Preisgruppen 14.11.2026): Gruppe, Preis aus der Gruppe (früher Z-Neu Preis), Max-Gebot
    var gruppe: String? = nil
    var preisE4: Int64? = nil
    var maxGebotE4: Int64? = nil
    /// Währung von Vergleichspreis und Max-Gebot (Spalten neupreis_waehrung, max_gebot_waehrung) und Code der Artikelwährung (15.11.2026)
    var preisWaehrung = "EUR", maxWaehrung = "EUR", waehrungCode = "EUR"
    /// BayWotch-Flag "Neu gespeichert" (newly_saved, Handbuch Kap. 10) und Untertitel (subtitle, für die Textsuche Kap. 7.18)
    var neuGespeichert = false
    var untertitel: String? = nil
    /// Verkaufsoptionen Fett, Hervorgehoben, Rahmen (bold, highlight, border; BayWotch Optionen Kap. 12.8.1 "hervorheben")
    var fett = false, hervorgehoben = false, rahmen = false
    /// Weitere Felder für die wählbaren Spalten wie BayWotch-Feldauswahl (Bilder 292 bis 295, 15.11.2026)
    var x = ZeilenExtra()
    /// Ersparnis zum Gruppenpreis wie Access-Abfrage "Neu - %-Preis berechnen": (Preis minus aktuelles Gebot, sonst Sofortkauf) / Preis.
    /// Wird immer frisch berechnet, ohne Versandkosten (Nutzer 14.11.2026). Nur wenn ein Preis eingetragen ist.
    /// Korrektur 15.11.2026 (Prüfbericht Codex, Befund B): Beträge in verschiedenen Währungen nicht mehr als gleiche Einheit rechnen.
    /// Gleiche Währung: direkt. Sonst beide nach EUR, Artikelwährung über den Kurs von eBay (exchange_rate: EUR = Betrag * Kurs).
    /// Ohne passenden Kurs keine Zahl (ersparnis nil, ersparnisText "Währung?").
    var ersparnis: Double? {
        guard let p = preisE4, p > 0, let (pp, aa) = vergleichbar(p, preisWaehrung, aktuellE4, waehrungCode), pp > 0 else { return nil }
        return (pp - aa) / pp
    }
    var ersparnisText: String {
        if let e = ersparnis { return PG.prozent(e) }
        return (preisE4 ?? 0) > 0 ? "Währung?" : ""
    }
    /// Aktuelles Gebot (sonst Sofortkauf) über dem Max-Gebot; nil = nicht vergleichbar oder kein Max-Gebot
    var ueberMaxGebot: Bool? {
        guard let m = maxGebotE4, m > 0, let (mm, aa) = vergleichbar(m, maxWaehrung, aktuellE4, waehrungCode) else { return nil }
        return aa > mm
    }
    /// Betrag in EUR; nil, wenn die Währung weder EUR noch Artikelwährung mit Kurs ist
    func inEUR(_ e4: Int64, _ code: String) -> Double? {
        if code == "EUR" { return Double(e4) }
        if code == waehrungCode, let k = x.kurs, k > 0 { return Double(e4) * k }
        return nil
    }
    func vergleichbar(_ a: Int64, _ aCode: String, _ b: Int64, _ bCode: String) -> (Double, Double)? {
        if aCode == bCode { return (Double(a), Double(b)) }
        guard let x = inEUR(a, aCode), let y = inEUR(b, bCode) else { return nil }
        return (x, y)
    }
    /// Suchtreffer, der noch nicht in der Datenbank gespeichert ist (BayWotch: kleine Festplatte mit !).
    var ungespeichert: Bool { istTreffer && gespeichertIn == nil }
    /// BayWotch-Zustandscodes: 1 Neu, 2 Gebraucht, 11 Als Ersatzteil (abgeleitet aus Bild 049 und gleichnamigen Artikeln);
    /// übrige Codes nicht belegt, daher als Zahl angezeigt.
    var zustandText: String {
        switch zustand { case nil, 0: return ""; case 1: return "Neu"; case 2: return "Gebraucht"; case 11: return "Als Ersatzteil"; case let c?: return "Code \(c)" }
    }

    var aktuellE4: Int64 { gebotE4 > 0 ? gebotE4 : sofortE4 }
    var typ: String {
        let o = kaufoptionen.uppercased()
        if o.contains("SHOP") { return "Shop" }
        if o.contains("MULTI") { return "Multiauktion" }
        if o.contains("ANZEIGE") { return "Anzeige" }
        if o.contains("UNTERLEGENE") { return "Angebot an Unterlegene" }
        if o.contains("AUCTION") && o.contains("FIXED_PRICE") { return "Auktion + Sofort" }
        if o.contains("AUCTION") { return "Auktion" }
        if o.contains("FIXED_PRICE") { return o.contains("BEST_OFFER") ? "Festpreis + VS" : "Festpreis" }
        return ""
    }
    var restzeit: String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let d = f.date(from: ende) else { return "" }
        let s = Int(d.timeIntervalSinceNow)
        if s <= 0 { return "Beendet" }
        let t = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        return t > 0 ? "\(t)T \(h)h" : String(format: "%d:%02d", h, m)
    }
}

/// Suchmaske eines Ordners, gelesen aus tblSearchform (Tabelle suchmaske). Unbekannte Felder bleiben unveraendert in `roh`.
struct Suchmaske {
    var roh: [String: String]
    var suchtext: String
    var inBeschreibung: Bool
    var preisMin: Double
    var preisMax: Double
    var verkaeuferModus: Int   // 0 = alle, 1 = nur diese (BayWotch "Nur:"), sonstige Werte nicht belegt
    var verkaeufer: [String]

    init(_ r: [String: String]) {
        roh = r
        suchtext = (r["search_text1"] ?? "") + (r["search_text2"] ?? "")
        inBeschreibung = (r["search_in_desc"] ?? "0") != "0" && !(r["search_in_desc"] ?? "").isEmpty   // BayWotch: -1 = ja (11 Masken), 0 = nein
        let p = (r["price"] ?? "").split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0 }
        preisMin = p.count > 0 ? p[0] : 0
        preisMax = p.count > 1 ? p[1] : 0
        // seller_1 kommt in den Daten in drei Formen vor: "1,a|b", "2,a" und ohne Ziffer ("a,b,c" oder "a").
        // Nur die Form mit Ziffer wird zerlegt; sonst bleibt der Wert unverändert (Modus -1 = Bedeutung nicht belegt).
        if let s = r["seller_1"], let k = s.firstIndex(of: ","), let modus = Int(s[..<k]) {
            verkaeuferModus = modus
            verkaeufer = s[s.index(after: k)...].split(separator: "|").map(String.init)
        } else if let s = r["seller_1"], !s.isEmpty {
            verkaeuferModus = -1; verkaeufer = [s]
        } else { verkaeuferModus = 0; verkaeufer = [] }
        verkaeuferOriginal = verkaeufer
    }
    let verkaeuferOriginal: [String]

    /// Felder, die BayWotch in praktisch jeder Suchmaske speichert, mit dem häufigsten Wert aus tblSearchform
    /// (Auszählung 08.11.2026 in baywotch_prototyp_v2.sqlite: je Feld 1.517 bis 1.750 Masken, häufigster Wert "0" bzw. "0,0").
    static let standardFelder: [String: String] = [
        "cat": "0,0", "buy_type": "0", "condition": "0", "business_type": "0", "currency_id": "0",
        "shipping_free_mode": "0", "paypal_mode": "0", "lots_mode": "0", "sort_prop": "0", "max_hits": "0",
        "autosave": "0", "only_unsaved": "0", "only_finished": "0",
        "stat_selection_mode": "0", "stat_exclude_deleted": "0", "stat_only_finished": "0", "stat_only_successful": "0",
        "stat_split_sales": "0", "stat_split_insertfee": "0", "stat_use_transaction_model": "0"]

    /// Zurueck in die Felder der Tabelle. search_text1 hat in BayWotch hoechstens 255 Zeichen, der Rest steht in search_text2.
    var werte: [String: String] {
        var r = roh
        for (k, v) in Suchmaske.standardFelder where r[k] == nil { r[k] = v }
        let t = suchtext
        if t.count > 255 { r["search_text1"] = String(t.prefix(255)); r["search_text2"] = String(t.dropFirst(255)) }
        else { r["search_text1"] = t; r.removeValue(forKey: "search_text2") }
        r["search_in_desc"] = inBeschreibung ? "-1" : "0"
        func z(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }
        if preisMin > 0 || preisMax > 0 || r["price"] != nil { r["price"] = " \(z(preisMin)), \(z(preisMax))" }
        if verkaeufer == verkaeuferOriginal { /* unverändert: seller_1 bleibt wie gelesen */ }
        else if verkaeufer.isEmpty { r.removeValue(forKey: "seller_1") }
        else { r["seller_1"] = "\(verkaeuferModus <= 0 ? 1 : verkaeuferModus),\(verkaeufer.joined(separator: "|"))" }
        return r
    }
    var leer: Bool { suchtext.trimmingCharacters(in: .whitespaces).isEmpty && verkaeufer.isEmpty && kategorie.isEmpty }
}

enum Geld {
    static func text(_ e4: Int64?, _ w: Waehrung?) -> String {
        guard let e4 else { return "" }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE"); f.numberStyle = .decimal
        f.minimumFractionDigits = 2; f.maximumFractionDigits = 4
        let zahl = f.string(from: NSDecimalNumber(value: e4).dividing(by: NSDecimalNumber(value: 10000))) ?? ""
        guard let w else { return zahl }
        return w.code == "EUR" ? zahl + " €" : zahl + " " + w.code
    }
}
