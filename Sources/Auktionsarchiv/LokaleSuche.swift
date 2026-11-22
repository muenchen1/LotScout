import Foundation

/// Kriterien des Reiters "Lokale Suche" (BayWotch Bilder 011, 049 bis 051). Umgesetzt ist der Teil, den der Nutzer nutzt
/// (Arbeitsablauf_Woche.md: Verkäufer "Nur: pummel1980") plus Suchtext, Preis, Typ/Status, Flags und Auswahl.
struct LokaleSuche: Equatable, Codable {
    var suchtext = ""
    var inBeschreibung = false          // "Suche auch in Beschreibung und Untertitel"
    var preisMin: Double = 0, preisMax: Double = 0
    var verkaeufer = ""                 // nur diese, mit | getrennt
    var waehrungId: Int64? = nil        // nil = Alle
    // Typ / Status
    var auktion = true, festpreis = true
    var laufend = true, ueberfaellig = true, verkauft = true, nichtVerkauft = true, ungueltig = true
    // BayWotch Flags
    var nurBeobachten = false, nurNeuGespeichert = false
    // Auswahl
    var nurAktuellerOrdner = false, inklUnterordner = true, ignorierenGeloeschteEinbeziehen = false
    // Gleicher Kopfteil wie eBay Suche (10.11.2026)
    var ort = 0, kategorie = "", ende = 0, zustand = 0, verkaeufertyp = 0
    var geboteVon = "", geboteBis = "", mengeVon = "", mengeBis = ""
    // eBay Optionen / Diverse
    var versandfrei = false, alsPosten = false
    var versandVon = "", versandBis = ""
    var notiz = 0   // 0 keine Auswahl, 1 mit Notiz, 2 ohne Notiz
    // Ergänzt 14.11.2026 nach BayWotch-Bildern 203 bis 206 (Wunsch Nutzer "alles umsetzen")
    // Auktionstyp laut Feldbeschreibung des Herstellers: 1 Auktion, 2 Shop, 3 Festpreis, 4 Multiauktion, 5 Anzeige, 6 Angebot an Unterlegene
    var multiauktion = true, shop = true, anzeige = true, unterlegene = true
    var nurVollstaendig = false
    var optionen: [String] = []          // eBay Optionen (Schlüssel aus LokaleSuche.ebayOptionen); Artikel muss alle gewählten haben
    var nurAngezeigt = false, nurOrdner: Int64 = 0, nurOrdnerInkl = true, nurAktivierte = false
    var startTage = 0, gespeichertTage = 0, aktualisiertTage = 0   // 0 = alle, sonst "in den letzten n Tagen"
    var gesamtVon = "", gesamtBis = ""
    var nichtOeffentlich = false
    // Preisgruppen (Wunsch Nutzer 15.11.2026): wie die Suche im Reiter Preisgruppen
    var pgGruppe = 0                       // 0 egal, 1 ohne Preisgruppe, 2 mit Preisgruppe, 3 bestimmte Preisgruppe (pgGruppeId)
    var pgGruppeId: Int64 = 0
    var pgVergleich = 0, pgMax = 0         // 0 egal, 1 leer, 2 belegt
    var pgErsparnisVon = "", pgErsparnisBis = ""
    var pgUeberMax = false

    /// eBay Optionen wie BayWotch (Bild 204): Schlüssel, Text, SQL-Bedingung. Zuordnung zu den Datenfeldern über die Feldbeschreibungen
    /// des Herstellers (Teil 6); "Sofortkauf-Option" ist abgeleitet (Vermutung, nicht geprüft). Entfernt 15.11.2026 (Entscheidung Nutzer):
    /// "Sofort & Neu", "Wiedereingestellt", "Vorzeitig beendet" und Höchstbietender, weil eBay diese Angaben nicht mehr liefert.
    static let ebayOptionen: [(String, String, String)] = [
        ("versandfrei", "Versandkostenfrei", "(a.shipping_cost = 0 OR a.shipping_cost_prop = 3)"),
        ("paypal", "Zahlung via PayPal", "a.paypal_accept=1"),
        ("posten", "Als Posten eingestellt", "COALESCE(a.pieces_per_lot,0) > 1"),
        ("sofortkauf", "Sofortkauf-Option", "(COALESCE(a.buyitnow_price,0) > 0 AND (a.auction_type IN (1,4) OR (a.kaufoptionen LIKE '%AUCTION%' AND a.kaufoptionen LIKE '%FIXED_PRICE%')))"),
        ("bild", "Bild", "(a.picture=1 OR a.pic_url IS NOT NULL)"),
        ("selbstabholer", "Selbstabholer", "(a.shipping_cost_prop = 7 OR a.shipping_to = -3)"),   // -3 setzt LotScout bei "nur Abholung" (22.11.2026)
        ("mindestpreis", "Mindestpreis", "a.reserve_price_set=1"),
        ("preisvorschlag", "Preisvorschlag", "(COALESCE(a.bestoffer_prop,0) > 0 OR a.kaufoptionen LIKE '%BEST_OFFER%')"),
        ("sofortBeendet", "Mit Sofortkauf beendet", "a.kombi_ends_buynow=1"),
        ("beschreibung", "Beschreibung", "length(COALESCE(a.article_desc,'')) > 0"),
        ("ueberarbeitet", "Überarbeitet", "a.revised=1"),
        ("nichtVorraetig", "Nicht vorrätig", "a.outofstock=1"),
        ("varianten", "Varianten-Angebot", "a.variation=1"),
    ]
    static let tageListe: [(Int, String)] = [(0, "Alle"), (1, "letzte 24 Stunden"), (3, "letzte 3 Tage"), (7, "letzte 7 Tage"), (30, "letzte 30 Tage"), (90, "letzte 90 Tage"), (365, "letztes Jahr")]

