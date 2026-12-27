import AppKit
import SwiftUI

/// Artikelliste als NSTableView, damit sie sich wie die BayWotch-Liste bedienen lässt:
/// - Klick auf den Spaltenkopf: aufsteigend, nochmal: absteigend, nochmal: ursprüngliche Reihenfolge
/// - mit gedrückter cmd- oder ctrl-Taste: weitere Sortierstufe dazu (z. B. erst Datum, dann Preis)
/// - Spalten mit der Maus verschieben, Breite ändern, über Rechtsklick auf den Kopf oder die Schaltfläche "Spalten" ein- und ausblenden
/// - Reihenfolge, Breite, sichtbare Spalten und Sortierung bleiben gespeichert.
struct Spalte {
    enum Wert: Comparable {
        case text(String), zahl(Double), leer
        static func < (a: Wert, b: Wert) -> Bool {
            switch (a, b) {
            case (.leer, .leer): return false
            case (.leer, _): return false          // leere Werte immer ans Ende
            case (_, .leer): return true
            case let (.zahl(x), .zahl(y)): return x < y
            case let (.text(x), .text(y)): return x.localizedStandardCompare(y) == .orderedAscending
            case (.zahl, .text): return true
            case (.text, .zahl): return false
            }
        }
    }
    let id: String; let titel: String; let breite: CGFloat; let rechts: Bool
    var anfangsVersteckt = false
    let text: (Zeile) -> String
    let wert: (Zeile) -> Wert
}

enum Status {
    /// BayWotch-Statussymbole (Nutzer 08.11.2026): läuft = Sanduhr, beendet und verkauft = grüner Haken,
    /// beendet und nicht verkauft = gelber trauriger Smiley, Ende vorbei aber noch nicht mit eBay abgeglichen = Haken mit Ausrufezeichen.
    static func symbol(_ a: Zeile) -> NSAttributedString {
        let (t, farbe, hilfe): (String, NSColor, String) = {
            if a.beendet { return a.verkauft ? ("✔", .systemGreen, "beendet, verkauft") : ("☹", .systemYellow, "beendet, nicht verkauft") }
            if let d = ArtikelTabelle.lesen.date(from: a.ende), d < Date() { return ("✔!", .systemOrange, "Ende vorbei, noch nicht abgeglichen") }
            return ("⌛", .labelColor, "läuft")
        }()
        let s = NSMutableAttributedString(string: t, attributes: [.foregroundColor: farbe, .font: NSFont.systemFont(ofSize: 13, weight: .bold), .toolTip: hilfe])
        return s
    }
    /// BayWotch-Datensymbole (Nutzer 09.11.2026): Festplatte mit ! = noch nicht in der Datenbank gespeichert;
    /// Fahne mit ! = gespeichert, aber noch nicht alle Daten von eBay geladen (verschwindet nach dem Abgleich).
    static func daten(_ a: Zeile) -> (NSAttributedString, String?) {
        // ✱ "Neu gespeichert" ebenfalls in dieser Spalte (Wunsch Nutzer 16.11.2026, vorher in Merker)
        let basis = datenOhneNeu(a)
        guard a.neuGespeichert else { return basis }
        let s = NSMutableAttributedString(attributedString: basis.0)
        s.append(NSAttributedString(string: "✱", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        return (s, [basis.1, "neu gespeichert"].compactMap { $0 }.joined(separator: ", "))
    }
    static func datenOhneNeu(_ a: Zeile) -> (NSAttributedString, String?) {
        func mit(_ zeichen: String, _ hilfe: String) -> (NSAttributedString, String?) {
            let s = NSMutableAttributedString(string: zeichen, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            s.append(NSAttributedString(string: "!", attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 12, weight: .heavy)]))
            return (s, hilfe)
        }
        if a.ungespeichert { return mit("💾", "noch nicht in der Datenbank gespeichert") }
        // Treffer schon gespeichert: Haken in der Spalte Daten (Wunsch Nutzer 16.11.2026, vorher in Merker)
        if a.istTreffer, let o = a.gespeichertIn { return (NSAttributedString(string: "✓", attributes: [.font: NSFont.systemFont(ofSize: 12)]), "schon gespeichert in \"\(o)\"") }
        if !a.istTreffer && !a.vollstaendig { return mit("🚩", "noch nicht alle Daten von eBay geladen (Abgleichen)") }
        return (NSAttributedString(string: ""), nil)
    }
    /// Spalte Merker wie BayWotch (Wunsch Nutzer 18.11.2026, BayWotch-Bild 21.23 Uhr): nicht gespeicherte Suchtreffer zeigen dort
    /// zusätzlich die Fahne mit ! (noch nicht alle Daten von eBay geladen); verschwindet, sobald die vollen Daten geladen sind.
    static func merker(_ a: Zeile, detailsGeladen: Bool) -> (NSAttributedString, String?) {
        let s = NSMutableAttributedString()
        var hilfe: [String] = []
        if a.beobachtet { s.append(NSAttributedString(string: "👁", attributes: [.font: NSFont.systemFont(ofSize: 12)])); hilfe.append("beobachtet") }
        if a.ungespeichert && !detailsGeladen {
            s.append(NSAttributedString(string: "🚩", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
            s.append(NSAttributedString(string: "!", attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 12, weight: .heavy)]))
            hilfe.append("noch nicht alle Daten von eBay geladen (Abgleichen)")
        }
        return (s, hilfe.isEmpty ? nil : hilfe.joined(separator: ", "))
    }
    static func rang(_ a: Zeile) -> Double {
        if a.beendet { return a.verkauft ? 3 : 4 }
        if let d = ArtikelTabelle.lesen.date(from: a.ende), d < Date() { return 2 }
        return 1
    }
}

/// Bildlaufbereich mit immer sichtbaren Rollbalken. macOS setzt bei "Rollbalken automatisch" die Darstellung bei jedem Wechsel
/// zwischen Maus und Trackpad zurück auf "nur beim Scrollen" (beobachtet 14.11.2026: Rollbalken nach kurzer Zeit wieder weg);
/// dieser Bereich lässt nur die feste Darstellung zu.
final class RollbalkenImmer: NSScrollView {
    override func tile() {
        if scrollerStyle != .legacy { scrollerStyle = .legacy }
        super.tile()
    }
}

struct ArtikelListe: NSViewRepresentable {
    @EnvironmentObject var z: AppZustand

