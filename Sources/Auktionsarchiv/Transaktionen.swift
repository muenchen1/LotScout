import SwiftUI
import SQLite3

/// Transaktionen eines Artikels (22.11.2026, Entscheidung Nutzer "Export und Transaktionen bauen").
/// Anzeige der aus BayWotch übernommenen Tabelle transaktion (BayWotch Menü Artikelliste "Transaktionen aufrufen"):
/// je Kauf Transaktions-ID, gekaufte Menge, Kaufdatum, Erfassungsdatum, Preisvorschlag ja/nein und Preis (1/10000 der Artikelwährung).
/// Beleg Einheit Preis: Artikel <Artikelnummer> Sofortkauf 143900 (14,39 EUR), Transaktionen 164900 und 169900 (16,49 und 16,99 EUR, 2013).
struct Transaktion: Identifiable, Hashable {
    let id: Int
    let tid: String; let menge: Int64?; let kaufdatum: String; let erfasst: String; let preisvorschlag: Bool; let preisE4: Int64?
}

extension Datenbank {
    func transaktionen(_ nummer: String) -> [Transaktion] {
        var l: [Transaktion] = []
        _ = try? abfrage("SELECT tid, quantity_purchased, purchase_date, create_date, best_offer, price FROM transaktion WHERE article_no=? ORDER BY purchase_date, tid",
                         [.text(nummer)]) { st in
            l.append(Transaktion(id: l.count, tid: Datenbank.text(st, 0) ?? "", menge: Datenbank.zahl(st, 1), kaufdatum: Datenbank.text(st, 2) ?? "",
                                 erfasst: Datenbank.text(st, 3) ?? "", preisvorschlag: (Datenbank.zahl(st, 4) ?? 0) != 0, preisE4: Datenbank.zahl(st, 5)))
        }
        return l
    }
    /// Währungs-ID des Artikels (für die Preise der Transaktionen)
    func artikelWaehrung(_ nummer: String) -> Int64? {
        var w: Int64?
        _ = try? abfrage("SELECT currency_id FROM artikel WHERE article_no=?", [.text(nummer)]) { st in w = Datenbank.zahl(st, 0) }
        return w
    }
}

struct TransaktionAuftrag: Identifiable { let id = UUID(); let nummer: String; let titel: String }

extension AppZustand {
    func zeigeTransaktionen() {
        guard let nr = auswahl.first else { return }
        let titel = aktuelleListe.first(where: { $0.nummer == nr })?.titel ?? nr
        transaktionAuftrag = TransaktionAuftrag(nummer: nr, titel: titel)
    }
}

struct TransaktionenDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let auftrag: TransaktionAuftrag
    @State private var zeilen: [Transaktion] = []
    @State private var waehrung: Waehrung?

    struct Anzeige: Identifiable { let id: Int; let kauf: String; let menge: String; let preis: String; let summe: String; let vorschlag: String; let erfasst: String; let tid: String }
    func geld(_ e4: Int64?) -> String { guard let e4 else { return "" }; return Geld.text(e4, waehrung) }
    var anzeige: [Anzeige] {
        zeilen.map { t in
            Anzeige(id: t.id, kauf: ArtikelTabelle.anzeige(t.kaufdatum), menge: t.menge.map(String.init) ?? "", preis: geld(t.preisE4),
                    summe: (t.preisE4 != nil && t.menge != nil) ? geld(t.preisE4! * t.menge!) : "", vorschlag: t.preisvorschlag ? "ja" : "",
                    erfasst: ArtikelTabelle.anzeige(t.erfasst), tid: t.tid)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Transaktionen").font(.headline)
            Text(auftrag.titel).font(.callout).fontWeight(.semibold).lineLimit(2)
            Table(anzeige) {
                TableColumn("Kaufdatum", value: \.kauf).width(min: 130, ideal: 135)
                TableColumn("Menge", value: \.menge).width(min: 45, ideal: 50)
                TableColumn("Preis", value: \.preis).width(min: 80, ideal: 90)
                TableColumn("Summe", value: \.summe).width(min: 80, ideal: 95)
                TableColumn("Preisvorschlag", value: \.vorschlag).width(min: 80, ideal: 90)
                TableColumn("Erfasst", value: \.erfasst).width(min: 130, ideal: 135)
                TableColumn("Transaktions-ID", value: \.tid).width(min: 110, ideal: 130)
            }.frame(minHeight: 240)
            if zeilen.isEmpty {
                Text("Für diesen Artikel sind keine Transaktionen gespeichert. Transaktionen stammen aus der Übernahme der BayWotch-Datenbank; die Browse API von eBay liefert keine Käuferdaten, LotScout ergänzt deshalb keine neuen.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                let menge = zeilen.compactMap(\.menge).reduce(0, +)
                let umsatz = zeilen.reduce(Int64(0)) { $0 + (($1.preisE4 ?? 0) * ($1.menge ?? 0)) }
                Text("\(zeilen.count) Transaktionen, \(menge) Stück, zusammen \(geld(umsatz)). Quelle: Übernahme aus BayWotch; neue Käufe liefert die Browse API von eBay nicht.")
                    .font(.caption)
            }
            HStack { Spacer(); Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14).frame(width: 860, height: 430)
        .onAppear {
            zeilen = z.db?.transaktionen(auftrag.nummer) ?? []
            waehrung = z.db?.artikelWaehrung(auftrag.nummer).flatMap { z.waehrungen[$0] }
        }
    }
}
