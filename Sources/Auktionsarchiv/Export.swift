import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Export der Artikelliste als CSV mit Feldauswahl (22.11.2026, Entscheidung Nutzer "Export und Transaktionen bauen";
/// BayWotch Menü Extras > Export, Bild 021). Felder sind die Spalten der Artikelliste (ArtikelListe.spalten), Werte wie angezeigt.
/// Format für Excel (deutsch): Trennzeichen Semikolon, UTF-8 mit BOM, Zeilenende CRLF, Felder mit ; " oder Zeilenumbruch in Anführungszeichen.
enum CSVExport {
    /// Spalten, die in der Liste nur Symbole zeigen: Daten und Merker entfallen; Status und Bild bekommen Text
    static let ohne: Set<String> = ["daten", "merker"]
    static func felder(_ spalten: [Spalte]) -> [Spalte] { spalten.filter { !ohne.contains($0.id) } }
    static let vorgabe = ["nummer", "titel", "status", "w", "sofort", "preis", "versand", "gesamt", "gebote", "ende", "verkaeufer", "ordner", "gruppe", "gpreis", "ersparnis", "notiz"]

    static func statusText(_ a: Zeile) -> String {
        if a.beendet { return a.verkauft ? "beendet, verkauft" : "beendet, nicht verkauft" }
        if let d = ArtikelTabelle.lesen.date(from: a.ende), d < Date() { return "Ende vorbei, nicht abgeglichen" }
        return "läuft"
    }
    static func wert(_ s: Spalte, _ a: Zeile, nummerAlsText: Bool) -> String {
        switch s.id {
        case "status": return statusText(a)
        case "bild": return a.bildURL ?? ""
        case "nummer": return nummerAlsText ? "=\"\(a.nummer)\"" : a.nummer
        // Korrektur 22.11.2026 (Probe des Nutzers in Excel): Versand ohne Symbole, damit Excel eine Zahl erkennt (vorher "📦 0,00")
        case "versand":
            if a.x.versandCode == -3 { return "nur Abholung" }
            return s.text(a).replacingOccurrences(of: "📦 ", with: "")
        default: return s.text(a)
        }
    }
    static func feld(_ t: String) -> String {
        let t = t.replacingOccurrences(of: "\r\n", with: "\n")
        if t.contains(";") || t.contains("\"") || t.contains("\n") || t.contains("\r") { return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return t
    }
    /// CSV-Text ohne BOM (BOM setzt schreiben). Der Wert ="…" für die Artikelnummer wird nicht noch einmal maskiert.
    static func text(_ zeilen: [Zeile], _ spalten: [Spalte], nummerAlsText: Bool) -> String {
        var l = [spalten.map { feld($0.titel) }.joined(separator: ";")]
        for a in zeilen {
            l.append(spalten.map { s in
                let w = wert(s, a, nummerAlsText: nummerAlsText)
                return (s.id == "nummer" && nummerAlsText) ? w : feld(w)
            }.joined(separator: ";"))
        }
        return l.joined(separator: "\r\n") + "\r\n"
    }
    static func schreiben(_ text: String, nach url: URL) throws {
        var d = Data([0xEF, 0xBB, 0xBF]); d.append(Data(text.utf8))
        try d.write(to: url, options: .atomic)
    }
}

struct ExportAuftrag: Identifiable { let id = UUID() }

extension AppZustand {
    func exportOeffnen() { exportAuftrag = ExportAuftrag() }
}

struct ExportDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    @State private var nurMarkierte = false
    @State private var gewaehlt: Set<String> = []
    @AppStorage("export.nummerAlsText") private var nummerAlsText = true
    @State private var meldung = ""

    var felder: [Spalte] { CSVExport.felder(ArtikelListe.spalten(waehrungen: z.waehrungen)) }
    var zeilen: [Zeile] {
        let l = z.aktuelleListe
        return nurMarkierte ? l.filter { z.auswahl.contains($0.nummer) } : l
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Artikel exportieren (CSV)").font(.headline)
            Picker("Artikel", selection: $nurMarkierte) {
                Text("Alle \(z.aktuelleListe.count) Artikel der Liste (\(z.modus.rawValue))").tag(false)
                Text("Nur die \(z.auswahl.count) markierten Artikel").tag(true)
            }.pickerStyle(.radioGroup).disabled(z.auswahl.isEmpty)
            HStack {
                Text("Felder (\(gewaehlt.count) von \(felder.count))").font(.subheadline)
                Spacer()
                Button("Alle") { gewaehlt = Set(felder.map(\.id)) }
                Button("Keine") { gewaehlt = [] }
                Button("Vorgabe") { gewaehlt = Set(CSVExport.vorgabe) }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 4) {
                    ForEach(felder, id: \.id) { s in
                        Toggle(s.titel, isOn: Binding(get: { gewaehlt.contains(s.id) }, set: { if $0 { gewaehlt.insert(s.id) } else { gewaehlt.remove(s.id) } }))
                    }
                }
            }.frame(height: 260)
            Toggle("Artikelnummer als Text (Excel zeigt sonst 1,60665E+11)", isOn: $nummerAlsText)
            Text("Reihenfolge der Felder wie in der Artikelliste. Format: Semikolon getrennt, UTF-8, direkt mit Excel zu öffnen.")
                .font(.caption).foregroundColor(.secondary)
            if !meldung.isEmpty { Text(meldung).font(.caption).foregroundColor(.red) }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                Button("Exportieren …") { exportieren() }.keyboardShortcut(.defaultAction).disabled(gewaehlt.isEmpty || zeilen.isEmpty)
            }
        }
        .toggleStyle(.checkbox).padding(16).frame(width: 640)
        .onAppear {
            let gespeichert = UserDefaults.standard.stringArray(forKey: "export.felder") ?? CSVExport.vorgabe
            gewaehlt = Set(gespeichert).intersection(Set(felder.map(\.id)))
            nurMarkierte = z.auswahl.count > 1
        }
    }
    func exportieren() {
        let spalten = felder.filter { gewaehlt.contains($0.id) }
        UserDefaults.standard.set(spalten.map(\.id), forKey: "export.felder")
        let p = NSSavePanel(); p.allowedContentTypes = [.commaSeparatedText]; p.canCreateDirectories = true
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd_HHmm"
        let name = (z.aktuellerOrdner?.name ?? "LotScout").replacingOccurrences(of: "/", with: "-")
        p.nameFieldStringValue = "LotScout_\(name)_\(df.string(from: Date())).csv"
        p.directoryURL = URL(fileURLWithPath: Pfade.home + "/Documents")
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            let liste = zeilen
            try CSVExport.schreiben(CSVExport.text(liste, spalten, nummerAlsText: nummerAlsText), nach: url)
            z.db?.ereignis("Info", "Export: \(liste.count) Artikel, \(spalten.count) Felder nach \(url.path)")
            z.status = "Export fertig: \(liste.count) Artikel nach \(url.lastPathComponent)"
            dismiss()
        } catch { meldung = "Export fehlgeschlagen: \(error.localizedDescription)" }
    }
}
