import Foundation
import AppKit
import SwiftUI
import SQLite3

/// Aufräumen: beendete, nicht verkaufte Artikel nach "Gelöschte Objekte" (Wunsch Nutzer 20.11.2026).
/// "Beendet, nicht verkauft" wie das Statussymbol in der Liste (gelber Smiley): finished = 1 und weder Gebote noch verkaufte Menge.
/// Ausgenommen: die Systemordner, Ordner mit der Eigenschaft "Beim Aufräumen nicht anfassen" samt Unterordnern und Artikel,
/// deren Ende LotScout nur angenommen hat (eBay liefert sie nicht mehr; ob sie verkauft wurden, ist nicht sicher).
extension Datenbank {
    static let nichtVerkauftBedingung = "COALESCE(a.finished,0)=1 AND NOT (COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0) AND COALESCE(a.ende_angenommen,0)=0"

    func setzeAufraeumSchutz(_ id: Int64, _ an: Bool) throws {
        try abfrage("UPDATE ordner SET aufraeumen_schutz=? WHERE id=?", [.int(an ? 1 : 0), .int(id)])
        ereignis("Ordner", "Ordner \(id): Beim Aufräumen nicht anfassen \(an ? "ein" : "aus")")
    }

    private func nvBereich(ausgenommen: Set<Int64>, nurIn: [Int64]?) -> String {
        let aus = [Datenbank.ordnerGeloescht, Datenbank.ordnerIgnorieren] + Array(ausgenommen)
        var b = "a.ordner_id NOT IN (\(aus.map(String.init).joined(separator: ",")))"
        if let nurIn { b += " AND a.ordner_id IN (\(nurIn.map(String.init).joined(separator: ",")))" }
        return b
    }

    /// Vorschau: Artikelzahl je Ordner; dazu, wie viele nur wegen angenommenem Ende bleiben
    func nichtVerkaufteVorschau(ausgenommen: Set<Int64>, nurIn: [Int64]? = nil) throws -> (jeOrdner: [(Int64, Int)], angenommen: Int) {
        var l: [(Int64, Int)] = []
        try abfrage("SELECT a.ordner_id, COUNT(*) FROM artikel a WHERE \(nvBereich(ausgenommen: ausgenommen, nurIn: nurIn)) AND \(Datenbank.nichtVerkauftBedingung) GROUP BY a.ordner_id ORDER BY COUNT(*) DESC") { st in
            l.append((sqlite3_column_int64(st, 0), Int(sqlite3_column_int64(st, 1))))
        }
        var ang = 0
        try abfrage("SELECT COUNT(*) FROM artikel a WHERE \(nvBereich(ausgenommen: ausgenommen, nurIn: nurIn)) AND COALESCE(a.finished,0)=1 AND NOT (COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0) AND COALESCE(a.ende_angenommen,0)=1") { st in ang = Int(sqlite3_column_int64(st, 0)) }
        return (l, ang)
    }

    /// Verschiebt und protokolliert je Ordner; Rückgabe: Zahl verschobener Artikel
    func verschiebeNichtVerkaufte(ausgenommen: Set<Int64>, nurIn: [Int64]? = nil, ordnerNamen: [Int64: String]) throws -> Int {
        let v = try nichtVerkaufteVorschau(ausgenommen: ausgenommen, nurIn: nurIn).jeOrdner
        var n = 0
        try transaktion {
            n = try abfrage("UPDATE artikel AS a SET ordner_id=\(Datenbank.ordnerGeloescht), update_date=? WHERE \(nvBereich(ausgenommen: ausgenommen, nurIn: nurIn)) AND \(Datenbank.nichtVerkauftBedingung)", [.text(Datenbank.jetzt)])
        }
        ereignis("Verschieben", "Beendete, nicht verkaufte Artikel nach Gelöschte Objekte: \(n) Artikel (" + v.map { "\(ordnerNamen[$0.0] ?? String($0.0)) \($0.1)" }.joined(separator: ", ") + ")")
        return n
    }
}

