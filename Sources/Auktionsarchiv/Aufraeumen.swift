import Foundation
import SwiftUI
import SQLite3

/// Aufräumen wie BayWotch "Bei Programmende" (Optionen Allgemein, Bild 025; alle fünf Punkte beim Nutzer an).
/// Ausführung von Hand (Menü Datenbank) oder automatisch beim Beenden, wenn in den Einstellungen eingeschaltet
/// (Standard im Prototyp: aus, Vorgabe "keine automatischen Löschungen" bis zur Freigabe durch den Nutzer).
///
/// Regeln aus dem Vergleich vorher/nachher der BayWotch-Datenbank vom 08.11.2026 (Projekt_Tracking.md):
/// - "Beendete Artikel aus Ignorieren": BayWotch löscht nach Ablaufdatum (Ende vorbei), nicht nach dem Feld finished.
///   Alle Artikel in Ignorieren haben finished = 0 (vorher 1.245, nachher 2.032), entfernt wurden genau die 3 mit
///   Ende vor dem Schließen; kleinstes Ende danach 17:34:53.
/// - Bilder: Von 87 entfernten Artikeln hatten 77 ein gespeichertes Bild, danach liegen davon nur noch 2 in pics.
///   BayWotch löscht also die Bilder der endgültig gelöschten Artikel mit.
/// Bilder im BayWotch-Ordner pics werden im Prototyp nie gelöscht (nur lesen); gelöscht wird nur im eigenen
/// Ordner pics_neu, und zwar in den Papierkorb.
struct AufraeumOptionen: Codable, Equatable {
    var beendeteIgnorierte = true       // abgelaufene Artikel aus "Ignorieren" löschen (mit Bild)
    var beschreibungenIgnorierte = true // Beschreibungen und Bilder aus "Ignorieren" löschen
    var geloeschteLeeren = true         // "Gelöschte Objekte" endgültig leeren (mit Bild)
    var komprimieren = true             // Datenbank bei Bedarf komprimieren
    var neuFlag = true                  // Neu-gespeichert-Flag löschen
    // Ergänzt 28.11.2026 (Wunsch Nutzer: möglichst wenig auf der SSD). Beide Vorgabe aus.
    var verwaisteBilder = false         // Bilder im eigenen Bilderordner ohne Artikel in der Datenbank in den Papierkorb
    var bilderGeloeschteIgnorieren = false // Bilder der Artikel in "Gelöschte Objekte" und "Ignorieren" in den Papierkorb, Artikel bleiben

    init() {}
    init(beendeteIgnorierte: Bool, beschreibungenIgnorierte: Bool, geloeschteLeeren: Bool, komprimieren: Bool, neuFlag: Bool,
         verwaisteBilder: Bool = false, bilderGeloeschteIgnorieren: Bool = false) {
        self.beendeteIgnorierte = beendeteIgnorierte; self.beschreibungenIgnorierte = beschreibungenIgnorierte
        self.geloeschteLeeren = geloeschteLeeren; self.komprimieren = komprimieren; self.neuFlag = neuFlag
        self.verwaisteBilder = verwaisteBilder; self.bilderGeloeschteIgnorieren = bilderGeloeschteIgnorieren
    }
    /// Gespeicherte Einstellungen älterer Fassungen haben die neuen Schlüssel nicht; fehlende Werte nehmen die Vorgabe,
    /// statt dass alle Einstellungen auf die Vorgabe zurückfallen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let v = AufraeumOptionen()
        beendeteIgnorierte = try c.decodeIfPresent(Bool.self, forKey: .beendeteIgnorierte) ?? v.beendeteIgnorierte
        beschreibungenIgnorierte = try c.decodeIfPresent(Bool.self, forKey: .beschreibungenIgnorierte) ?? v.beschreibungenIgnorierte
        geloeschteLeeren = try c.decodeIfPresent(Bool.self, forKey: .geloeschteLeeren) ?? v.geloeschteLeeren
        komprimieren = try c.decodeIfPresent(Bool.self, forKey: .komprimieren) ?? v.komprimieren
        neuFlag = try c.decodeIfPresent(Bool.self, forKey: .neuFlag) ?? v.neuFlag
        verwaisteBilder = try c.decodeIfPresent(Bool.self, forKey: .verwaisteBilder) ?? v.verwaisteBilder
        bilderGeloeschteIgnorieren = try c.decodeIfPresent(Bool.self, forKey: .bilderGeloeschteIgnorieren) ?? v.bilderGeloeschteIgnorieren
    }

    static let schluessel = "aufraeumen.optionen"
    static let schluesselBeenden = "aufraeumen.beimBeenden"

    static func laden() -> AufraeumOptionen {
        guard let d = UserDefaults.standard.data(forKey: schluessel),
              let o = try? JSONDecoder().decode(AufraeumOptionen.self, from: d) else { return AufraeumOptionen() }
        return o
    }
    func speichern() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.schluessel) } }
}