    func spalten() -> [Spalte] { ArtikelListe.spalten(waehrungen: z.waehrungen) }
    /// Auch für den CSV-Export (Export.swift, 22.11.2026)
    static func spalten(waehrungen zw: [Int64: Waehrung]) -> [Spalte] {
        func g(_ e4: Int64?, _ a: Zeile) -> String {
            guard let e4 else { return "" }
            return Geld.text(e4, zw[a.waehrungId]).replacingOccurrences(of: " €", with: "").replacingOccurrences(of: " " + (zw[a.waehrungId]?.code ?? "#"), with: "")
        }
        func zahl(_ e4: Int64?) -> Spalte.Wert { e4.map { .zahl(Double($0)) } ?? .leer }
        func datum(_ s: String?) -> Spalte.Wert { (s ?? "").isEmpty ? .leer : .text(s!) }
        return [
            Spalte(id: "status", titel: "Status", breite: 44, rechts: false, text: { _ in "" }, wert: { .zahl(Status.rang($0)) }),
            Spalte(id: "daten", titel: "Daten", breite: 58, rechts: false, text: { _ in "" }, wert: { .zahl(Double(($0.ungespeichert ? 0 : ($0.istTreffer && $0.gespeichertIn != nil ? 1 : ($0.vollstaendig ? 3 : 2))) * 2 + ($0.neuGespeichert ? 0 : 1))) }),   // sortiert wie angezeigt, inkl. ✱ (28.11.2026)
            Spalte(id: "merker", titel: "Merker", breite: 52, rechts: false, text: { a in a.beobachtet ? "👁" : "" }, wert: { .zahl(($0.beobachtet ? 0 : 2) + ($0.ungespeichert ? 0 : 1)) }),   // nur was Merker zeigt; ✱ zählt bei Daten (28.11.2026)
            Spalte(id: "bild", titel: "Bild", breite: 36, rechts: false, text: { _ in "" }, wert: { _ in .leer }),
            Spalte(id: "titel", titel: "Artikelname", breite: 380, rechts: false, text: { $0.titel }, wert: { .text($0.titel) }),
            Spalte(id: "w", titel: "Währung", breite: 54, rechts: false, text: { a in zw[a.waehrungId]?.code == "EUR" ? "€" : (zw[a.waehrungId]?.code ?? "") }, wert: { .text(zw[$0.waehrungId]?.code ?? "") }),
            Spalte(id: "sofort", titel: "Sofortkauf", breite: 80, rechts: true, text: { $0.sofortE4 > 0 ? g($0.sofortE4, $0) : "" }, wert: { $0.sofortE4 > 0 ? .zahl(Double($0.sofortE4)) : .leer }),
            Spalte(id: "preis", titel: "Preis", breite: 78, rechts: true, text: { $0.gebotE4 > 0 ? g($0.gebotE4, $0) : "" }, wert: { $0.gebotE4 > 0 ? .zahl(Double($0.gebotE4)) : .leer }),
            Spalte(id: "versand", titel: "Versand", breite: 70, rechts: true, text: { a in a.x.versandCode == -3 ? "🚗" : (a.versandE4.map { ($0 == 0 ? "📦 " : "") + g($0, a) } ?? "") }, wert: { $0.x.versandCode == -3 ? .zahl(-1) : zahl($0.versandE4) }),
            Spalte(id: "gesamt", titel: "Gesamt", breite: 82, rechts: true, text: { g($0.aktuellE4 + ($0.versandE4 ?? 0), $0) }, wert: { .zahl(Double($0.aktuellE4 + ($0.versandE4 ?? 0))) }),
            Spalte(id: "gebote", titel: "Gebote", breite: 48, rechts: true, text: { $0.gebote > 0 ? "\($0.gebote)" : "" }, wert: { .zahl(Double($0.gebote)) }),
            Spalte(id: "rest", titel: "Restlaufzeit", breite: 80, rechts: true, text: { $0.restzeit }, wert: { datum($0.ende) }),
            Spalte(id: "tag", titel: "Tag", breite: 34, rechts: false, text: { ArtikelTabelle.lesen.date(from: $0.ende).map { ArtikelTabelle.tagFormat.string(from: $0) } ?? "" }, wert: { datum($0.ende) }),
            Spalte(id: "ende", titel: "Ende", breite: 134, rechts: false, text: { ArtikelTabelle.anzeige($0.ende) }, wert: { datum($0.ende) }),
            Spalte(id: "start", titel: "Start", breite: 134, rechts: false, text: { ArtikelTabelle.anzeige($0.start) }, wert: { datum($0.start) }),
            Spalte(id: "zustand", titel: "Zustand", breite: 84, rechts: false, text: { $0.zustandText }, wert: { $0.zustandText.isEmpty ? .leer : .text($0.zustandText) }),
            Spalte(id: "typ", titel: "Typ", breite: 100, rechts: false, text: { $0.typ }, wert: { .text($0.typ) }),
            // Preisgruppen (Wunsch Nutzer 14.11.2026): Doppelklick auf Gruppe, Preis oder Max-Gebot ändert den Wert
            Spalte(id: "gruppe", titel: "Preisgruppe", breite: 120, rechts: false, text: { $0.gruppe ?? "" }, wert: { ($0.gruppe ?? "").isEmpty ? .leer : .text($0.gruppe!) }),
            Spalte(id: "gpreis", titel: "Vergleichspreis", breite: 104, rechts: true, text: { a in a.preisE4.map { Geld.text($0, Waehrung(id: 0, code: a.preisWaehrung, symbol: "")) } ?? "" }, wert: { zahl($0.preisE4) }),
            Spalte(id: "maxgebot", titel: "Max-Gebot", breite: 76, rechts: true, text: { a in a.maxGebotE4.map { Geld.text($0, Waehrung(id: 0, code: a.maxWaehrung, symbol: "")) } ?? "" }, wert: { zahl($0.maxGebotE4) }),
            Spalte(id: "ersparnis", titel: "Ersparnis", breite: 70, rechts: true, text: { $0.ersparnisText }, wert: { $0.ersparnis.map { .zahl($0) } ?? .leer }),
            Spalte(id: "notiz", titel: "Notiz-Text", breite: 150, rechts: false, text: { $0.notiz ?? "" }, wert: { ($0.notiz ?? "").isEmpty ? .leer : .text($0.notiz!) }),
            Spalte(id: "verkaeufer", titel: "Verkäufer", breite: 120, rechts: false, text: { $0.verkaeufer }, wert: { .text($0.verkaeufer) }),
            Spalte(id: "ordner", titel: "Ordner", breite: 130, rechts: false, anfangsVersteckt: false, text: { $0.gespeichertIn ?? "" }, wert: { ($0.gespeichertIn ?? "").isEmpty ? .leer : .text($0.gespeichertIn!) }),
            Spalte(id: "nummer", titel: "Artikelnummer", breite: 110, rechts: false, anfangsVersteckt: true, text: { $0.nummer }, wert: { .text($0.nummer) }),
        ] + ArtikelListe.weitereSpalten(g: g, zahl: zahl, datum: datum)
    }

