import Foundation
import SQLite3
import SwiftUI

// Preis- und Mengenhistorie (Wunsch Nutzer 15.11.2026): Bei Festpreis- und Sofortkaufangeboten ändern Verkäufer Sofortkaufpreis
// und angebotene Stückzahl; eBay liefert dazu keine Historie. LotScout hält deshalb bei jedem eBay-Abruf (Abgleich, Auffrischen,
// erstes Speichern) den Stand fest, sobald sich Sofortkaufpreis (mit Währung), angebotene oder verkaufte Stückzahl ändert.
// Jede Zeile ist ein Stand mit dem Zeitpunkt, an dem LotScout ihn gesehen hat. Beim ersten erkannten Wechsel wird zusätzlich
// der alte Stand mit seinem letzten Aktualisierungszeitpunkt (artikel.update_date) gesichert.
// BayWotch-Tabelle menge (Verkaufshistorie, nur verkaufte Stückzahl) wird einmalig übernommen, quelle = 'BayWotch'.

struct HistorieEintrag: Identifiable {
    let id: Int64
    let zeitpunkt: String
    let waehrung: String?
    let preisE4: Int64?
    let angeboten: Int64?
    let verkauft: Int64?
    let quelle: String
}

struct HistorieAuftrag: Identifiable { let id = UUID(); let nummer: String; let titel: String }

extension Datenbank {
    func richtePreisMengenHistorieEin() {
        try? ausfuehren("""
            CREATE TABLE IF NOT EXISTS preis_menge_historie (article_no TEXT NOT NULL, zeitpunkt TEXT NOT NULL, waehrung TEXT,
                sofortpreis_e4 INTEGER, menge_angeboten INTEGER, menge_verkauft INTEGER, quelle TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS ix_preis_menge_historie ON preis_menge_historie(article_no, zeitpunkt);
            """)
        // Einmalige Übernahme der BayWotch-Verkaufshistorie (Tabelle menge), nur wenn noch nichts aus BayWotch übernommen wurde
        var schon = 0, mengeDa = 0
        _ = try? abfrage("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='menge'") { st in mengeDa = Int(sqlite3_column_int64(st, 0)) }
        guard mengeDa > 0 else { return }
        _ = try? abfrage("SELECT COUNT(*) FROM preis_menge_historie WHERE quelle='BayWotch'") { st in schon = Int(sqlite3_column_int64(st, 0)) }
        guard schon == 0 else { return }
        let n = (try? abfrage("""
            INSERT INTO preis_menge_historie (article_no, zeitpunkt, menge_verkauft, quelle)
            SELECT article_no, update_date, quantity_sold, 'BayWotch' FROM menge WHERE article_no IS NOT NULL AND update_date IS NOT NULL
            """)) ?? 0
        if n > 0 { ereignis("Preis- und Mengenhistorie", "\(n) Einträge aus der BayWotch-Verkaufshistorie (Tabelle menge) übernommen") }
    }

    /// Nur Festpreis- oder Sofortkaufangebote.
    static func mitSofortkauf(_ t: Treffer) -> Bool { t.sofortE4 > 0 || t.kaufoptionen.uppercased().contains("FIXED_PRICE") }

    private func historieEinfuegen(_ nr: String, _ zeit: String, _ w: String?, _ p: Int64?, _ a: Int64?, _ v: Int64?, _ q: String) throws {
        try abfrage("INSERT INTO preis_menge_historie VALUES (?,?,?,?,?,?,?)",
                    [.text(nr), .text(zeit), Datenbank.t(w), Datenbank.i(p), Datenbank.i(a), Datenbank.i(v), .text(q)])
    }

    /// Erster Stand beim Speichern eines neuen Artikels.
    func historieErsterStand(_ t: Treffer) throws {
        guard Datenbank.mitSofortkauf(t) else { return }
        try historieEinfuegen(t.nummer, Datenbank.jetzt, t.waehrung, t.sofortE4 > 0 ? t.sofortE4 : nil,
                              t.mengeGesamt.map(Int64.init), t.verkauft.map(Int64.init), "LotScout")
    }

