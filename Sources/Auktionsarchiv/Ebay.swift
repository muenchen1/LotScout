import Foundation

/// eBay Browse API mit dem eigenen Schluessel (Anwendungstoken, kein Nutzerkonto).
/// Schlüssel: eigener Schlüssel des Nutzers, im macOS-Schlüsselbund oder (bisheriger Weg) in ~/.auktionsarchiv/ebay_production.json (EbayZugang.swift, 21.11.2026).
final class EbayClient {
    /// Wird gerufen, wenn ein eBay-Abruf ohne Schlüssel versucht wird (öffnet den Assistenten eBay-Zugang)
    var zugangFehlt: (() -> Void)?
    private var token: String?
    private var tokenBis = Date.distantPast
    private let marktplatz = "EBAY_DE"
    var protokoll: ((String, Int) -> Void)?
    /// Meldung für das Ereignisprotokoll bei einem echten eBay-Fehler (Wunsch Nutzer 14.11.2026: alles im Ereignisprotokoll)
    var fehlerMeldung: ((String) -> Void)?
    private let zaehlerSperre = NSLock()
    private var zAbrufe = 0, zFehler = 0
    /// Abrufe (ohne Zugang/token) und Fehler seit dem letzten Abholen; für "(n eBay-Abrufe, alle OK)" am Ereignis
    func zaehlerAbholen() -> (abrufe: Int, fehler: Int) {
        zaehlerSperre.lock(); defer { zaehlerSperre.unlock() }
        let r = (zAbrufe, zFehler); zAbrufe = 0; zFehler = 0; return r
    }
    static func klartext(_ aufruf: String) -> String {
        ["token": "Zugang", "suche": "Suche", "artikel": "Artikel", "artikelgruppe": "Artikelgruppe",
         "taxonomy_tree_id": "Kategorie-Version", "taxonomy_category_tree": "Kategoriebaum"][aufruf] ?? aufruf
    }
    static func statusText(_ c: Int) -> String {
        switch c {
        case 200..<300: return "OK"
        case 0: return "keine Verbindung"
        case 400: return "400 ungültige Anfrage"
        case 401: return "401 nicht berechtigt"
        case 403: return "403 verboten"
        case 404: return "404 nicht gefunden"
        case 429: return "429 zu viele Abrufe"
        case 500...: return "\(c) Fehler bei eBay"
        default: return "\(c)"
        }
    }
    /// Zählt einen Abruf und meldet echte Fehler. Nicht gemeldet, weil vom Abgleich selbst behandelt und protokolliert:
    /// Artikel 404 (nicht mehr abrufbar) und 400 mit errorId 11006 (Angebot mit Varianten, wird über die Artikelgruppe geholt).
    private func zaehle(_ aufruf: String, _ code: Int, url: URL, json: [String: Any]) {
        let ok = (200..<300).contains(code)
        let ids = (json["errors"] as? [[String: Any]])?.compactMap { $0["errorId"] as? Int } ?? []
        let behandelt = ((aufruf == "artikel" || aufruf == "artikelgruppe") && code == 404) || (aufruf == "artikel" && code == 400 && ids.contains(11006))
        zaehlerSperre.lock()
        if aufruf != "token" { zAbrufe += 1 }
        if !ok && !behandelt { zFehler += 1 }
        zaehlerSperre.unlock()
        guard !ok && !behandelt else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let detail = q.first { ["legacy_item_id", "item_group_id", "q", "marketplace_id"].contains($0.name) }?.value.map { " \($0)" } ?? ""
        let nachricht = ((json["errors"] as? [[String: Any]])?.first?["message"] as? String).map { " (\($0))" } ?? ""
        fehlerMeldung?("\(EbayClient.klartext(aufruf))\(detail): \(EbayClient.statusText(code))\(nachricht)")
    }

    private func schluessel() throws -> EbayZugang.Werte {
        guard let (w, _) = EbayZugang.lesen() else { zugangFehlt?(); throw Datenbank.Fehler(EbayZugang.fehltText) }
        return w
    }

    /// Nach Ändern oder Entfernen des Schlüssels: gespeichertes Token verwerfen
    func zugangGeaendert() { token = nil; tokenBis = .distantPast }

