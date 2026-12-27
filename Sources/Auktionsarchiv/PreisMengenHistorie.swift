import Foundation
import SQLite3
import SwiftUI

// Preis- und Mengenhistorie (Wunsch Nutzer 15.11.2026): Bei Festpreis- und Sofortkaufangeboten ändern Verkäufer Sofortkaufpreis
// und angebotene Stückzahl; eBay liefert dazu keine Historie. LotScout hält deshalb bei jedem eBay-Abruf (Abgleich, Auffrischen,
// erstes Speichern) den Stand fest, sobald sich Sofortkaufpreis (mit Währung), angebotene oder verkaufte Stückzahl ändert.
// Jede Zeile ist ein Stand mit dem Zeitpunkt, an dem LotScout ihn gesehen hat. Beim ersten erkannten Wechsel wird zusätzlich
// der alte Stand mit seinem letzten Aktualisierungszeitpunkt (artikel.update_date) gesichert.
// Erweitert 27.12.2026 (Wunsch Nutzer): alle Angebote, auch Auktionen, mit Gebotspreis und Zahl der Gebote. Jede Zeile enthält den
// vollständigen Stand, nicht nur die geänderten Werte. Verglichen wird mit der letzten eigenen Zeile; hat ein Artikel noch keine,
// wird beim nächsten Abruf auch ohne Änderung einmal der volle Stand eingetragen (BayWotch-Zeilen kennen nur die verkaufte Stückzahl).
// BayWotch-Tabelle menge (Verkaufshistorie, nur verkaufte Stückzahl) wird einmalig übernommen, quelle = 'BayWotch'.

struct HistorieEintrag: Identifiable {
    let id: Int64
    let zeitpunkt: String
    let waehrung: String?
    let preisE4: Int64?
    let gebotE4: Int64?     // nur Auktionen
    let gebote: Int64?      // nur Auktionen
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
        // Gebotspreis und Zahl der Gebote (Schemastand 3, 27.12.2026); Fehler, wenn schon vorhanden, wird ignoriert
        try? ausfuehren("ALTER TABLE preis_menge_historie ADD COLUMN gebot_e4 INTEGER")
        try? ausfuehren("ALTER TABLE preis_menge_historie ADD COLUMN gebote INTEGER")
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

    /// Vollständiger Stand einer Historienzeile.
    struct HistorieStand: Equatable {
        var waehrung: String?, sofortE4: Int64?, gebotE4: Int64?, gebote: Int64?, angeboten: Int64?, verkauft: Int64?
    }
    static func istAuktion(_ optionen: String) -> Bool { optionen.uppercased().split(separator: ",").contains("AUCTION") }

    private func historieEinfuegen(_ nr: String, _ zeit: String, _ s: HistorieStand, _ q: String) throws {
        try abfrage("INSERT INTO preis_menge_historie (article_no, zeitpunkt, waehrung, sofortpreis_e4, gebot_e4, gebote, menge_angeboten, menge_verkauft, quelle) VALUES (?,?,?,?,?,?,?,?,?)",
                    [.text(nr), .text(zeit), Datenbank.t(s.waehrung), Datenbank.i(s.sofortE4), Datenbank.i(s.gebotE4), Datenbank.i(s.gebote),
                     Datenbank.i(s.angeboten), Datenbank.i(s.verkauft), .text(q)])
    }

    /// Erster Stand beim Speichern eines neuen Artikels (alle Angebotsarten).
    func historieErsterStand(_ t: Treffer) throws {
        let auktion = Datenbank.istAuktion(t.kaufoptionen)
        let s = HistorieStand(waehrung: t.waehrung, sofortE4: t.sofortE4 > 0 ? t.sofortE4 : nil,
                              gebotE4: auktion && t.gebotE4 > 0 ? t.gebotE4 : nil, gebote: auktion ? Int64(t.gebote) : nil,
                              angeboten: t.mengeGesamt.map(Int64.init), verkauft: t.verkauft.map(Int64.init))
        try historieEinfuegen(t.nummer, Datenbank.jetzt, s, "LotScout")
    }