    /// Vor dem Überschreiben durch neue eBay-Daten aufrufen. Liefert true, wenn ein neuer Stand eingetragen wurde.
    @discardableResult
    func merkePreisMenge(_ t: Treffer) throws -> Bool {
        var alt: (p: Int64?, w: String?, a: Int64?, v: Int64?, zeit: String?, opt: String?)?
        try abfrage("""
            SELECT a.buyitnow_price, w.code, a.quant_total, a.quant_sold, a.update_date, a.kaufoptionen
            FROM artikel a LEFT JOIN waehrung w ON w.id=a.currency_id WHERE a.article_no=?
            """, [.text(t.nummer)]) { st in
            alt = (Datenbank.zahl(st, 0), Datenbank.text(st, 1), Datenbank.zahl(st, 2), Datenbank.zahl(st, 3), Datenbank.text(st, 4), Datenbank.text(st, 5))
        }
        guard let alt else { return false }
        let altSofort = (alt.p ?? 0) > 0 || (alt.opt ?? "").uppercased().contains("FIXED_PRICE")
        guard Datenbank.mitSofortkauf(t) || altSofort else { return false }
        // Nicht gelieferte Werte gelten als unverändert (wie die COALESCE-Logik im Abgleich); Preis 0 = kein Sofortkaufpreis geliefert
        let p = t.sofortE4 > 0 ? t.sofortE4 : alt.p
        let w = t.sofortE4 > 0 ? t.waehrung : alt.w
        let a = t.mengeGesamt.map(Int64.init) ?? alt.a
        let v = t.verkauft.map(Int64.init) ?? alt.v
        let altP = (alt.p ?? 0) > 0 ? alt.p : nil
        guard p != altP || a != alt.a || v != alt.v || (p != nil && w != alt.w) else { return false }
        // Alten Stand sichern, wenn LotScout für diesen Artikel noch keinen eigenen Stand hat
        var eigene = 0
        try abfrage("SELECT COUNT(*) FROM preis_menge_historie WHERE article_no=? AND quelle<>'BayWotch'", [.text(t.nummer)]) { st in eigene = Int(sqlite3_column_int64(st, 0)) }
        if eigene == 0 {
            try historieEinfuegen(t.nummer, alt.zeit ?? Datenbank.jetzt, altP == nil ? nil : alt.w, altP, alt.a, alt.v, "LotScout, alter Stand")
        }
        try historieEinfuegen(t.nummer, Datenbank.jetzt, p == nil ? nil : w, p, a, v, "LotScout")
        return true
    }

    func preisMengenHistorie(_ nummer: String) -> [HistorieEintrag] {
        var l: [HistorieEintrag] = []
        _ = try? abfrage("""
            SELECT rowid, zeitpunkt, waehrung, sofortpreis_e4, menge_angeboten, menge_verkauft, quelle
            FROM preis_menge_historie WHERE article_no=? ORDER BY zeitpunkt, rowid
            """, [.text(nummer)]) { st in
            l.append(HistorieEintrag(id: sqlite3_column_int64(st, 0), zeitpunkt: Datenbank.text(st, 1) ?? "", waehrung: Datenbank.text(st, 2),
                                     preisE4: Datenbank.zahl(st, 3), angeboten: Datenbank.zahl(st, 4), verkauft: Datenbank.zahl(st, 5),
                                     quelle: Datenbank.text(st, 6) ?? ""))
        }
        return l
    }

    /// Aktueller Stand aus der Artikeltabelle (für die Fußzeile des Fensters)
    func aktuellerPreisMengenStand(_ nummer: String) -> HistorieEintrag? {
        var e: HistorieEintrag?
        _ = try? abfrage("""
            SELECT a.update_date, w.code, a.buyitnow_price, a.quant_total, a.quant_sold FROM artikel a
            LEFT JOIN waehrung w ON w.id=a.currency_id WHERE a.article_no=?
            """, [.text(nummer)]) { st in
            e = HistorieEintrag(id: 0, zeitpunkt: Datenbank.text(st, 0) ?? "", waehrung: Datenbank.text(st, 1), preisE4: Datenbank.zahl(st, 2),
                                angeboten: Datenbank.zahl(st, 3), verkauft: Datenbank.zahl(st, 4), quelle: "Artikel")
        }
        return e
    }
}