struct AufraeumZahlen { var beendeteIgnorierte = 0, beschreibungenIgnorierte = 0, geloeschte = 0, neuFlag = 0, bilderIgnorieren = 0 }

extension Datenbank {
    static func jetztText() -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
    /// Abgelaufen = beendet oder Ende vorbei (Zeiten stehen als Berliner Ortszeit in der Datenbank).
    static func abgelaufenIgnoriert(_ jetzt: String) -> String {
        "ordner_id=\(Datenbank.ordnerIgnorieren) AND (finished=1 OR (ends IS NOT NULL AND ends<>'' AND ends<'\(jetzt)'))"
    }

    func aufraeumZahlen() throws -> AufraeumZahlen {
        var z = AufraeumZahlen()
        let jetzt = Datenbank.jetztText()
        try abfrage("""
            SELECT SUM(\(Datenbank.abgelaufenIgnoriert(jetzt))),
                   SUM(ordner_id=\(Datenbank.ordnerIgnorieren) AND length(article_desc)>0),
                   SUM(ordner_id=\(Datenbank.ordnerGeloescht)), SUM(newly_saved=1),
                   SUM(ordner_id=\(Datenbank.ordnerIgnorieren)) FROM artikel
            """) { st in
            z.beendeteIgnorierte = Int(Datenbank.zahl(st, 0) ?? 0); z.beschreibungenIgnorierte = Int(Datenbank.zahl(st, 1) ?? 0)
            z.geloeschte = Int(Datenbank.zahl(st, 2) ?? 0); z.neuFlag = Int(Datenbank.zahl(st, 3) ?? 0)
            z.bilderIgnorieren = Int(Datenbank.zahl(st, 4) ?? 0)
        }
        return z
    }

    /// Artikelnummern, deren Bilder beim Aufräumen wegfallen.
    func aufraeumBildNummern(_ o: AufraeumOptionen, jetzt: String) throws -> [String] {
        var teile: [String] = []
        if o.beendeteIgnorierte || o.beschreibungenIgnorierte {
            teile.append(o.beschreibungenIgnorierte ? "ordner_id=\(Datenbank.ordnerIgnorieren)" : Datenbank.abgelaufenIgnoriert(jetzt))
        }
        if o.geloeschteLeeren { teile.append("ordner_id=\(Datenbank.ordnerGeloescht)") }
        if o.bilderGeloeschteIgnorieren { teile.append("ordner_id IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren))") }
        guard !teile.isEmpty else { return [] }
        var n: [String] = []
        try abfrage("SELECT article_no FROM artikel WHERE " + teile.map { "(\($0))" }.joined(separator: " OR ")) { st in
            if let c = sqlite3_column_text(st, 0) { n.append(String(cString: c)) }
        }
        return n
    }

    /// Löscht Artikel samt Mengenzeilen und Transaktionen (BayWotch entfernt beim Aufräumen auch die tblQuantity-Zeilen:
    /// 84 Zeilen der 87 entfernten Artikel in der Aufnahme vom 08.11.2026).
    private func loescheArtikelEndgueltig(_ bedingung: String) throws -> Int {
        let sub = "SELECT article_no FROM artikel WHERE \(bedingung)"
        try abfrage("DELETE FROM menge WHERE article_no IN (\(sub))")
        try abfrage("DELETE FROM transaktion WHERE article_no IN (\(sub))")
        try abfrage("DELETE FROM preis_menge_historie WHERE article_no IN (\(sub))")   // 15.11.2026, PreisMengenHistorie.swift
        try abfrage("DELETE FROM artikel_extra WHERE article_no IN (\(sub))")          // Korrektur 15.11.2026 (Prüfbericht Codex, Befund F)
        try abfrage("DELETE FROM bild WHERE article_no IN (\(sub))")
        return try abfrage("DELETE FROM artikel WHERE \(bedingung)")
    }