    /// Wählbare Spalten wie BayWotch-Feldauswahl (Bilder 292 bis 295), nur Felder, die eBay heute noch liefert (Wunsch Nutzer 15.11.2026).
    /// Ein- und ausblenden über Rechtsklick auf den Spaltenkopf. Preisvorschlag und Mindestpreis sind sichtbar (wie beim Nutzer, Bild 292).
    static func weitereSpalten(g: @escaping (Int64?, Zeile) -> String, zahl: @escaping (Int64?) -> Spalte.Wert, datum: @escaping (String?) -> Spalte.Wert) -> [Spalte] {
        func dauer(_ von: String?, _ bis: Date?) -> (String, Double)? {
            guard let von, let s = ArtikelTabelle.lesen.date(from: von), let bis, bis > s else { return nil }
            let sek = Int(bis.timeIntervalSince(s))
            return (String(format: "%dT %02d:%02d", sek / 86400, (sek % 86400) / 3600, (sek % 3600) / 60), Double(sek))
        }
        func bisherig(_ a: Zeile) -> Date? { let e = ArtikelTabelle.lesen.date(from: a.ende); return e.map { min($0, Date()) } ?? Date() }
        func ja(_ b: Bool) -> String { b ? "ja" : "" }
        func land(_ a: Zeile) -> String { a.x.landISO.flatMap { Locale(identifier: "de_DE").localizedString(forRegionCode: $0) } ?? EbaySeite.name(a.x.landCode) ?? "" }
        func versand(_ a: Zeile) -> String { a.x.versandNach ?? a.x.versandCode.flatMap(Datenbank.versandZiel) ?? "" }
        func kategorie(_ a: Zeile) -> String { a.x.kategoriePfad?.replacingOccurrences(of: "|", with: "/") ?? a.x.kategorieId.flatMap { $0 > 0 ? String($0) : nil } ?? "" }
        func verfuegbar(_ a: Zeile) -> Int64? { a.x.mengeGesamt.map { max(0, $0 - (a.x.mengeVerkauft ?? 0)) } }
        func proArtikel(_ a: Zeile) -> Int64? { let ges = a.aktuellE4 + (a.versandE4 ?? 0); guard ges > 0 else { return nil }; let p = a.x.posten ?? 1; return p > 1 ? ges / p : ges }
        // Preisvorschlag (bestoffer_prop, Teil 6): 1 möglich, 2 erhalten, 3 verkauft über Preisvorschlag; neue Artikel: Kaufoption BEST_OFFER
        func vsWort(_ a: Zeile) -> String {
            switch a.x.preisvorschlag { case 1: return "möglich"; case 2: return "erhalten"; case 3: return "verkauft"
            default: return a.kaufoptionen.uppercased().contains("BEST_OFFER") ? "möglich" : "" }
        }
        // Als Symbol wie BayWotch (Wunsch Nutzer 15.11.2026, damit die Spalte schmal sein kann); Erklärung im Tooltip des Spaltenkopfs
        func vs(_ a: Zeile) -> String { ["möglich": "💡", "erhalten": "💡❗", "verkauft": "💡❗"][vsWort(a)] ?? "" }
        // Mindestpreis (reserve_price_set, reserve_price_met; neue Artikel aus reservePriceMet)
        func mpWort(_ a: Zeile) -> String { (a.x.mindestpreis ?? 0) != 0 ? ((a.x.mindestpreisErreicht ?? 0) != 0 ? "erreicht" : "nicht erreicht") : "" }
        func mp(_ a: Zeile) -> String { ["erreicht": "🟢", "nicht erreicht": "🔴"][mpWort(a)] ?? "" }
        func typ(_ a: Zeile) -> String { [1: "Privat", 2: "Gewerblich"][a.x.vTyp ?? 0] ?? "" }
        return [
            Spalte(id: "vorschlag", titel: "Preisvorschlag", breite: 44, rechts: false, text: vs, wert: { vsWort($0).isEmpty ? .leer : .text(vsWort($0)) }),
            Spalte(id: "mindestpreis", titel: "Mindestpreis", breite: 44, rechts: false, text: mp, wert: { mpWort($0).isEmpty ? .leer : .text(mpWort($0)) }),
            Spalte(id: "aktualisiert", titel: "Aktualisiert", breite: 134, rechts: false, anfangsVersteckt: true, text: { ArtikelTabelle.anzeige($0.aktualisiert) }, wert: { datum($0.aktualisiert) }),
            Spalte(id: "gespeichert", titel: "Gespeichert", breite: 134, rechts: false, anfangsVersteckt: true, text: { ArtikelTabelle.anzeige($0.x.gespeichert) }, wert: { datum($0.x.gespeichert) }),
            Spalte(id: "laufzeit", titel: "Laufzeit", breite: 90, rechts: true, anfangsVersteckt: true, text: { dauer($0.start, ArtikelTabelle.lesen.date(from: $0.ende))?.0 ?? "" }, wert: { dauer($0.start, ArtikelTabelle.lesen.date(from: $0.ende)).map { .zahl($0.1) } ?? .leer }),
            Spalte(id: "bisherig", titel: "Bisherige Laufzeit", breite: 110, rechts: true, anfangsVersteckt: true, text: { dauer($0.start, bisherig($0))?.0 ?? "" }, wert: { dauer($0.start, bisherig($0)).map { .zahl($0.1) } ?? .leer }),
            Spalte(id: "seite", titel: "eBay Seite", breite: 100, rechts: false, anfangsVersteckt: true, text: { EbaySeite.name($0.x.seite) ?? "" }, wert: { .text(EbaySeite.name($0.x.seite) ?? "") }),
            Spalte(id: "land", titel: "Land", breite: 100, rechts: false, anfangsVersteckt: true, text: land, wert: { .text(land($0)) }),
            Spalte(id: "ort", titel: "Ort", breite: 110, rechts: false, anfangsVersteckt: true, text: { $0.x.ort ?? "" }, wert: { ($0.x.ort ?? "").isEmpty ? .leer : .text($0.x.ort!) }),
            Spalte(id: "versandnach", titel: "Versand nach", breite: 120, rechts: false, anfangsVersteckt: true, text: versand, wert: { versand($0).isEmpty ? .leer : .text(versand($0)) }),
            Spalte(id: "kategorie", titel: "Kategorie 1", breite: 200, rechts: false, anfangsVersteckt: true, text: kategorie, wert: { kategorie($0).isEmpty ? .leer : .text(kategorie($0)) }),
            Spalte(id: "hatbild", titel: "Bild vorhanden", breite: 50, rechts: false, anfangsVersteckt: true, text: { ja(($0.bildURL ?? "").hasPrefix("http")) }, wert: { .zahl(($0.bildURL ?? "").hasPrefix("http") ? 0 : 1) }),
            Spalte(id: "beschreibung", titel: "Beschreibung gespeichert", breite: 60, rechts: false, anfangsVersteckt: true, text: { ja($0.x.beschreibung) }, wert: { .zahl($0.x.beschreibung ? 0 : 1) }),
            Spalte(id: "posten", titel: "Stück pro Posten", breite: 60, rechts: true, anfangsVersteckt: true, text: { a in (a.x.posten ?? 0) > 1 ? String(a.x.posten!) : "" }, wert: { zahl($0.x.posten) }),
            Spalte(id: "mgesamt", titel: "Stückzahl gesamt", breite: 60, rechts: true, anfangsVersteckt: true, text: { $0.x.mengeGesamt.map(String.init) ?? "" }, wert: { zahl($0.x.mengeGesamt) }),
            Spalte(id: "mverfuegbar", titel: "Stückzahl verfügbar", breite: 60, rechts: true, anfangsVersteckt: true, text: { verfuegbar($0).map(String.init) ?? "" }, wert: { zahl(verfuegbar($0)) }),
            Spalte(id: "mverkauft", titel: "Stückzahl verkauft", breite: 60, rechts: true, anfangsVersteckt: true, text: { $0.x.mengeVerkauft.map(String.init) ?? "" }, wert: { zahl($0.x.mengeVerkauft) }),
            Spalte(id: "nichtvorraetig", titel: "Nicht vorrätig", breite: 60, rechts: false, anfangsVersteckt: true, text: { ja($0.x.nichtVorraetig) }, wert: { .zahl($0.x.nichtVorraetig ? 0 : 1) }),
            Spalte(id: "kurs", titel: "Umrechnungskurs", breite: 80, rechts: true, anfangsVersteckt: true, text: { a in (a.x.kurs ?? 0) > 0 ? String(format: "%.4f", a.x.kurs!).replacingOccurrences(of: ".", with: ",") : "" }, wert: { a in (a.x.kurs ?? 0) > 0 ? .zahl(a.x.kurs!) : .leer }),
            Spalte(id: "proartikel", titel: "Kosten pro Artikel", breite: 90, rechts: true, anfangsVersteckt: true, text: { g(proArtikel($0), $0) }, wert: { zahl(proArtikel($0)) }),
            Spalte(id: "variante", titel: "Varianten-Angebot", breite: 60, rechts: false, anfangsVersteckt: true, text: { ja($0.x.variante) }, wert: { .zahl($0.x.variante ? 0 : 1) }),
            Spalte(id: "vpunkte", titel: "Verkäufer: Bewertungszahl", breite: 80, rechts: true, anfangsVersteckt: true, text: { $0.x.vPunkte.map(String.init) ?? "" }, wert: { zahl($0.x.vPunkte) }),
            Spalte(id: "vprozent", titel: "Verkäufer: Positive Bewertungen", breite: 80, rechts: true, anfangsVersteckt: true, text: { a in a.x.vProzent.map { String(format: "%.1f %%", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? "" }, wert: { zahl($0.x.vProzent) }),
            Spalte(id: "vtyp", titel: "Verkäufertyp", breite: 80, rechts: false, anfangsVersteckt: true, text: typ, wert: { typ($0).isEmpty ? .leer : .text(typ($0)) }),
            Spalte(id: "paypal", titel: "PayPal", breite: 50, rechts: false, anfangsVersteckt: true, text: { ja($0.x.paypal) }, wert: { .zahl($0.x.paypal ? 0 : 1) }),
            Spalte(id: "ean", titel: "EAN", breite: 110, rechts: false, anfangsVersteckt: true, text: { $0.x.ean ?? "" }, wert: { ($0.x.ean ?? "").isEmpty ? .leer : .text($0.x.ean!) }),
            Spalte(id: "ueberarbeitet", titel: "Überarbeitet", breite: 60, rechts: false, anfangsVersteckt: true, text: { ja($0.x.ueberarbeitet) }, wert: { .zahl($0.x.ueberarbeitet ? 0 : 1) }),
            Spalte(id: "untertitel", titel: "Untertitel", breite: 200, rechts: false, anfangsVersteckt: true, text: { $0.untertitel ?? "" }, wert: { ($0.untertitel ?? "").isEmpty ? .leer : .text($0.untertitel!) }),
            Spalte(id: "startpreis", titel: "Startpreis", breite: 80, rechts: true, anfangsVersteckt: true, text: { g($0.x.startpreisE4, $0) }, wert: { zahl($0.x.startpreisE4) }),
            Spalte(id: "mindestgebot", titel: "Mindestgebot", breite: 80, rechts: true, anfangsVersteckt: true, text: { g($0.x.mindestgebotE4, $0) }, wert: { zahl($0.x.mindestgebotE4) }),
            Spalte(id: "bieter", titel: "Anzahl Bieter", breite: 60, rechts: true, anfangsVersteckt: true, text: { $0.x.bieter.map(String.init) ?? "" }, wert: { zahl($0.x.bieter) }),
        ]
    }

    func makeCoordinator() -> Koordinator { Koordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let k = context.coordinator
        k.z = z; k.spalten = spalten(); k.hervorheben = z.verkaufsoptionenHervorheben
        let t = ListenTabelle()
        let zustand = z
        t.kopieren = { [weak zustand] in zustand?.kopiereNummern() }
        t.zeilenMenue = { [weak k] zeile in k?.rechtsklick(zeile) }
        t.allowsMultipleSelection = true
        t.allowsColumnReordering = true
        t.allowsColumnResizing = true
        t.usesAlternatingRowBackgroundColors = true
        t.rowHeight = 24
        t.style = .fullWidth
        t.columnAutoresizingStyle = .noColumnAutoresizing
        for s in k.spalten {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(s.id))
            c.title = s.titel; c.width = s.breite; c.minWidth = 20
            c.headerCell.alignment = s.rechts ? .right : .left
            c.isHidden = s.anfangsVersteckt
            c.headerToolTip = s.id == "status" ? "Status: ⌛ läuft, ✔ verkauft, ☹ nicht verkauft, ✔! Ende vorbei, noch nicht abgeglichen"
                : (s.id == "daten" ? "Daten: 💾! nicht gespeichert, ✓ Treffer schon gespeichert, 🚩! noch nicht alle Daten von eBay geladen, ✱ neu gespeichert"
                   : (s.id == "merker" ? "Merker: 👁 beobachtet, 🚩! Suchtreffer, noch nicht alle Daten von eBay geladen"
                   : (s.id == "vorschlag" ? "Preisvorschlag: 💡 möglich, 💡❗ es wurde schon ein Preisvorschlag abgegeben (auch: verkauft über Preisvorschlag)"
                   : (s.id == "mindestpreis" ? "Mindestpreis: 🟢 erreicht, 🔴 noch nicht erreicht"
                   : (s.id == "versand" ? "Versand: 📦 0,00 kostenloser Versand, 🚗 nur Abholung" : nil)))))
            t.addTableColumn(c)
        }
        t.autosaveName = "Artikelliste"
        t.autosaveTableColumns = true      // Reihenfolge, Breite und ein-/ausgeblendet werden gespeichert
        // Neue Spalte "Daten" (09.11.2026): Die gespeicherte Anordnung setzt unbekannte Spalten ans Ende; einmalig hinter "St." stellen.
        if !UserDefaults.standard.bool(forKey: "artikelliste.datenSpalte") {
            let von = t.column(withIdentifier: NSUserInterfaceItemIdentifier("daten"))
            let st = t.column(withIdentifier: NSUserInterfaceItemIdentifier("status"))
            if von >= 0, st >= 0 {
                t.tableColumns[von].isHidden = false
                t.moveColumn(von, toColumn: von > st ? st + 1 : st)
            }
            UserDefaults.standard.set(true, forKey: "artikelliste.datenSpalte")
        }
        // Neue Spalten Preisgruppen (14.11.2026): einmalig sichtbar direkt hinter "G." (Gebote) einordnen, damit sie auch im
        // schmaleren Fenster ohne Scrollen zu sehen sind (vorher vor "Notiz-Text", dort rechts außerhalb des Bildes)
        if !UserDefaults.standard.bool(forKey: "artikelliste.preisgruppenSpalten2") {
            for id in ["ersparnis", "maxgebot", "gpreis", "gruppe"] {
                let von = t.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
                let g = t.column(withIdentifier: NSUserInterfaceItemIdentifier("gebote"))
                if von >= 0, g >= 0 { t.tableColumns[von].isHidden = false; t.moveColumn(von, toColumn: von > g ? g + 1 : g) }
            }
            UserDefaults.standard.set(true, forKey: "artikelliste.preisgruppenSpalten2")
        }
        // Neue Spalten Preisvorschlag und Mindestpreis (15.11.2026, Wunsch Nutzer): einmalig sichtbar direkt hinter "Artikelname" wie BayWotch (Bild 292)
        if !UserDefaults.standard.bool(forKey: "artikelliste.vorschlagSpalten") {
            for id in ["mindestpreis", "vorschlag"] {
                let von = t.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
                let ti = t.column(withIdentifier: NSUserInterfaceItemIdentifier("titel"))
                if von >= 0, ti >= 0 { t.tableColumns[von].isHidden = false; t.moveColumn(von, toColumn: von > ti ? ti + 1 : ti) }
            }
            UserDefaults.standard.set(true, forKey: "artikelliste.vorschlagSpalten")
        }
        // Symbolspalten Daten und Merker waren zu schmal (Symbole als "…" abgeschnitten): einmalig verbreitern, Mindestbreite setzen
        for (id, b) in [("daten", CGFloat(44)), ("merker", CGFloat(48))] {
            let i = t.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
            guard i >= 0 else { continue }
            t.tableColumns[i].minWidth = 16   // gerade noch ein Symbol sichtbar (Wunsch Nutzer 18.11.2026, vorher 36 bzw. 40)
            if !UserDefaults.standard.bool(forKey: "artikelliste.symbolBreite"), t.tableColumns[i].width < b { t.tableColumns[i].width = b }
        }
        UserDefaults.standard.set(true, forKey: "artikelliste.symbolBreite")
        // Umbenennung in "Vergleichspreis" (14.11.2026): gespeicherte Spaltenbreite war für den längeren Titel zu schmal
        if !UserDefaults.standard.bool(forKey: "artikelliste.vergleichspreisBreite") {
            let i = t.column(withIdentifier: NSUserInterfaceItemIdentifier("gpreis"))
            if i >= 0, t.tableColumns[i].width < 104 { t.tableColumns[i].width = 104 }
            UserDefaults.standard.set(true, forKey: "artikelliste.vergleichspreisBreite")
        }
        t.delegate = k; t.dataSource = k
        // Ziehen auf einen Ordner (17.11.2026): innerhalb von LotScout verschieben, nach außen nur Nummern als Text.
        // Ziehen mit gedrückter Maustaste in jede Richtung (Korrektur Wunsch Nutzer 17.11.2026); mehrere Artikel markieren mit
        // Umschalt- oder cmd-Klick, danach eine markierte Zeile greifen: alle markierten werden gezogen.
        t.setDraggingSourceOperationMask(.move, forLocal: true)
        t.setDraggingSourceOperationMask(.copy, forLocal: false)
        t.verticalMotionCanBeginDrag = true
        t.target = k; t.doubleAction = #selector(Koordinator.doppelklick(_:)); t.action = #selector(Koordinator.einzelklick(_:))
        let menue = NSMenu(); menue.delegate = k
        t.headerView?.menu = menue
        k.tabelle = t
        k.ladeSortierung()
        let sv = RollbalkenImmer()
        sv.documentView = t; sv.hasVerticalScroller = true; sv.hasHorizontalScroller = true; sv.autohidesScrollers = false
        // Rollbalken immer sichtbar (Hinweis Nutzer 14.11.2026: nach rechts scrollen nicht möglich). Bei "Rollbalken automatisch"
        // blendet macOS sie mit Trackpad sonst aus.
        sv.scrollerStyle = .legacy   // RollbalkenImmer hält das fest, auch wenn macOS die Einstellung später zurücksetzt
        k.setze(z.aktuelleListe, auswahl: z.auswahl, stand: "\(z.modus.rawValue)#\(z.listenStand)")
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        let k = context.coordinator
        k.z = z
        k.setze(z.aktuelleListe, auswahl: z.auswahl, stand: "\(z.modus.rawValue)#\(z.listenStand)")
        k.markiere(z.inArbeit)
        if k.hervorheben != z.verkaufsoptionenHervorheben { k.hervorheben = z.verkaufsoptionenHervorheben; k.tabelle?.reloadData() }
        z.angezeigteReihenfolge = { [weak k] in k?.zeilen.map(\.nummer) ?? [] }
        if let r = z.rollenZu {
            k.rolle(zu: r)
            DispatchQueue.main.async { if z.rollenZu == r { z.rollenZu = nil } }
        }
    }

    /// Zeile mit Hervorhebung für Artikel, die gerade abgeglichen werden (hellblau über dem normalen Hintergrund).
    final class MarkierZeile: NSTableRowView {
        var inArbeit = false { didSet { if inArbeit != oldValue { needsDisplay = true } } }
        override func drawBackground(in r: NSRect) {
            super.drawBackground(in: r)
            if inArbeit { NSColor.systemBlue.withAlphaComponent(0.22).setFill(); bounds.fill() }
        }
    }

    @MainActor final class Koordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        weak var tabelle: NSTableView?
        var z: AppZustand!
        var spalten: [Spalte] = []
        var roh: [Zeile] = []
        var zeilen: [Zeile] = []
        var sortierung: [(String, Bool)] = []   // (Spalte, aufsteigend), erste = Hauptsortierung
        var hervorheben = true
        private var stempel = ""
        private var setztAuswahl = false
        // Lauflicht beim Abgleich (Wunsch Nutzer 14.11.2026): Zeilen hervorheben, mitrollen, am Ende zurück an die alte Stelle.
        // Die Auswahl des Nutzers bleibt unverändert (sie steuert "Abgleichen" nur markierte).
        private var inArbeit = Set<String>()
        private var gemerkteStelle: NSPoint?

        func markiere(_ neu: Set<String>) {
            guard neu != inArbeit, let t = tabelle else { return }
            let sv = t.enclosingScrollView
            if inArbeit.isEmpty, !neu.isEmpty { gemerkteStelle = sv?.contentView.bounds.origin }
            inArbeit = neu
            t.enumerateAvailableRowViews { rv, row in
                (rv as? MarkierZeile)?.inArbeit = row < zeilen.count && neu.contains(zeilen[row].nummer)
            }
            if !neu.isEmpty {
                let reihen = zeilen.enumerated().filter { neu.contains($0.element.nummer) }.map(\.offset)
                if let hi = reihen.max(), let lo = reihen.min() { t.scrollRowToVisible(hi); t.scrollRowToVisible(lo) }
            } else if let p = gemerkteStelle, let sv {
                sv.contentView.scroll(to: p); sv.reflectScrolledClipView(sv.contentView)
                gemerkteStelle = nil
            }
        }

        /// Zur Zeile rollen (Textsuche)
        func rolle(zu nummer: String) {
            guard let t = tabelle, let i = zeilen.firstIndex(where: { $0.nummer == nummer }) else { return }
            t.scrollRowToVisible(i)
        }

        func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rv = (t.makeView(withIdentifier: NSUserInterfaceItemIdentifier("zeile"), owner: self) as? MarkierZeile) ?? {
                let r = MarkierZeile(); r.identifier = NSUserInterfaceItemIdentifier("zeile"); return r }()
            rv.inArbeit = row < zeilen.count && inArbeit.contains(zeilen[row].nummer)
            return rv
        }