    /// Gespeicherte Lokale Suche lesen; fehlende Felder (ältere Fassung) bekommen den Standardwert.
    static func aus(json: String) -> LokaleSuche? {
        guard let basis = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(LokaleSuche())) as? [String: Any],
              let gelesen = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        let zusammen = basis.merging(gelesen) { _, neu in neu }
        guard let d = try? JSONSerialization.data(withJSONObject: zusammen) else { return nil }
        return try? JSONDecoder().decode(LokaleSuche.self, from: d)
    }
    var json: String { String(data: (try? JSONEncoder().encode(self)) ?? Data(), encoding: .utf8) ?? "{}" }

    var leer: Bool { suchtext.trimmingCharacters(in: .whitespaces).isEmpty && verkaeufer.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Zerlegt die BayWotch/eBay-Suchsprache: Wörter (alle müssen vorkommen), (a, b) = eines davon, -wort und -(a, b) = darf nicht vorkommen,
/// "mehrere Wörter" = genau so, * = beliebige Zeichen.
enum Suchsprache {
    struct Teil { let worte: [String]; let ausschliessen: Bool }   // worte: Oder-Verknüpfung

    static func zerlege(_ s: String) -> [Teil] {
        var teile: [Teil] = []
        var i = s.startIndex
        func naechstesWort() -> String {
            var w = ""
            if i < s.endIndex, s[i] == "\"" {
                i = s.index(after: i)
                while i < s.endIndex, s[i] != "\"" { w.append(s[i]); i = s.index(after: i) }
                if i < s.endIndex { i = s.index(after: i) }
                return w
            }
            while i < s.endIndex, !s[i].isWhitespace, s[i] != "(", s[i] != ")" { w.append(s[i]); i = s.index(after: i) }
            return w
        }
        while i < s.endIndex {
            if s[i].isWhitespace { i = s.index(after: i); continue }
            var aus = false
            if s[i] == "-" { aus = true; i = s.index(after: i) }
            if i < s.endIndex, s[i] == "(" {
                i = s.index(after: i)
                var inhalt = ""
                while i < s.endIndex, s[i] != ")" { inhalt.append(s[i]); i = s.index(after: i) }
                if i < s.endIndex { i = s.index(after: i) }
                let worte = inhalt.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }.filter { !$0.isEmpty }
                if !worte.isEmpty { teile.append(Teil(worte: worte, ausschliessen: aus)) }
            } else {
                let w = naechstesWort()
                if !w.isEmpty { teile.append(Teil(worte: [w], ausschliessen: aus)) }
                else if i < s.endIndex { i = s.index(after: i) }
            }
        }
        return teile
    }

    /// SQL-Bedingung für die Spalten; Groß/Kleinschreibung egal (LIKE ist in SQLite für ASCII ohne Beachtung; Umlaute über lower()).
    static func sql(_ s: String, spalten: [String]) -> (String, [String]) {
        var bed: [String] = [], werte: [String] = []
        for t in zerlege(s) {
            var oder: [String] = []
            for w in t.worte {
                let muster = "%" + w.lowercased().replacingOccurrences(of: "*", with: "%") + "%"
                let je = spalten.map { "lower(COALESCE(\($0),'')) LIKE ?" }
                oder.append("(" + je.joined(separator: " OR ") + ")")
                werte += Array(repeating: muster, count: spalten.count)
            }
            let o = "(" + oder.joined(separator: " OR ") + ")"
            bed.append(t.ausschliessen ? "NOT " + o : o)
        }
        return (bed.joined(separator: " AND "), werte)
    }
}

/// Nummern Suche (BayWotch Bild 012): alle nicht-numerischen Zeichen trennen, doppelte Nummern ignorieren.
/// Länge 10 bis 19 Stellen wie in den BayWotch-Optionen "Artikelnummern 10 bis 19 Stellen" (Bild 040).
enum NummernSuche {
    static func nummern(_ text: String) -> [String] {
        var gesehen = Set<String>(), aus: [String] = []
        for teil in text.split(whereSeparator: { !$0.isNumber }) {
            let n = String(teil)
            if (10...19).contains(n.count), !gesehen.contains(n) { gesehen.insert(n); aus.append(n) }
        }
        return aus
    }
}