    /// Komprimieren "bei Bedarf": wenn mindestens 10 % der Datenbankseiten frei sind.
    func komprimierenNoetig() -> Bool {
        var frei: Int64 = 0, gesamt: Int64 = 0
        _ = try? abfrage("PRAGMA freelist_count") { st in frei = Datenbank.zahl(st, 0) ?? 0 }
        _ = try? abfrage("PRAGMA page_count") { st in gesamt = Datenbank.zahl(st, 0) ?? 0 }
        return gesamt > 0 && frei * 10 >= gesamt
    }

    func aufraeumen(_ o: AufraeumOptionen, jetzt: String) throws -> [String] {
        var teile: [String] = []
        try transaktion {
            if o.beendeteIgnorierte {
                let n = try loescheArtikelEndgueltig(Datenbank.abgelaufenIgnoriert(jetzt))
                teile.append("\(n) abgelaufene ignorierte gelöscht")
            }
            if o.beschreibungenIgnorierte {
                // Nur die HTML-Beschreibung: In der BayWotch-Datenbank haben alle 1.304 Artikel in "Ignorieren" desc_textonly, aber keine article_desc.
                let n = try abfrage("UPDATE artikel SET article_desc=NULL, pic_saved=0 WHERE ordner_id=\(Datenbank.ordnerIgnorieren) AND (length(article_desc)>0 OR pic_saved=1)")
                teile.append("\(n) Beschreibungen bzw. Bilder in Ignorieren entfernt")
            }
            if o.bilderGeloeschteIgnorieren {
                // Vor dem Leeren: Artikel bleiben, nur das Bild entfällt (Datei geht in AppZustand.aufraeumen in den Papierkorb).
                let n = try abfrage("UPDATE artikel SET pic_saved=0 WHERE ordner_id IN (\(Datenbank.ordnerGeloescht),\(Datenbank.ordnerIgnorieren)) AND pic_saved=1")
                teile.append("\(n) Artikel in Gelöschte Objekte und Ignorieren ohne Bild")
            }
            if o.geloeschteLeeren {
                let n = try loescheArtikelEndgueltig("ordner_id=\(Datenbank.ordnerGeloescht)")
                teile.append("\(n) Artikel aus Gelöschte Objekte endgültig gelöscht")
            }
            // Korrektur 15.11.2026: Reste abhängiger Tabellen ohne Artikel immer entfernen (nicht menge und transaktion: dort stehen
            // schon in BayWotch Zeilen ohne Artikel, die unverändert übernommen wurden; aenderungsprotokoll bleibt als Protokoll).
            let rest = try abfrage("DELETE FROM artikel_extra WHERE article_no NOT IN (SELECT article_no FROM artikel)")
                + abfrage("DELETE FROM preis_menge_historie WHERE quelle<>'BayWotch' AND article_no NOT IN (SELECT article_no FROM artikel)")
            if rest > 0 { teile.append("\(rest) Zusatzzeilen ohne Artikel entfernt") }
            if o.neuFlag {
                let n = try abfrage("UPDATE artikel SET newly_saved=0 WHERE newly_saved=1")
                teile.append("\(n) Neu-gespeichert-Flags gelöscht")
            }
        }
        if o.komprimieren {
            if komprimierenNoetig() { try abfrage("VACUUM"); teile.append("Datenbank komprimiert") }
            else { teile.append("Komprimieren nicht nötig") }
        }
        return teile
    }

    /// Alle Artikelnummern der Datenbank (für die Suche nach verwaisten Bildern).
    func alleArtikelnummern() throws -> Set<String> {
        var s = Set<String>()
        try abfrage("SELECT article_no FROM artikel") { st in if let c = sqlite3_column_text(st, 0) { s.insert(String(cString: c)) } }
        return s
    }
}