        private var sortierStand = ""
        func setze(_ l: [Zeile], auswahl: Set<String>, stand: String = "") {
            // Prüfwert statt langer Zeichenkette: bei 30.000 Zeilen war das spürbar langsam bei jeder Markierung
            var h = Hasher()
            for z in l { h.combine(z.nummer); h.combine(z.ende); h.combine(z.aktuellE4); h.combine(z.beobachtet); h.combine(z.gespeichertIn); h.combine(z.beendet); h.combine(z.verkauft); h.combine(z.notiz); h.combine(z.vollstaendig); h.combine(z.gebote); h.combine(z.versandE4); h.combine(z.gruppe); h.combine(z.preisE4); h.combine(z.maxGebotE4); h.combine(z.preisWaehrung); h.combine(z.maxWaehrung); h.combine(z.neuGespeichert); h.combine(z.fett); h.combine(z.hervorgehoben); h.combine(z.rahmen); h.combine(z.x); h.combine(z.untertitel); if z.ungespeichert { h.combine(self.z.trefferDetails[z.nummer] != nil) } }
            let neu = "\(l.count)#\(h.finalize())"
            let neuerStand = stand != sortierStand
            if neu != stempel || neuerStand {
                stempel = neu; roh = l; sortierStand = stand
                // Reihenfolge halten (Wunsch Nutzer 19.11.2026, Beispiel "Alle speichern" in Beolab level: die neuen Treffer
                // sprangen wegen der Sortierung nach Daten/Merker an eine andere Stelle). Neu sortiert wird nur bei neuem Anstoß
                // (Ordnerklick, Reiterwechsel), bei Klick auf einen Spaltenkopf oder wenn Artikel dazukommen.
                let alt = Dictionary(zeilen.enumerated().map { ($1.nummer, $0) }, uniquingKeysWith: { a, _ in a })
                if !neuerStand, !zeilen.isEmpty, l.allSatisfy({ alt[$0.nummer] != nil }) {
                    zeilen = Self.inAlterReihenfolge(l, alt: alt)
                    tabelle?.reloadData()
                } else { sortiere() }
            }
            waehleAus(auswahl)
        }