    /// Stand eines Artikels, wie er gerade in der Artikeltabelle steht.
    private func standAusArtikel(_ nummer: String) throws -> (stand: HistorieStand, zeit: String?, auktion: Bool)? {
        var e: (HistorieStand, String?, Bool)?
        try abfrage("""
            SELECT w.code, a.buyitnow_price, a.current_bid, a.bid_count, a.quant_total, a.quant_sold, a.update_date,
                   COALESCE(NULLIF(a.kaufoptionen,''), CASE WHEN a.auction_type IN (1,4) THEN 'AUCTION' ELSE '' END)
            FROM artikel a LEFT JOIN waehrung w ON w.id=a.currency_id WHERE a.article_no=?
            """, [.text(nummer)]) { st in
            func positiv(_ i: Int32) -> Int64? { Datenbank.zahl(st, i).flatMap { $0 > 0 ? $0 : nil } }
            let auktion = Datenbank.istAuktion(Datenbank.text(st, 7) ?? "")
            // bid_count ist bei Festpreis die verkaufte Stückzahl, deshalb Gebote nur bei Auktionen
            e = (HistorieStand(waehrung: Datenbank.text(st, 0), sofortE4: positiv(1), gebotE4: auktion ? positiv(2) : nil,
                               gebote: auktion ? (Datenbank.zahl(st, 3) ?? 0) : nil, angeboten: Datenbank.zahl(st, 4), verkauft: Datenbank.zahl(st, 5)),
                 Datenbank.text(st, 6), auktion)
        }
        return e
    }

    /// Vor dem Überschreiben durch neue eBay-Daten aufrufen. Liefert true, wenn ein neuer Stand eingetragen wurde.
    @discardableResult
    func merkePreisMenge(_ t: Treffer) throws -> Bool {
        guard let alt = try standAusArtikel(t.nummer) else { return false }
        var letzter: HistorieStand?, letzteZeile: Int64 = 0, letzteZeit = ""
        try abfrage("""
            SELECT waehrung, sofortpreis_e4, gebot_e4, gebote, menge_angeboten, menge_verkauft, rowid, zeitpunkt FROM preis_menge_historie
            WHERE article_no=? AND quelle<>'BayWotch' ORDER BY zeitpunkt DESC, rowid DESC LIMIT 1
            """, [.text(t.nummer)]) { st in
            letzter = HistorieStand(waehrung: Datenbank.text(st, 0), sofortE4: Datenbank.zahl(st, 1), gebotE4: Datenbank.zahl(st, 2),
                                    gebote: Datenbank.zahl(st, 3), angeboten: Datenbank.zahl(st, 4), verkauft: Datenbank.zahl(st, 5))
            letzteZeile = sqlite3_column_int64(st, 6); letzteZeit = Datenbank.text(st, 7) ?? ""
        }
        // Nicht gelieferte Werte gelten als unverändert (wie die COALESCE-Logik im Abgleich)
        let auktion = t.kaufoptionen.isEmpty ? alt.auktion : Datenbank.istAuktion(t.kaufoptionen)
        var neu = HistorieStand()
        // Auktion mit Sofortkauf: eBay nimmt den Sofortkaufpreis nach dem ersten Gebot heraus, dann ist er wirklich weg
        neu.sofortE4 = t.sofortE4 > 0 ? t.sofortE4 : (auktion && !t.kaufoptionen.isEmpty ? nil : alt.stand.sofortE4)
        neu.gebotE4 = auktion ? (t.gebotE4 > 0 ? t.gebotE4 : alt.stand.gebotE4) : nil
        neu.gebote = auktion ? (t.kaufoptionen.isEmpty ? alt.stand.gebote : Int64(t.gebote)) : nil
        neu.angeboten = t.mengeGesamt.map(Int64.init) ?? alt.stand.angeboten ?? letzter?.angeboten
        neu.verkauft = t.verkauft.map(Int64.init) ?? alt.stand.verkauft ?? letzter?.verkauft
        neu.waehrung = t.sofortE4 > 0 || t.gebotE4 > 0 ? t.waehrung : alt.stand.waehrung
        guard neu != letzter else { return false }
        // Suchtreffer liefern keine Stückzahlen. Kommen sie kurz nach dem Speichern mit dem Einzelabruf (höchstens 10 Minuten) und ist
        // sonst nichts anders, wird diese erste Zeile vervollständigt statt eine zweite angelegt. Bekannte Werte werden nie überschrieben.
        if let l = letzter, l.angeboten == nil || l.verkauft == nil,
           let von = ArtikelTabelle.lesen.date(from: letzteZeit), Date().timeIntervalSince(von) <= 600 {
            var ergaenzt = l
            ergaenzt.angeboten = l.angeboten ?? neu.angeboten; ergaenzt.verkauft = l.verkauft ?? neu.verkauft
            if ergaenzt == neu {
                try abfrage("UPDATE preis_menge_historie SET menge_angeboten=?, menge_verkauft=? WHERE rowid=?",
                            [Datenbank.i(neu.angeboten), Datenbank.i(neu.verkauft), .int(letzteZeile)])
                return true
            }
        }
        // Alten Stand sichern, wenn LotScout für diesen Artikel noch keinen eigenen Stand hat und sich etwas geändert hat
        if letzter == nil, alt.stand != neu {
            try historieEinfuegen(t.nummer, alt.zeit ?? Datenbank.jetzt, alt.stand, "LotScout, alter Stand")
        }
        try historieEinfuegen(t.nummer, Datenbank.jetzt, neu, "LotScout")
        return true
    }

