import SwiftUI

struct NotizAuftrag: Identifiable { let nummer: String; let titel: String; let text: String; var id: String { nummer } }

/// Notiz erfassen oder ändern (BayWotch Handbuch Kap. 7.13: bis 255 Zeichen). Aufruf per Doppelklick auf die Spalte
/// Notiz-Text der Artikelliste oder über den Stift in den Artikeldetails (Wunsch Nutzer 14.11.2026).
struct NotizDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let auftrag: NotizAuftrag
    @State private var text = ""
    @FocusState private var fokus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notiz").font(.headline)
            Text(auftrag.titel).font(.callout).foregroundColor(.secondary).lineLimit(2)
            Text("Artikel \(auftrag.nummer)").font(.caption).foregroundColor(.secondary)
            TextEditor(text: $text).font(.body).focused($fokus).frame(width: 460, height: 110)
                .eingabeFlaeche(fokus: fokus)
                .onChange(of: text) { _, neu in if neu.count > 255 { text = String(neu.prefix(255)) } }
            HStack {
                Text("\(text.count) von 255 Zeichen").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("Löschen") { z.speichereNotiz(auftrag.nummer, ""); dismiss() }.disabled(auftrag.text.isEmpty)
                    .help("Notiz entfernen")
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern") { z.speichereNotiz(auftrag.nummer, text); dismiss() }.keyboardShortcut("s", modifiers: .command)
            }
            Text("Speichern mit cmd-S. Jede Änderung steht mit altem Wert im Änderungsprotokoll der Datenbank.").font(.caption2).foregroundColor(.secondary)
        }
        .padding()
        .onAppear { text = auftrag.text; fokus = true }
    }
}