        /// Neue Zeilen (gleiche oder weniger Artikel) in der bisher angezeigten Reihenfolge
        static func inAlterReihenfolge(_ l: [Zeile], alt: [String: Int]) -> [Zeile] {
            l.sorted { (alt[$0.nummer] ?? Int.max) < (alt[$1.nummer] ?? Int.max) }
        }

        func sortiere() {
            if sortierung.isEmpty { zeilen = roh }
            else {
                let sp = Dictionary(uniqueKeysWithValues: spalten.map { ($0.id, $0) })
                let idx = Dictionary(uniqueKeysWithValues: roh.enumerated().map { ($1.nummer, $0) })
                zeilen = roh.sorted { a, b in
                    for (id, auf) in sortierung {
                        guard let s = sp[id] else { continue }
                        let x = s.wert(a), y = s.wert(b)
                        if x == y { continue }
                        // leere Werte bleiben in beiden Richtungen unten
                        if case .leer = x { return false }; if case .leer = y { return true }
                        return auf ? x < y : y < x
                    }
                    return (idx[a.nummer] ?? 0) < (idx[b.nummer] ?? 0)
                }
            }
            zeigeSortierung()
            tabelle?.reloadData()
        }

        func waehleAus(_ a: Set<String>) {
            guard let t = tabelle else { return }
            let ist = Set(t.selectedRowIndexes.compactMap { $0 < zeilen.count ? zeilen[$0].nummer : nil })
            if ist == a { return }
            setztAuswahl = true
            let reihen = IndexSet(zeilen.enumerated().filter { a.contains($0.element.nummer) }.map(\.offset))
            t.selectRowIndexes(reihen, byExtendingSelection: false)
            setztAuswahl = false
            // Ein einzelner per Programm markierter Artikel (z. B. der nächste nach "Ignorieren") soll sichtbar sein (20.11.2026)
            if reihen.count == 1, let r = reihen.first { t.scrollRowToVisible(r) }
        }