    func preisMengenHistorie(_ nummer: String) -> [HistorieEintrag] {
        var l: [HistorieEintrag] = []
        _ = try? abfrage("""
            SELECT rowid, zeitpunkt, waehrung, sofortpreis_e4, menge_angeboten, menge_verkauft, quelle, gebot_e4, gebote
            FROM preis_menge_historie WHERE article_no=? ORDER BY zeitpunkt, rowid
            """, [.text(nummer)]) { st in
            l.append(HistorieEintrag(id: sqlite3_column_int64(st, 0), zeitpunkt: Datenbank.text(st, 1) ?? "", waehrung: Datenbank.text(st, 2),
                                     preisE4: Datenbank.zahl(st, 3), gebotE4: Datenbank.zahl(st, 7), gebote: Datenbank.zahl(st, 8), angeboten: Datenbank.zahl(st, 4), verkauft: Datenbank.zahl(st, 5),
                                     quelle: Datenbank.text(st, 6) ?? ""))
        }
        return l
    }

    /// Aktueller Stand aus der Artikeltabelle (für die Fußzeile des Fensters)
    func aktuellerPreisMengenStand(_ nummer: String) -> HistorieEintrag? {
        guard let a = try? standAusArtikel(nummer) else { return nil }
        let e = HistorieEintrag(id: 0, zeitpunkt: a.zeit ?? "", waehrung: a.stand.waehrung, preisE4: a.stand.sofortE4, gebotE4: a.stand.gebotE4,
                                gebote: a.stand.gebote, angeboten: a.stand.angeboten, verkauft: a.stand.verkauft, quelle: "Artikel")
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
        let id: Int64; let zeit: String; let preis: String; let gebot: String; let gebote: String; let angeboten: String; let verkauft: String; let seit: String; let zeitraum: String; let quelle: String
    }
    func preis(_ e: HistorieEintrag) -> String { betrag(e.preisE4, e) }
    func betrag(_ wert: Int64?, _ e: HistorieEintrag) -> String {
        guard let p = wert, p > 0 else { return "" }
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
            l.append(Anzeige(id: e.id, zeit: ArtikelTabelle.anzeige(e.zeitpunkt), preis: preis(e), gebot: betrag(e.gebotE4, e), gebote: e.gebote.map(String.init) ?? "",
                             angeboten: e.angeboten.map(String.init) ?? "",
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
                TableColumn("Gebot", value: \.gebot).width(min: 70, ideal: 85)
                TableColumn("Gebote", value: \.gebote).width(min: 42, ideal: 48)
                TableColumn("Angeboten", value: \.angeboten).width(min: 55, ideal: 62)
                TableColumn("Verkauft", value: \.verkauft).width(min: 50, ideal: 55)
                TableColumn("seit letztem", value: \.seit).width(min: 55, ideal: 76)
                TableColumn("Zeitraum", value: \.zeitraum).width(min: 85, ideal: 95)
                TableColumn("Quelle", value: \.quelle).width(min: 70, ideal: 140)
            }.frame(minHeight: 240)
            if zeilen.isEmpty {
                Text("Noch kein Stand erfasst. LotScout trägt beim nächsten Abgleich den vollständigen Stand ein und danach bei jeder Änderung von Sofortkaufpreis, Gebot, Zahl der Gebote, angebotener oder verkaufter Stückzahl.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let a = aktuell {
                Text("Aktueller Stand (zuletzt aktualisiert \(ArtikelTabelle.anzeige(a.zeitpunkt))): Sofortkaufpreis \(preis(a).isEmpty ? "keiner" : preis(a))\(a.gebote == nil ? "" : ", Gebot \(betrag(a.gebotE4, a).isEmpty ? "keins" : betrag(a.gebotE4, a)), Gebote \(a.gebote ?? 0)"), angeboten \(a.angeboten.map(String.init) ?? "?"), verkauft \(a.verkauft.map(String.init) ?? "?")")
                    .font(.caption)
            }
            HStack { Spacer(); Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14).frame(width: 980, height: 430)
        .onAppear {
            zeilen = z.db?.preisMengenHistorie(auftrag.nummer) ?? []
            aktuell = z.db?.aktuellerPreisMengenStand(auftrag.nummer)
        }
    }
}