/// Aufräumen und einsortieren (Wunsch Nutzer 22.11.2026): beendete, verkaufte Artikel mit Preisgruppe in den Ordner,
/// der so heißt wie ihre Preisgruppe (gleiche Regel wie "Artikel in den Ordner ihrer Preisgruppe verschieben", Preisgruppen.swift,
/// Access-Abfrage "Neu - Folder verschieben"). Verkauft wie das Statussymbol: Gebote oder verkaufte Menge; Ende von eBay bestätigt.
/// Ausgenommen wie beim Verschieben nach Gelöschte Objekte: Systemordner und Ordner mit Schloss samt Unterordnern.
extension Datenbank {
    static let verkauftBedingung = "COALESCE(a.finished,0)=1 AND (COALESCE(a.quant_sold,0)>0 OR COALESCE(a.bid_count,0)>0) AND COALESCE(a.ende_angenommen,0)=0"

    private func gruppenBereich(ausgenommen: Set<Int64>) -> String {
        let aus = [Datenbank.ordnerGeloescht, Datenbank.ordnerIgnorieren] + Array(ausgenommen)
        return "a.ordner_id NOT IN (\(aus.map(String.init).joined(separator: ","))) AND a.artikelgruppe_id IS NOT NULL AND \(Datenbank.verkauftBedingung)"
    }
    private static let zielOrdnerSQL = "(SELECT MIN(o.id) FROM ordner o WHERE o.name=g.name)"

    /// Vorschau: Artikel je Zielordner (nur wenn nicht schon dort) und Preisgruppen ohne gleichnamigen Ordner mit Artikelzahl
    func einsortierenVorschau(ausgenommen: Set<Int64>) throws -> (jeZiel: [(Int64, Int)], ohneOrdner: [(String, Int)]) {
        var ziel: [(Int64, Int)] = [], ohne: [(String, Int)] = []
        try abfrage("""
            SELECT \(Datenbank.zielOrdnerSQL) AS z, COUNT(*) FROM artikel a JOIN artikelgruppe g ON g.id=a.artikelgruppe_id
            WHERE \(gruppenBereich(ausgenommen: ausgenommen)) AND z IS NOT NULL AND a.ordner_id<>z GROUP BY z ORDER BY COUNT(*) DESC
            """) { st in ziel.append((sqlite3_column_int64(st, 0), Int(sqlite3_column_int64(st, 1)))) }
        try abfrage("""
            SELECT g.name, COUNT(*) FROM artikel a JOIN artikelgruppe g ON g.id=a.artikelgruppe_id
            WHERE \(gruppenBereich(ausgenommen: ausgenommen)) AND \(Datenbank.zielOrdnerSQL) IS NULL GROUP BY g.name ORDER BY g.name
            """) { st in ohne.append((Datenbank.text(st, 0) ?? "?", Int(sqlite3_column_int64(st, 1)))) }
        return (ziel, ohne)
    }

    /// Verschiebt in den Gruppenordner, protokolliert jeden Artikel im Änderungsprotokoll; Rückgabe: Zahl verschobener Artikel
    func verschiebeVerkaufteInGruppenordner(ausgenommen: Set<Int64>, ordnerNamen: [Int64: String]) throws -> Int {
        var faelle: [(String, Int64, Int64)] = []
        try abfrage("""
            SELECT a.article_no, a.ordner_id, \(Datenbank.zielOrdnerSQL) AS z FROM artikel a JOIN artikelgruppe g ON g.id=a.artikelgruppe_id
            WHERE \(gruppenBereich(ausgenommen: ausgenommen)) AND z IS NOT NULL AND a.ordner_id<>z
            """) { st in faelle.append((Datenbank.text(st, 0) ?? "", sqlite3_column_int64(st, 1), sqlite3_column_int64(st, 2))) }
        let jetzt = Datenbank.jetzt
        try transaktion {
            for (nr, von, nach) in faelle {
                try abfrage("UPDATE artikel SET ordner_id=?, update_date=? WHERE article_no=?", [.int(nach), .text(jetzt), .text(nr)])
                try abfrage("INSERT INTO aenderungsprotokoll VALUES (?,?,'ordner',?,?)", [.text(jetzt), .text(nr), .text(String(von)), .text(String(nach))])
            }
        }
        var je: [Int64: Int] = [:]; for f in faelle { je[f.2, default: 0] += 1 }
        ereignis("Verschieben", "Beendete, verkaufte Artikel mit Preisgruppe in den Ordner ihrer Preisgruppe: \(faelle.count) Artikel (" + je.sorted { $0.value > $1.value }.map { "\(ordnerNamen[$0.key] ?? String($0.key)) \($0.value)" }.joined(separator: ", ") + ")")
        return faelle.count
    }
}