        // Kopfzeile: eigene Sortierlogik statt der eingebauten
        func tableView(_ t: NSTableView, didClick c: NSTableColumn) {
            let id = c.identifier.rawValue
            if id == "bild" { return }
            let mehr = NSApp.currentEvent?.modifierFlags.contains(.command) == true || NSApp.currentEvent?.modifierFlags.contains(.control) == true
            let vorher = sortierung.first { $0.0 == id }
            let naechster: Bool? = vorher == nil ? true : (vorher!.1 ? false : nil)   // aufsteigend → absteigend → aus
            if mehr {
                if let i = sortierung.firstIndex(where: { $0.0 == id }) {
                    if let n = naechster { sortierung[i].1 = n } else { sortierung.remove(at: i) }
                } else { sortierung.append((id, true)) }
            } else {
                sortierung = naechster.map { [(id, $0)] } ?? []
            }
            UserDefaults.standard.set(sortierung.map { "\($0.0):\($0.1 ? "auf" : "ab")" }, forKey: "artikelliste.sortierung")
            sortiere()
        }

        func ladeSortierung() {
            let l = UserDefaults.standard.stringArray(forKey: "artikelliste.sortierung") ?? []
            sortierung = l.compactMap { s in let t = s.split(separator: ":"); return t.count == 2 ? (String(t[0]), t[1] == "auf") : nil }
        }