struct AufraeumDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    @State private var o = AufraeumOptionen.laden()
    @State private var zahlen = AufraeumZahlen()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Aufräumen wie BayWotch beim Programmende").font(.headline)
            Text("Löscht endgültig aus der Datenbank. Bilder nur im eigenen Bilderordner von LotScout (in den Papierkorb); der BayWotch-Ordner pics bleibt unverändert.").font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Abgelaufene Artikel aus \"Ignorieren\" löschen (\(zahlen.beendeteIgnorierte))", isOn: $o.beendeteIgnorierte)
            Toggle("Artikelbeschreibungen u. Bilder aus \"Ignorieren\" löschen (\(zahlen.beschreibungenIgnorierte) Beschreibungen)", isOn: $o.beschreibungenIgnorierte)
            Toggle("Ordner \"Gelöschte Objekte\" endgültig leeren (\(zahlen.geloeschte))", isOn: $o.geloeschteLeeren)
            Toggle("Datenbank bei Bedarf automatisch komprimieren", isOn: $o.komprimieren)
            Toggle("\"Neu gespeichert\"-Flag löschen (\(zahlen.neuFlag))", isOn: $o.neuFlag)
            Toggle("Verwaiste Bilder löschen (Bilder ohne Artikel in der Datenbank)", isOn: $o.verwaisteBilder)
            Toggle("Bilder der Artikel in \"Gelöschte Objekte\" und \"Ignorieren\" löschen (Artikel bleiben)", isOn: $o.bilderGeloeschteIgnorieren)
            HStack { Spacer(); Button("Abbrechen") { dismiss() }
                Button("Endgültig aufräumen", role: .destructive) { z.aufraeumen(o); dismiss() } }
        }.toggleStyle(.checkbox).padding().frame(width: 500)
        .onAppear { zahlen = (try? z.db?.aufraeumZahlen()) ?? AufraeumZahlen() }
    }
}

/// Einstellungen (Menü Auktionsarchiv > Einstellungen, cmd-Komma), Aufbau wie BayWotch Optionen > Allgemein (Bild 025).
struct EinstellungenAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @AppStorage(AufraeumOptionen.schluesselBeenden) private var beimBeenden = false
    @State private var o = AufraeumOptionen.laden()
    @AppStorage("start.modus") private var startModus = 0
    @AppStorage("start.ordner") private var startOrdner = 0
    @AppStorage("kategorien.pruefen") private var kategorienPruefen = true
    @AppStorage("neueArtikel.nurNeue") private var nurNeue = false
    @AppStorage(AppZustand.schluesselTaeglich) private var taeglich = false
    @State private var letztePruefung: Double = (UserDefaults.standard.object(forKey: "kategorien.letztePruefung") as? Date)?.timeIntervalSinceReferenceDate ?? 0
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Bei Programmende").font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Beim Beenden automatisch aufräumen (Punkte darunter)", isOn: $beimBeenden)
                Group {
                    Toggle("Beendete Artikel aus Ordner \"Ignorieren\" löschen", isOn: $o.beendeteIgnorierte)
                    Toggle("Artikelbeschreibungen u. Bilder aus Ordner \"Ignorieren\" löschen", isOn: $o.beschreibungenIgnorierte)
                    Toggle("Ordner \"Gelöschte Objekte\" endgültig leeren", isOn: $o.geloeschteLeeren)
                    Toggle("Datenbank bei Bedarf automatisch komprimieren", isOn: $o.komprimieren)
                    Toggle("\"Neu gespeichert\"-Flag löschen", isOn: $o.neuFlag)
                    Toggle("Verwaiste Bilder löschen (Bilder ohne Artikel in der Datenbank)", isOn: $o.verwaisteBilder)
                    Toggle("Bilder der Artikel in \"Gelöschte Objekte\" und \"Ignorieren\" löschen (Artikel bleiben)", isOn: $o.bilderGeloeschteIgnorieren)
                }.padding(.leading, 18).disabled(!beimBeenden)
                Text("Bilder werden nur im eigenen Bilderordner von LotScout gelöscht (Papierkorb). Der BayWotch-Ordner pics bleibt unverändert.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider().padding(.vertical, 4)
            Text("Beim Start").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text("Ordner öffnen")
                    Picker("Ordner öffnen", selection: $startModus) {
                        Text("keinen Ordner").tag(0); Text("zuletzt geöffneten Ordner").tag(1); Text("festen Ordner").tag(2)
                    }.labelsHidden().frame(width: 320)
                }
                GridRow {
                    Text("Fester Ordner")
                    Picker("Fester Ordner", selection: $startOrdner) {
                        Text("bitte wählen").tag(0)
                        ForEach(z.ordnerBaum, id: \.0.id) { (o, t) in Text(String(repeating: "   ", count: t) + o.name).tag(Int(o.id)) }
                    }.labelsHidden().frame(width: 320).disabled(startModus != 2)
                }
            }
            Divider().padding(.vertical, 4)
            Text("Abgleich").font(.headline)
            Group {
                Toggle("Beim Öffnen eines Ordners automatisch abgleichen", isOn: $z.automatischerAbgleich)
                // BayWotch Optionen Kap. 12.5.2
                Toggle("Bei \"Neue Artikel hinzufügen\" nur neu eingestellte Artikel einlesen", isOn: $nurNeue)
                    .help("Nur Angebote, die seit dem letzten Hinzufügen in diesem Ordner begonnen haben (eBay-Filter itemStartDate). Gilt nicht für die reine Verkäufersuche.")
                Toggle("Einmal täglich beim Start alle laufenden Artikel abgleichen", isOn: $taeglich)
                    .help("Für die Preis- und Mengenhistorie: beim ersten Start eines Tages alle laufenden Artikel aller Ordner (ohne Gelöschte Objekte und Ignorieren), ohne Rückfrage. Jeder Artikel ist ein eBay-Abruf; Stop hält an.")
                Text("Zuletzt: " + (UserDefaults.standard.string(forKey: AppZustand.schluesselTaeglichZuletzt) ?? "noch nie")).font(.caption).foregroundColor(.secondary).padding(.leading, 18)
            }
            Divider().padding(.vertical, 4)
            Text("Speicherorte").font(.headline)
            SpeicherorteAnsicht().environmentObject(z)
            Divider().padding(.vertical, 4)
            Text("Sicherungen aufbewahren").font(.headline)
            SicherungsAufbewahrungAnsicht()
            Divider().padding(.vertical, 4)
            Text("eBay-Zugang").font(.headline)
            EbayZugangAnsicht().environmentObject(z)
            Divider().padding(.vertical, 4)
            Text("Kategorien").font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Kategoriebaum wöchentlich auf Änderungen bei eBay prüfen", isOn: $kategorienPruefen)
                    .help("Beim Start höchstens einmal pro Woche: ein eBay-Abruf; nur bei neuer Version wird der Baum geladen und die Suchmasken werden geprüft")
                HStack {
                    Text("Letzte Prüfung: " + (letztePruefung > 0 ? StatZeit.zeit.string(from: Date(timeIntervalSinceReferenceDate: letztePruefung)) : "noch nie"))
                    Spacer()
                    Button("Jetzt prüfen") { Task { await z.pruefeKategorien(erzwingen: true); letztePruefung = (UserDefaults.standard.object(forKey: "kategorien.letztePruefung") as? Date)?.timeIntervalSinceReferenceDate ?? 0 } }
                }
                if !z.kategorieStatus.isEmpty { Text(z.kategorieStatus).font(.caption).foregroundColor(.secondary) }
            }
        }
        .toggleStyle(.checkbox).padding(20).frame(width: 600, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .onChange(of: o) { neu in neu.speichern() }
    }
}