extension AppZustand {
    func zeigePreisMengenHistorie() {
        guard let nr = auswahl.first else { return }
        let titel = aktuelleListe.first(where: { $0.nummer == nr })?.titel ?? nr
        historieAuftrag = HistorieAuftrag(nummer: nr, titel: titel)
    }
}

/// Fenster wie BayWotch "Verkaufshistorie" (Bild vom Nutzer 15.11.2026), erweitert um Sofortkaufpreis und angebotene Stückzahl.
struct PreisMengenHistorieDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let auftrag: HistorieAuftrag
    @State private var zeilen: [HistorieEintrag] = []
    @State private var aktuell: HistorieEintrag?

    struct Anzeige: Identifiable {
        let id: Int64; let zeit: String; let preis: String; let angeboten: String; let verkauft: String; let seit: String; let zeitraum: String; let quelle: String
    }
    func preis(_ e: HistorieEintrag) -> String {
        guard let p = e.preisE4, p > 0 else { return "" }
        return Geld.text(p, e.waehrung.map { c in z.waehrungen.values.first(where: { $0.code == c }) ?? Waehrung(id: 0, code: c, symbol: c) })
    }
    static func zeitraum(_ von: String, _ bis: String) -> String {
        let f = ArtikelTabelle.lesen
        guard let a = f.date(from: von), let b = f.date(from: bis), b >= a else { return "" }
        let s = Int(b.timeIntervalSince(a))
        return String(format: "%dT %02d:%02d:%02d", s / 86400, (s % 86400) / 3600, (s % 3600) / 60, s % 60)
    }
    var anzeige: [Anzeige] {
        var l: [Anzeige] = []
        var vorZeit: String?, vorVerkauft: Int64?
        for e in zeilen {
            let seit: String = { guard let v = e.verkauft, let alt = vorVerkauft else { return "" }; return String(v - alt) }()
            l.append(Anzeige(id: e.id, zeit: ArtikelTabelle.anzeige(e.zeitpunkt), preis: preis(e), angeboten: e.angeboten.map(String.init) ?? "",
                             verkauft: e.verkauft.map(String.init) ?? "", seit: seit, zeitraum: vorZeit.map { Self.zeitraum($0, e.zeitpunkt) } ?? "", quelle: e.quelle))
            vorZeit = e.zeitpunkt
            if let v = e.verkauft { vorVerkauft = v }
        }
        return l
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preis- und Mengenhistorie").font(.headline)
            Text(auftrag.titel).font(.callout).fontWeight(.semibold).lineLimit(2)
            Table(anzeige) {
                TableColumn("Zeitpunkt", value: \.zeit).width(min: 135, ideal: 135)
                TableColumn("Sofortkaufpreis", value: \.preis).width(min: 85, ideal: 95)
                TableColumn("Angeboten", value: \.angeboten).width(min: 55, ideal: 62)
                TableColumn("Verkauft", value: \.verkauft).width(min: 50, ideal: 55)
                TableColumn("seit letztem", value: \.seit).width(min: 55, ideal: 65)
                TableColumn("Zeitraum", value: \.zeitraum).width(min: 85, ideal: 95)
                TableColumn("Quelle", value: \.quelle).width(min: 70, ideal: 115)
            }.frame(minHeight: 240)
            if zeilen.isEmpty {
                Text("Noch keine Änderung erfasst. LotScout trägt einen Stand ein, sobald sich bei einem Abgleich Sofortkaufpreis, angebotene oder verkaufte Stückzahl ändert (nur Festpreis- und Sofortkaufangebote).")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let a = aktuell {
                Text("Aktueller Stand (zuletzt aktualisiert \(ArtikelTabelle.anzeige(a.zeitpunkt))): Sofortkaufpreis \(preis(a).isEmpty ? "keiner" : preis(a)), angeboten \(a.angeboten.map(String.init) ?? "?"), verkauft \(a.verkauft.map(String.init) ?? "?")")
                    .font(.caption)
            }
            HStack { Spacer(); Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14).frame(width: 820, height: 430)
        .onAppear {
            zeilen = z.db?.preisMengenHistorie(auftrag.nummer) ?? []
            aktuell = z.db?.aktuellerPreisMengenStand(auftrag.nummer)
        }
    }
}