        func zeigeSortierung() {
            guard let t = tabelle else { return }
            for c in t.tableColumns {
                let s = spalten.first { $0.id == c.identifier.rawValue }
                if let i = sortierung.firstIndex(where: { $0.0 == c.identifier.rawValue }) {
                    t.setIndicatorImage(NSImage(named: sortierung[i].1 ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator"), in: c)
                    c.title = (s?.titel ?? "") + (sortierung.count > 1 ? " \(i + 1)" : "")
                } else {
                    t.setIndicatorImage(nil, in: c)
                    c.title = s?.titel ?? ""
                }
            }
            t.headerView?.needsDisplay = true
        }

        // Spalten ein- und ausblenden (Rechtsklick auf den Kopf)
        func menuNeedsUpdate(_ m: NSMenu) {
            m.removeAllItems()
            guard let t = tabelle else { return }
            for c in t.tableColumns.sorted(by: { a, b in (spalten.firstIndex { $0.id == a.identifier.rawValue } ?? 0) < (spalten.firstIndex { $0.id == b.identifier.rawValue } ?? 0) }) {
                let s = spalten.first { $0.id == c.identifier.rawValue }
                let titel = s?.id == "daten" ? "Daten (gespeichert, vollständig)" : (s?.id == "merker" ? "Merker (Beobachten, gespeichert)" : (s?.titel ?? ""))
                let it = NSMenuItem(title: titel, action: #selector(schalteSpalte(_:)), keyEquivalent: "")
                it.target = self; it.representedObject = c; it.state = c.isHidden ? .off : .on
                m.addItem(it)
            }
            m.addItem(.separator())
            let r = NSMenuItem(title: "Sortierung aufheben", action: #selector(sortierungAufheben), keyEquivalent: ""); r.target = self; m.addItem(r)
            let s = NSMenuItem(title: "Spalten zurücksetzen", action: #selector(spaltenZuruecksetzen), keyEquivalent: ""); s.target = self; m.addItem(s)
        }
        @objc func schalteSpalte(_ i: NSMenuItem) { (i.representedObject as? NSTableColumn)?.isHidden.toggle() }
        @objc func sortierungAufheben() { sortierung = []; UserDefaults.standard.removeObject(forKey: "artikelliste.sortierung"); sortiere() }
        @objc func spaltenZuruecksetzen() {
            guard let t = tabelle else { return }
            for (n, s) in spalten.enumerated() {
                guard let c = t.tableColumns.first(where: { $0.identifier.rawValue == s.id }) else { continue }
                if let ist = t.tableColumns.firstIndex(of: c), ist != n { t.moveColumn(ist, toColumn: n) }
                c.width = s.breite; c.isHidden = s.anfangsVersteckt
            }
        }

        func numberOfRows(in t: NSTableView) -> Int { zeilen.count }

        // Ziehen von Artikeln (Wunsch Nutzer 17.11.2026)
        func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row >= 0, row < zeilen.count else { return nil }
            let p = NSPasteboardItem(); p.setString(zeilen[row].nummer, forType: .string); return p
        }
        func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, willBeginAt p: NSPoint, forRowIndexes r: IndexSet) {
            OrdnerZiehen.id = nil
            ArtikelZiehen.nummern = r.compactMap { $0 < zeilen.count ? zeilen[$0].nummer : nil }
        }
        func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { ArtikelZiehen.nummern = [] }
        }

        func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
            guard let c, row < zeilen.count, let s = spalten.first(where: { $0.id == c.identifier.rawValue }) else { return nil }
            let a = zeilen[row]
            if s.id == "bild" {
                let iv = (t.makeView(withIdentifier: c.identifier, owner: self) as? NSImageView) ?? NSImageView()
                iv.identifier = c.identifier; iv.imageScaling = .scaleProportionallyUpOrDown
                iv.image = z.bilder.bild(a.nummer, max: 64)
                if iv.image == nil, let u = a.bildURL, let url = URL(string: u) {
                    let nr = a.nummer
                    URLSession.shared.dataTask(with: url) { d, _, _ in
                        guard let d, let b = NSImage(data: d) else { return }
                        DispatchQueue.main.async { if row < self.zeilen.count, self.zeilen[row].nummer == nr { iv.image = b } }
                    }.resume()
                }
                return iv
            }
            let tf = (t.makeView(withIdentifier: c.identifier, owner: self) as? NSTextField) ?? {
                let f = NSTextField(labelWithString: ""); f.identifier = c.identifier; f.lineBreakMode = .byTruncatingTail; f.cell?.truncatesLastVisibleLine = true; return f
            }()
            tf.alignment = s.rechts ? .right : (s.id == "status" ? .center : .left)
            if s.id == "status" { tf.attributedStringValue = Status.symbol(a); tf.toolTip = (Status.symbol(a).attribute(.toolTip, at: 0, effectiveRange: nil) as? String) }
            else if s.id == "daten" { let d = Status.daten(a); tf.attributedStringValue = d.0; tf.toolTip = d.1 }
            else if s.id == "merker" { let m = Status.merker(a, detailsGeladen: z.trefferDetails[a.nummer] != nil); tf.attributedStringValue = m.0; tf.toolTip = m.1 }
            else { tf.stringValue = s.text(a); tf.toolTip = s.id == "titel" ? a.titel + "\n" + a.nummer : nil }
            // Verkaufsoptionen hervorheben wie BayWotch (Optionen Kap. 12.8.1, Bild 032 an): Fett, Hervorgehoben (Hintergrund), Rahmen; nur im Artikelnamen
            let hv = hervorheben && s.id == "titel"
            tf.font = hv && a.fett ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 12)
            tf.drawsBackground = hv && a.hervorgehoben
            tf.backgroundColor = hv && a.hervorgehoben ? NSColor.systemYellow.withAlphaComponent(0.3) : .clear
            tf.wantsLayer = true
            tf.layer?.borderWidth = hv && a.rahmen ? 1 : 0
            tf.layer?.borderColor = NSColor.systemOrange.cgColor
            // Symbolspalten nicht mit "…" abschneiden (Hinweis Nutzer 14.11.2026: "drei rote Punkte" statt 💾!, Auge nicht sichtbar)
            if s.id == "daten" || s.id == "merker" { tf.lineBreakMode = .byClipping; tf.cell?.truncatesLastVisibleLine = false } else { tf.lineBreakMode = .byTruncatingTail; tf.cell?.truncatesLastVisibleLine = true }
            return tf
        }