/// Führt das Aufräumen beim Beenden aus, wenn in den Einstellungen eingeschaltet.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var zustand: AppZustand?
    /// Beenden während eines laufenden Vorgangs (z. B. Gesamtsicherung, Abgleich): erst nachfragen (22.11.2026, Gesamtsicherung
    /// wurde um 22:15 durch Beenden abgebrochen).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let z = zustand, z.laeuft, !AppZustand.neustartOhneAufraeumen else { return .terminateNow }
        let a = NSAlert(); a.alertStyle = .warning
        // Wunsch Nutzer 22.11.2026: Läuft eine Sicherung, muss beim Schließen ein deutlicher Hinweis kommen, dass jetzt nicht beendet werden kann.
        let sicherung = z.status.hasPrefix("Gesamtsicherung") || z.status.hasPrefix("Datenbank wird gesichert")
        if sicherung {
            a.messageText = "Die Sicherung läuft noch. Bitte jetzt nicht beenden."
            a.informativeText = "Wenn Sie LotScout jetzt schließen, wird der Sicherungslauf abgebrochen und die Sicherung bleibt unvollständig (sie kann dann nicht wiederhergestellt werden). LotScout meldet, wenn die Sicherung fertig ist.\n\nStand: \(z.status)"
        } else {
            a.messageText = "Ein Vorgang läuft noch"
            a.informativeText = "LotScout arbeitet noch (z. B. Abgleich). Beim Beenden wird der Vorgang abgebrochen.\n\nStand: \(z.status)"
        }
        a.addButton(withTitle: "Weiterlaufen lassen"); a.addButton(withTitle: sicherung ? "Trotzdem beenden (Sicherung geht verloren)" : "Trotzdem beenden")
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        guard UserDefaults.standard.bool(forKey: AufraeumOptionen.schluesselBeenden), !AppZustand.neustartOhneAufraeumen else { return }
        zustand?.aufraeumen(AufraeumOptionen.laden(), beimBeenden: true)
    }
}