extension AppZustand {
    /// Geschützte Ordner samt allen Unterordnern
    var aufraeumGeschuetzt: Set<Int64> {
        Set(ordner.filter(\.geschuetzt).flatMap { unterordner($0.id) })
    }
    /// Schutz durch einen Oberordner (für das Schloss im Ordnerbaum)
    func geerbterSchutz(_ o: Ordner) -> Bool { !o.geschuetzt && aufraeumGeschuetzt.contains(o.id) }

    func setzeAufraeumSchutz(_ id: Int64, _ an: Bool) {
        guard let db else { return }
        do { try db.setzeAufraeumSchutz(id, an); ordner = try db.ordner() } catch { fehler = error.localizedDescription }
    }

    /// Menü Datenbank: Vorschau je Ordner, Bestätigung, dann verschieben
    func nichtVerkaufteMenue() {
        guard let db, !laeuft else { return }
        do {
            let geschuetzt = aufraeumGeschuetzt
            let v = try db.nichtVerkaufteVorschau(ausgenommen: geschuetzt)
            let summe = v.jeOrdner.reduce(0) { $0 + $1.1 }
            let a = NSAlert()
            a.messageText = summe == 0 ? "Keine beendeten, nicht verkauften Artikel" : "\(summe) beendete, nicht verkaufte Artikel nach Gelöschte Objekte verschieben?"
            var t = v.jeOrdner.prefix(20).map { "\(ordnerNamen[$0.0] ?? String($0.0)): \($0.1)" }.joined(separator: "\n")
            if v.jeOrdner.count > 20 { t += "\n… und \(v.jeOrdner.count - 20) weitere Ordner" }
            let schutzNamen = ordner.filter(\.geschuetzt).map(\.name).sorted()
            t += "\n\nAusgenommen: Ordner mit \"Beim Aufräumen nicht anfassen\" samt Unterordnern (" + (schutzNamen.isEmpty ? "keiner eingestellt" : schutzNamen.joined(separator: ", ")) + "), Gelöschte Objekte, Ignorieren"
            if v.angenommen > 0 { t += ", sowie \(v.angenommen) Artikel mit nur angenommenem Ende (eBay liefert sie nicht mehr)" }
            t += "."
            if UserDefaults.standard.bool(forKey: AufraeumOptionen.schluesselBeenden) && AufraeumOptionen.laden().geloeschteLeeren {
                t += "\n\nAchtung: \"Ordner Gelöschte Objekte endgültig leeren\" ist beim Beenden eingeschaltet. Die Artikel werden beim nächsten Beenden endgültig gelöscht, mit ihrer Preis- und Mengenhistorie."
            }
            a.informativeText = t
            if summe == 0 { a.runModal(); return }
            a.addButton(withTitle: "Verschieben"); a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let n = try db.verschiebeNichtVerkaufte(ausgenommen: geschuetzt, ordnerNamen: ordnerNamen)
            auswahl = []; neuLaden()
            status = "\(n) beendete, nicht verkaufte Artikel nach Gelöschte Objekte verschoben"
        } catch { fehler = error.localizedDescription }
    }