    private func tokenAbruf(_ k: EbayZugang.Werte) async throws -> (Int, Data, URLRequest) {
        var r = URLRequest(url: URL(string: "https://api.ebay.com/identity/v1/oauth2/token")!)
        r.httpMethod = "POST"
        r.setValue("Basic " + Data("\(k.app_id):\(k.cert_id)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = "grant_type=client_credentials&scope=https%3A%2F%2Fapi.ebay.com%2Foauth%2Fapi_scope".data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        protokoll?("token", code)
        return (code, data, r)
    }

    private func zugang() async throws -> String {
        if let token, Date() < tokenBis { return token }
        let k = try schluessel()
        let (code, data, r) = try await tokenAbruf(k)
        zaehle("token", code, url: r.url!, json: ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:])
        guard code == 200, let j = try JSONSerialization.jsonObject(with: data) as? [String: Any], let t = j["access_token"] as? String else {
            throw Datenbank.Fehler("eBay-Zugang fehlgeschlagen (HTTP \(code))")
        }
        token = t
        tokenBis = Date().addingTimeInterval(Double((j["expires_in"] as? Int) ?? 7200) - 120)
        return t
    }

    /// Prüft eingegebene Werte mit einem Token-Abruf (ein eBay-Abruf), speichert nichts. Text in Klartext für den Nutzer.
    func pruefeZugang(_ k: EbayZugang.Werte) async -> (ok: Bool, text: String) {
        do {
            let (code, data, _) = try await tokenAbruf(k)
            let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if code == 200, let t = j["access_token"] as? String {
                token = t; tokenBis = Date().addingTimeInterval(Double((j["expires_in"] as? Int) ?? 7200) - 120)
                return (true, "Zugang in Ordnung.")
            }
            let grund = (j["error_description"] as? String) ?? (j["error"] as? String) ?? ""
            switch code {
            case 401: return (false, "eBay lehnt App ID oder Cert ID ab (401\(grund.isEmpty ? "" : ": " + grund)). Bitte die Werte des Production-Schlüssels prüfen. Ein neuer Schlüssel bleibt gesperrt, bis bei eBay \"Marketplace Account Deletion\" eingerichtet oder eine Ausnahme beantragt ist.")
            case 0: return (false, "Keine Verbindung zu eBay. Internetverbindung prüfen.")
            default: return (false, "eBay-Zugang nicht möglich: \(EbayClient.statusText(code))\(grund.isEmpty ? "" : " (" + grund + ")")")
            }
        } catch { return (false, "Keine Verbindung zu eBay (\(error.localizedDescription)).") }
    }

    private func holen(_ url: URL, aufruf: String, markt: String? = nil) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: url)
        r.setValue("Bearer " + (try await zugang()), forHTTPHeaderField: "Authorization")
        r.setValue(markt ?? marktplatz, forHTTPHeaderField: "X-EBAY-C-MARKETPLACE-ID")
        r.setValue("contextualLocation=country%3DDE", forHTTPHeaderField: "X-EBAY-C-ENDUSERCTX")
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        protokoll?(aufruf, code)
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        zaehle(aufruf, code, url: url, json: j)
        return (code, j)
    }

    /// Für Abrufe außerhalb der Browse API (z. B. Taxonomy API in KategorieAuswahl.swift)
    func rohHolen(_ url: URL, aufruf: String) async throws -> (Int, [String: Any]) { try await holen(url, aufruf: aufruf) }

    /// Zustand einheitlich wie die eBay-Hauptgruppen (Wunsch Nutzer 22.11.2026): 1 Neu, 2 Gebraucht, 11 Ersatzteil.
    /// conditionId laut eBay: 1000 Neu, 1500 Neu: Sonstige, 1750 Neu mit Fehlern -> Neu; 2000 bis 6000 (Refurbished, generalüberholt,
    /// Gebraucht, Sehr gut, Gut, Akzeptabel) -> Gebraucht; 7000 Als Ersatzteil/defekt -> Ersatzteil. Unbekannt oder fehlend -> nil.
    static func zustandCode(_ conditionId: String?) -> Int? {
        guard let s = conditionId, let n = Int(s) else { return nil }
        switch n { case 1000..<2000: return 1; case 2000..<7000: return 2; case 7000: return 11; default: return nil }
    }

    /// Suche mit den Werten einer BayWotch-Suchmaske. Liefert bis zu `maximal` Treffer, sortiert nach Ende.
    /// Filter laut eBay-Liste der Suchfilter (developer.ebay.com/api-docs/buy/static/ref-buy-browse-filters.html, geprüft 10.11.2026).
    /// abgebrochen: wird nach jeder Seite gefragt (Stop, 15.11.2026 Prüfbericht Codex Abend); bei true endet die Suche mit Fehler,
    /// es wird nichts gespeichert und kein Suchzeitpunkt gesetzt.
    func suche(_ m: Suchmaske, maximal maximalVorgabe: Int = 1000, startAb: Date? = nil, abgebrochen: @escaping () async -> Bool = { false },
               fortschritt: (Int, Int) -> Void) async throws -> (treffer: [Treffer], hinweise: [String]) {
        var hinweise: [String] = []
        var filter: [String] = []
        let maximal = m.maxTreffer > 0 ? min(m.maxTreffer, maximalVorgabe) : maximalVorgabe
        // Währungs-IDs wie Tabelle waehrung (Teil 7 Abschnitt 7): 1 USD, 2 CAD, 3 GBP, 5 AUD, 7 EUR. Korrektur 12.11.2026 (Prüfbericht Codex): vorher immer EUR.
        let waehrungCode = ["1": "USD", "2": "CAD", "3": "GBP", "5": "AUD", "7": "EUR"][String(m.waehrung)] ?? "EUR"
        if m.preisMin > 0 || m.preisMax > 0 {
            filter.append("price:[\(m.preisMin > 0 ? String(m.preisMin) : "")..\(m.preisMax > 0 ? String(m.preisMax) : "")]")
            filter.append("priceCurrency:\(waehrungCode)")
        }
        if m.ende > 0 {
            let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
            filter.append("itemEndDate:[..\(iso.string(from: Date().addingTimeInterval(Double(m.ende) * 3600)))]")
        }
        // BayWotch Option "nur neu eingestellte Artikel einlesen" (Handbuch Kap. 12.5.2): nur Angebote, die seit dem letzten Einlesen
        // begonnen haben. eBay-Filter itemStartDate (Liste der Suchfilter, developer.ebay.com/api-docs/buy/static/ref-buy-browse-filters.html).
        if let s = startAb, s < Date() {
            let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
            filter.append("itemStartDate:[\(iso.string(from: s))..]")
        }
        switch m.zustand {
        case 1: filter.append("conditionIds:{1000}")
        case 2: filter.append("conditions:{USED}")
        case 11: filter.append("conditionIds:{7000}")
        default: break
        }
        if m.verkaeufertyp == 1 { filter.append("sellerAccountTypes:{INDIVIDUAL}") }
        if m.verkaeufertyp == 2 { filter.append("sellerAccountTypes:{BUSINESS}") }
        if !m.geboteVon.isEmpty || !m.geboteBis.isEmpty { filter.append("bidCount:[\(m.geboteVon)..\(m.geboteBis)]") }
        switch m.auktionstyp {
        case 1: filter.append("buyingOptions:{AUCTION}")
        case 2: filter.append("buyingOptions:{FIXED_PRICE}")
        case 3: filter.append("buyingOptions:{BEST_OFFER}")
        // "Alle": ausdrücklich Auktion und Sofortkauf. Ohne Angabe liefert eBay nur Angebote mit Sofortkauf; reine Auktionen fehlten
        // (Filtertest 10.11.2026: ohne Filter 200 von 200 mit FIXED_PRICE, reine Auktionen 0).
        default: filter.append("buyingOptions:{FIXED_PRICE|AUCTION}")
        }
        // Ort wie BayWotch: Art 0 = nur auf dieser eBay-Seite (Marktplatz), Art 2 = Versand nach Land; Art 1 nicht belegt
        let o = m.ortTeile
        let markt = SuchListen.marktplatz[o.seite] ?? "EBAY_DE"
        var lieferland: String? = nil
        if o.art == 2 { lieferland = SuchListen.landISO[o.land] ?? "DE" }
        if o.art == 1 { hinweise.append("Ort-Code \(m.ortCode): Bedeutung nicht belegt; nur eBay-Seite angewendet.") }
        if m.versandfrei { filter.append("maxDeliveryCost:0"); if lieferland == nil { lieferland = "DE" } }
        if let l = lieferland { filter.append("deliveryCountry:\(l)") }
        if !m.naehePLZ.isEmpty, !m.naeheKm.isEmpty {
            filter += ["deliveryOptions:{SELLER_ARRANGED_LOCAL_PICKUP}", "pickupCountry:DE", "pickupPostalCode:\(m.naehePLZ)",
                       "pickupRadius:\(m.naeheKm)", "pickupRadiusUnit:km"]
        }
        if m.inBeschreibung { filter.append("searchInDescription:true") }
        if !m.mengeVon.isEmpty || !m.mengeBis.isEmpty { hinweise.append("Menge: eBay bietet keinen Filter für die Stückzahl; nicht angewendet.") }
        if m.verkaeuferModus == 1, !m.verkaeufer.isEmpty { filter.append("sellers:{\(m.verkaeufer.joined(separator: "|"))}") }
        if m.verkaeuferModus == -1 { hinweise.append("Verkäuferfeld ohne Kennziffer (Bedeutung in BayWotch nicht belegt); Filter nicht angewendet.") }
        if m.verkaeuferModus == 2 { hinweise.append("Verkäufer ausschließen wird von der eBay-Suche nicht unterstützt; Filter nicht angewendet.") }

        // Suche nur nach Verkäufer (Fehler gemeldet 18.11.2026, Ordner 00 Laufend, Verkäufer pummel1980): die eBay-Suche verlangt
        // q oder category_ids (Fehler 12001). BayWotch konnte das über die alte Finding API ohne Suchwort. Umgehung: Kategorie 0
        // (alle Kategorien), geprüft 18.11.2026 mit Verkäufer klang_und_design: 300 Treffer, alle von diesem Verkäufer.
        let ohneSuchwort = m.suchtext.trimmingCharacters(in: .whitespaces).isEmpty && m.kategorie.isEmpty
        let nurVerkaeufer = ohneSuchwort && m.verkaeuferModus == 1 && !m.verkaeufer.isEmpty
        if ohneSuchwort && !nurVerkaeufer {
            throw Datenbank.Fehler("eBay-Suche braucht einen Suchtext, eine Kategorie oder einen Verkäufer.")
        }
        if nurVerkaeufer { hinweise.append("Suche nur nach Verkäufer: in allen Kategorien gesucht.") }

        var alle: [Treffer] = []
        var offset = 0, gesamt = 0
        repeat {
            var c = URLComponents(string: "https://api.ebay.com/buy/browse/v1/item_summary/search")!
            let sortierung = [1: "newlyListed", 2: "price", 3: "-price"][m.reihenfolge] ?? "endingSoonest"
            var q = [URLQueryItem(name: "limit", value: String(min(200, maximal))),
                     URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "sort", value: sortierung)]
            if !m.suchtext.trimmingCharacters(in: .whitespaces).isEmpty { q.append(URLQueryItem(name: "q", value: m.suchtext)) }
            if !m.kategorie.isEmpty { q.append(URLQueryItem(name: "category_ids", value: m.kategorie)) }
            else if nurVerkaeufer { q.append(URLQueryItem(name: "category_ids", value: "0")) }
            if !filter.isEmpty { q.append(URLQueryItem(name: "filter", value: filter.joined(separator: ","))) }
            c.queryItems = q
            let (code, j) = try await holen(c.url!, aufruf: "suche", markt: markt)
            guard code == 200 else {
                let msg = ((j["errors"] as? [[String: Any]])?.first?["message"] as? String) ?? "HTTP \(code)"
                throw Datenbank.Fehler("eBay-Suche fehlgeschlagen: \(msg)")
            }
            gesamt = j["total"] as? Int ?? 0
            let items = j["itemSummaries"] as? [[String: Any]] ?? []
            alle += items.compactMap(EbayClient.treffer)
            offset += 200
            fortschritt(alle.count, min(gesamt, maximal))
            if items.isEmpty { break }
            if await abgebrochen() { throw Datenbank.Fehler("Suche mit Stop abgebrochen nach \(alle.count) von \(min(gesamt, maximal)) Treffern; nichts gespeichert") }
        } while offset < min(gesamt, maximal)
        // Korrektur 12.11.2026 (Prüfbericht Codex): eBay liefert ganze Seiten zu 200; ohne Kürzung kamen bei Max. Treffer 201 bis zu 400.
        if alle.count > maximal { alle = Array(alle.prefix(maximal)) }
        if gesamt > maximal { hinweise.append("eBay meldet \(gesamt) Treffer; geladen wurden die ersten \(maximal).") }
        // Währung (Wunsch Nutzer 14.11.2026): die Browse API hat keinen Filter für die Währung des Angebots (priceCurrency gehört nur
        // zum Preisfilter, developer.ebay.com/api-docs/buy/static/ref-buy-browse-filters.html). Daher hier nach der Originalwährung aussortieren.
        if m.waehrung != 0 {
            let vorher = alle.count
            alle = alle.filter { $0.waehrung == waehrungCode }
            if vorher > alle.count { hinweise.append("Währung \(waehrungCode): \(vorher - alle.count) Treffer in anderer Währung ausgeblendet (eBay bietet keinen Währungsfilter).") }
        }
        // Preisbereich nachprüfen (22.11.2026, Abnahmepunkt 5): eBay liefert beim Preisfilter auch Auktionen, deren aktuelles Gebot knapp
        // unter der Untergrenze liegt (Filtertest 22.11.2026: 11 von 53 GBP-Treffern mit Gebot 8,64 bis 9,99 bei 10 bis 20 GBP).
        // Ausgeblendet wird nur ein Treffer in der Filterwährung, bei dem weder Gebot noch Sofortkaufpreis im Bereich liegt.
        if m.preisMin > 0 || m.preisMax > 0 {
            let lo = m.preisMin > 0 ? Int64((m.preisMin * 10000).rounded()) : Int64.min, hi = m.preisMax > 0 ? Int64((m.preisMax * 10000).rounded()) : Int64.max
            func imBereich(_ w: Int64) -> Bool { w > 0 && w >= lo && w <= hi }
            let vorher = alle.count
            alle = alle.filter { $0.waehrung != waehrungCode || imBereich(Int64($0.gebotE4)) || imBereich(Int64($0.sofortE4)) || ($0.gebotE4 <= 0 && $0.sofortE4 <= 0) }
            if vorher > alle.count {
                let zahlText = { (d: Double) -> String in let f = NumberFormatter(); f.locale = Locale(identifier: "de_DE"); f.minimumFractionDigits = 0; f.maximumFractionDigits = 2; return f.string(from: NSNumber(value: d)) ?? String(d) }
                let bereich = m.preisMin > 0 && m.preisMax > 0 ? "\(zahlText(m.preisMin)) bis \(zahlText(m.preisMax))" : (m.preisMin > 0 ? "ab \(zahlText(m.preisMin))" : "bis \(zahlText(m.preisMax))")
                hinweise.append("Preis \(bereich) \(waehrungCode): \(vorher - alle.count) Treffer außerhalb des Bereichs ausgeblendet (eBay liefert sie trotz Preisfilter).") }
        }
        return (alle, hinweise)
    }

    /// Einzelabruf ueber die alte Artikelnummer (Abgleich, Details). nil = bei eBay nicht (mehr) verfuegbar.
    func artikel(_ nummer: String) async throws -> ArtikelDaten? {
        var c = URLComponents(string: "https://api.ebay.com/buy/browse/v1/item/get_item_by_legacy_id")!
        c.queryItems = [URLQueryItem(name: "legacy_item_id", value: nummer)]
        let (code, j) = try await holen(c.url!, aufruf: "artikel")
        if code == 404 { return nil }
        let fehlerIds = (j["errors"] as? [[String: Any]])?.compactMap { $0["errorId"] as? Int } ?? []
        // 11006: Angebot mit Varianten (z. B. Stückzahl/Farbe). Dann über die Artikelgruppe abrufen; Beleg: Test 08.11.2026, Artikel <Artikelnummer>.
        if code == 400, fehlerIds.contains(11006) { return try await artikelGruppe(nummer) }
        guard code == 200, let t = EbayClient.treffer(j) else {
            let msg = ((j["errors"] as? [[String: Any]])?.first?["message"] as? String) ?? ""
            throw Datenbank.Fehler("Abruf \(nummer): HTTP \(code) \(msg)")
        }
        return ArtikelDaten(treffer: t, beschreibung: j["description"] as? String, extra: EbayClient.extra(j))
    }

    /// Diagnose (17.11.2026): Rohantwort von get_item_by_legacy_id, nichts wird gespeichert.
    func rohArtikel(_ nummer: String) async throws -> (Int, [String: Any]) {
        var c = URLComponents(string: "https://api.ebay.com/buy/browse/v1/item/get_item_by_legacy_id")!
        c.queryItems = [URLQueryItem(name: "legacy_item_id", value: nummer)]
        return try await holen(c.url!, aufruf: "diagnose")
    }

    /// Angebot mit Varianten: alle Varianten holen, die günstigste als Preis nehmen (wie die Trefferliste der Suche).
    func artikelGruppe(_ nummer: String) async throws -> ArtikelDaten? {
        var c = URLComponents(string: "https://api.ebay.com/buy/browse/v1/item/get_items_by_item_group")!
        c.queryItems = [URLQueryItem(name: "item_group_id", value: nummer)]
        let (code, j) = try await holen(c.url!, aufruf: "artikelgruppe")
        if code == 404 { return nil }
        guard code == 200, let items = j["items"] as? [[String: Any]], !items.isEmpty else { throw Datenbank.Fehler("Abruf Artikelgruppe \(nummer): HTTP \(code)") }
        let guenstigste = items.min { EbayClient.e4($0["price"]) < EbayClient.e4($1["price"]) }!
        var g = guenstigste; g["legacyItemId"] = nummer
        guard var t = EbayClient.treffer(g) else { return nil }
        t.variante = true
        // Korrektur 22.11.2026 (Vergleich mit BayWotch, <Artikelnummer>): verkaufte und verfügbare Menge gelten für das ganze Angebot,
        // also Summe über alle Varianten; vorher nur die Werte der günstigsten Variante (eBay-Seite "8 verkauft", LotScout 2).
        t.verkauft = EbayClient.variantenSumme(items, "estimatedSoldQuantity") ?? t.verkauft
        t.verfuegbar = EbayClient.variantenSumme(items, "estimatedAvailableQuantity") ?? t.verfuegbar
        t.nichtVorraetig = items.allSatisfy { (($0["estimatedAvailabilities"] as? [[String: Any]])?.first?["estimatedAvailabilityStatus"] as? String) == "OUT_OF_STOCK" }
        let beschreibung = ((j["commonDescriptions"] as? [[String: Any]])?.first?["description"] as? String) ?? (guenstigste["description"] as? String)
        return ArtikelDaten(treffer: t, beschreibung: beschreibung, extra: EbayClient.extra(guenstigste))
    }

    // MARK: Umwandlung

    /// Summe eines Mengenfelds aus estimatedAvailabilities über alle Varianten; nil, wenn keine Variante den Wert liefert.
    static func variantenSumme(_ items: [[String: Any]], _ feld: String) -> Int? {
        let werte = items.compactMap { (($0["estimatedAvailabilities"] as? [[String: Any]])?.first?[feld] as? Int) }
        return werte.isEmpty ? nil : werte.reduce(0, +)
    }

    /// Weitere Bilder (additionalImages) und Artikelmerkmale (localizedAspects) aus der Antwort von getItem.
    static func extra(_ j: [String: Any]) -> ArtikelExtra {
        let b = (j["additionalImages"] as? [[String: Any]])?.compactMap { $0["imageUrl"] as? String } ?? []
        let m = (j["localizedAspects"] as? [[String: Any]])?.compactMap { a -> [String]? in
            guard let n = a["name"] as? String, let v = a["value"] as? String else { return nil }
            return [n, v]
        } ?? []
        return ArtikelExtra(bilder: b, merkmale: m)
    }

    /// Geldbetrag in 1/10000 der Originalwährung des Angebots.
    /// Korrektur 12.11.2026: Über den Marktplatz EBAY_DE liefert eBay Preise ausländischer Angebote in EUR umgerechnet
    /// (value/currency) und den Originalbetrag in convertedFromValue/convertedFromCurrency (geprüft live: <Artikelnummer>,
    /// EBAY_DE 492,86 EUR, convertedFrom 411,74 GBP; EBAY_GB 411,74 GBP). BayWotch speichert den Originalbetrag mit
    /// currency_id und exchange_rate; LotScout macht es jetzt ebenso. Vorher wurde der EUR-Betrag unter GBP gespeichert.
    static func geld(_ o: Any?) -> (e4: Int64, waehrung: String?, kurs: Double?) {
        guard let d = o as? [String: Any] else { return (0, nil, nil) }
        let zahl: (Any?) -> Decimal? = { ($0 as? String).flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US")) } }
        if let orig = zahl(d["convertedFromValue"]), let code = d["convertedFromCurrency"] as? String {
            let wert = zahl(d["value"])
            let kurs = (wert != nil && orig != 0) ? NSDecimalNumber(decimal: wert! / orig).doubleValue : nil
            return (NSDecimalNumber(decimal: orig * 10000).int64Value, code, kurs)
        }
        guard let v = zahl(d["value"]) else { return (0, d["currency"] as? String, nil) }
        return (NSDecimalNumber(decimal: v * 10000).int64Value, d["currency"] as? String, nil)
    }
    static func e4(_ o: Any?) -> Int64 { geld(o).e4 }
    static func datum(_ s: Any?) -> String? {
        guard let s = s as? String else { return nil }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = iso.date(from: s) ?? ISO8601DateFormatter().date(from: s) else { return nil }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }
    /// Abgleich, eBay meldet HTTP 404: als beendet annehmen? Ende über 90 Tage vorbei, dreimal ohne eBay weitergeschoben,
    /// oder (ergänzt 28.11.2026, Wunsch Nutzer) Festpreis und Ende über 31 Tage vorbei.
    static func nichtAbrufbarBeendet(ende: Date?, kaufoptionen: String, schonGeschoben: Int, jetzt: Date = Date()) -> Bool {
        guard let e = ende else { return false }
        let opt = kaufoptionen.uppercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let festpreis = opt.contains("FIXED_PRICE") && !opt.contains("AUCTION")
        return e < jetzt.addingTimeInterval(-90 * 86400) || (e < jetzt && schonGeschoben >= 3)
            || (festpreis && e < jetzt.addingTimeInterval(-31 * 86400))
    }

    /// Festpreisangebote ohne Enddatum (eBay Browse API liefert keins): wie BayWotch das nächste Monatsende der Laufzeit,
    /// also Start + n Kalendermonate, kleinstes n mit Ergebnis nach jetzt. Beleg: Abgleich in der Aufnahme 08.11.2026,
    /// 599 von 615 abgeglichenen laufenden Festpreisartikeln passen sekundengenau (Projekt_Tracking.md).
    static func festpreisEnde(start: String?, optionen: [String], jetzt: Date = Date()) -> String? {
        guard optionen.contains("FIXED_PRICE"), !optionen.contains("AUCTION"), let start else { return nil }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let s = f.date(from: start) else { return nil }
        var k = Calendar(identifier: .gregorian); k.timeZone = f.timeZone
        var n = 0
        while let d = k.date(byAdding: .month, value: n, to: s), d <= jetzt { n += 1; if n > 1200 { return nil } }
        return k.date(byAdding: .month, value: n, to: s).map { f.string(from: $0) }
    }

    static func treffer(_ j: [String: Any]) -> Treffer? {
        guard let nr = j["legacyItemId"] as? String else { return nil }
        let optionen = j["buyingOptions"] as? [String] ?? []
        let preis = j["price"] as? [String: Any]
        // Währung aus dem Betrag, der tatsächlich gilt: bei Auktion currentBidPrice, sonst price (Korrektur 12.11.2026, Prüfbericht Codex)
        let geltend = geld(j["currentBidPrice"] ?? j["price"])
        let auktion = optionen.contains("AUCTION")
        let gebot = auktion ? e4(j["currentBidPrice"] ?? j["price"]) : 0
        let sofort = optionen.contains("FIXED_PRICE") ? e4(preis) : 0
        let seller = j["seller"] as? [String: Any]
        // Günstigste Versandoption (17.11.2026); vorher die erste. Rohabruf 17.11.2026: 11 von 12 Artikeln mit nur einer Option,
        // <Artikelnummer> mit zwei (20 und 30 GBP, erste = günstigste). Beträge in Originalwährung, Versand nach Deutschland (X-EBAY-C-ENDUSERCTX).
        let versand = (j["shippingOptions"] as? [[String: Any]])?.compactMap { $0["shippingCost"] as? [String: Any] }
            .min { (Double(($0["value"] as? String) ?? "") ?? .infinity) < (Double(($1["value"] as? String) ?? "") ?? .infinity) }
        let bild = (j["image"] as? [String: Any])?["imageUrl"] as? String
        let verfuegbar = (j["estimatedAvailabilities"] as? [[String: Any]])?.first
        let endeRoh = datum(j["itemEndDate"])
        let jetztText: String = { let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: Date()) }()
        var t = Treffer(nummer: nr, titel: j["title"] as? String ?? "", gebotE4: gebot, sofortE4: sofort,
                       waehrung: geltend.waehrung ?? "EUR", gebote: j["bidCount"] as? Int ?? 0,
                       ende: datum(j["itemEndDate"]) ?? festpreisEnde(start: datum(j["itemCreationDate"]), optionen: optionen),
                       start: datum(j["itemCreationDate"]),
                       verkaeufer: seller?["username"] as? String ?? "", verkaeuferBewertung: (seller?["feedbackScore"] as? Int).map(Int64.init),
                       bildURL: bild, versandE4: versand == nil ? nil : e4(versand), kaufoptionen: optionen.joined(separator: ","),
                       zustand: j["condition"] as? String, webURL: j["itemWebUrl"] as? String,
                       land: (j["itemLocation"] as? [String: Any])?["country"] as? String)
        t.kurs = geltend.kurs
        // Heuristik (15.11.2026, Prüfbericht Codex Abend): fehlende shippingOptions gelten als "nur Abholung". Belegt an <Artikelnummer>
        // und 3 Artikeln, die BayWotch als Selbstabholer führt (Vergleich 15.11.2026, shipping_cost_prop 7). Kein Nachweis für jeden Fall;
        // bekannte Versandangaben (shipping_to >= 0) werden deshalb beim Auffrischen und Abgleich nicht durch -3 ersetzt (Datenbank.swift).
        t.nurAbholung = j["shippingOptions"] == nil
        t.verkauft = verfuegbar?["estimatedSoldQuantity"] as? Int
        t.verfuegbar = verfuegbar?["estimatedAvailableQuantity"] as? Int
        t.ort = (j["itemLocation"] as? [String: Any])?["city"] as? String
        t.kategorieId = j["categoryId"] as? String
        t.kategoriePfad = j["categoryPath"] as? String
        t.verkaeuferProzent = (seller?["feedbackPercentage"] as? String).flatMap { Double($0) } ?? (seller?["feedbackPercentage"] as? Double)
        t.posten = j["lotSize"] as? Int
        t.zustandCode = EbayClient.zustandCode(j["conditionId"] as? String)
        // Versandziel (nur beim Einzelabruf getItem): shipToLocations.regionIncluded, z. B. "Deutschland" oder "Europäische Union"
        let ziele = ((j["shipToLocations"] as? [String: Any])?["regionIncluded"] as? [[String: Any]])?.compactMap { $0["regionName"] as? String } ?? []
        if !ziele.isEmpty { t.versandNach = ziele.joined(separator: ", ") }
        t.untertitel = (j["subtitle"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        t.gtin = (j["gtin"] as? String).flatMap { !$0.isEmpty && $0.allSatisfy(\.isNumber) ? $0 : nil }
        if let zahlarten = j["paymentMethods"] as? [[String: Any]] {
            t.paypal = zahlarten.contains { (($0["paymentMethodBrands"] as? [[String: Any]]) ?? []).contains { ($0["paymentMethodBrandType"] as? String) == "PAYPAL" } }
        }
        t.mindestpreisErreicht = j["reservePriceMet"] as? Bool
        if j["minimumPriceToBid"] != nil { t.mindestgebotE4 = e4(j["minimumPriceToBid"]) }
        t.bieter = j["uniqueBidderCount"] as? Int
        t.kontoTyp = ["INDIVIDUAL": 1, "BUSINESS": 2][seller?["sellerAccountType"] as? String ?? ""]
        t.revision = j["sellerItemRevision"] as? String
        t.nichtVorraetig = (verfuegbar?["estimatedAvailabilityStatus"] as? String) == "OUT_OF_STOCK"
        // Beendete Angebote liefert eBay mit HTTP 200 und itemEndDate in der Vergangenheit (geprüft 08.11.2026 an 10 von BayWotch beendeten Artikeln).
        if let endeRoh, endeRoh <= jetztText { t.beendet = true }
        return t
    }
}