        func tableViewSelectionDidChange(_ n: Notification) {
            guard !setztAuswahl, let t = tabelle else { return }
            let a = Set(t.selectedRowIndexes.compactMap { $0 < zeilen.count ? zeilen[$0].nummer : nil })
            // selectedRow = die zuletzt markierte oder zur Auswahl hinzugekommene Zeile (NSTableView)
            let letzte = t.selectedRow >= 0 && t.selectedRow < zeilen.count ? zeilen[t.selectedRow].nummer : nil
            DispatchQueue.main.async {
                if self.z.zuletztMarkiert != letzte { self.z.zuletztMarkiert = letzte }
                if self.z.auswahl != a { self.z.auswahl = a }
            }
        }

        /// Klick auf einen Artikel zeigt "Artikeldetails" (Wunsch Nutzer 16.11.2026); nur bei einem Klick auf eine Zeile, nicht bei
        /// Auswahl per Programm oder Tastatur, damit Suchen und Abgleiche den Reiter nicht wechseln.
        @objc func einzelklick(_ t: NSTableView) {
            guard t.clickedRow >= 0, t.clickedRow < zeilen.count else { return }
            if z.suchbereich != .details { z.suchbereich = .details }
        }

        /// Rechtsklick: nicht markierte Zeile zuerst markieren, markierte Mehrfachauswahl bleibt; Reiter oben bleibt unverändert
        func rechtsklick(_ zeile: Int) -> NSMenu? {
            guard let t = tabelle, zeile < zeilen.count else { return nil }
            let nr = zeilen[zeile].nummer
            if !t.selectedRowIndexes.contains(zeile) { t.selectRowIndexes(IndexSet(integer: zeile), byExtendingSelection: false) }
            let a = Set(t.selectedRowIndexes.compactMap { $0 < zeilen.count ? zeilen[$0].nummer : nil })
            if z.auswahl != a { z.zuletztMarkiert = nr; z.auswahl = a }
            return ArtikelMenue.menue(z, angeklickt: nr)
        }

        @objc func doppelklick(_ t: NSTableView) {
            guard t.clickedRow >= 0, t.clickedRow < zeilen.count else { return }
            // Doppelklick auf die Spalte Notiz-Text: Notiz bearbeiten (Wunsch Nutzer 14.11.2026)
            if t.clickedColumn >= 0, t.clickedColumn < t.tableColumns.count {
                let sp = t.tableColumns[t.clickedColumn].identifier.rawValue, nr = zeilen[t.clickedRow].nummer
                switch sp {
                case "notiz": z.bearbeiteNotiz(nr); return
                case "gruppe": z.gruppeWaehlen(nr); return
                case "gpreis": z.betragBearbeiten(nr, feld: "preis"); return
                case "maxgebot": z.betragBearbeiten(nr, feld: "max_gebot"); return
                default: break
                }
            }
            // BayWotch-Option "Artikel bei Doppelklick im Browser öffnen" (Bild 025, an)
            z.auswahl = [zeilen[t.clickedRow].nummer]; z.oeffneBeiEbay()
        }
    }
}