    /// Aufräumen in zwei Schritten (Wunsch Nutzer 22.11.2026, Menü Abgleich und Symbol in der Symbolleiste):
    /// 1. beendete, nicht verkaufte Artikel nach Gelöschte Objekte (auch mit Preisgruppe),
    /// 2. beendete, verkaufte Artikel mit Preisgruppe in den Ordner ihrer Preisgruppe. Vorschau mit Zahlen, dann Bestätigung.
    func aufraeumenUndEinsortierenMenue() {
        guard let db, !laeuft else { return }
        do {
            let geschuetzt = aufraeumGeschuetzt
            let nv = try db.nichtVerkaufteVorschau(ausgenommen: geschuetzt)
            let es = try db.einsortierenVorschau(ausgenommen: geschuetzt)
            let n1 = nv.jeOrdner.reduce(0) { $0 + $1.1 }, n2 = es.jeZiel.reduce(0) { $0 + $1.1 }
            let a = NSAlert()
            a.messageText = n1 + n2 == 0 ? "Nichts aufzuräumen" : "Aufräumen: \(n1) nach Gelöschte Objekte, \(n2) in den Ordner ihrer Preisgruppe?"
            func liste(_ l: [(Int64, Int)]) -> String {
                var t = l.prefix(12).map { "  \(ordnerNamen[$0.0] ?? String($0.0)): \($0.1)" }.joined(separator: "\n")
                if l.count > 12 { t += "\n  … und \(l.count - 12) weitere Ordner" }
                return t
            }
            var t = "1. Beendete, nicht verkaufte Artikel nach Gelöschte Objekte: \(n1)" + (n1 > 0 ? " (aus)\n" + liste(nv.jeOrdner) : "")
            t += "\n\n2. Beendete, verkaufte Artikel mit Preisgruppe in den gleichnamigen Ordner: \(n2)" + (n2 > 0 ? " (nach)\n" + liste(es.jeZiel) : "")
            if !es.ohneOrdner.isEmpty {
                t += "\n\nBleiben liegen, weil es keinen Ordner mit dem Namen der Preisgruppe gibt: " + es.ohneOrdner.prefix(15).map { "\($0.0) (\($0.1))" }.joined(separator: ", ") + (es.ohneOrdner.count > 15 ? ", …" : "")
            }
            let schutzNamen = ordner.filter(\.geschuetzt).map(\.name).sorted()
            t += "\n\nAusgenommen: Ordner mit Schloss samt Unterordnern (" + (schutzNamen.isEmpty ? "keiner" : schutzNamen.joined(separator: ", ")) + "), Gelöschte Objekte, Ignorieren und Artikel mit nur angenommenem Ende."
            if UserDefaults.standard.bool(forKey: AufraeumOptionen.schluesselBeenden) && AufraeumOptionen.laden().geloeschteLeeren && n1 > 0 {
                t += "\n\nAchtung: \"Ordner Gelöschte Objekte endgültig leeren\" ist beim Beenden eingeschaltet. Die Artikel aus Schritt 1 werden beim nächsten Beenden endgültig gelöscht, mit ihrer Preis- und Mengenhistorie."
            }
            a.informativeText = t
            if n1 + n2 == 0 { a.runModal(); return }
            a.addButton(withTitle: "Aufräumen"); a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let m1 = n1 > 0 ? try db.verschiebeNichtVerkaufte(ausgenommen: geschuetzt, ordnerNamen: ordnerNamen) : 0
            let m2 = n2 > 0 ? try db.verschiebeVerkaufteInGruppenordner(ausgenommen: geschuetzt, ordnerNamen: ordnerNamen) : 0
            auswahl = []; neuLaden()
            status = "Aufgeräumt: \(m1) nach Gelöschte Objekte, \(m2) in den Ordner ihrer Preisgruppe"
        } catch { fehler = error.localizedDescription }
    }
}

/// Ordnereigenschaften (Muss-Funktion, erster Inhalt 20.11.2026)
struct OrdnerEigenschaftenDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) private var schliessen
    let ordner: Ordner
    @State private var schutz = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Eigenschaften: \(ordner.name)").font(.headline)
            Text("Artikel im Ordner: \(ordner.anzahl)").foregroundColor(.secondary)
            Toggle("Beim Aufräumen nicht anfassen", isOn: $schutz)
            Text("Gilt auch für alle Unterordner. Betrifft \"Beendete, nicht verkaufte Artikel nach Gelöschte Objekte\" (Menü Datenbank und Mehrere Aufgaben ausführen). Im Ordnerbaum steht dann ein Schloss.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if z.geerbterSchutz(ordner) {
                Text("Schon geschützt über einen Oberordner.").font(.caption).foregroundColor(.orange)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { z.setzeAufraeumSchutz(ordner.id, schutz); schliessen() }.keyboardShortcut(.defaultAction)
            }
        }
        .toggleStyle(.checkbox).padding(16).frame(width: 440)
        .onAppear { schutz = ordner.geschuetzt }
    }
}
