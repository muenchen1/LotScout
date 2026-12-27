import SwiftUI
import UniformTypeIdentifiers

// Ordner im Ordnerbaum mit der Maus verschieben (Wunsch Nutzer 27.12.2026). Auf einen Ordner ziehen = Unterordner davon,
// auf die Kopfzeile "Ordner" ziehen = oberste Ebene. Im selben Ordner ist der Baum immer nach Namen sortiert, eine Reihenfolge gibt es nicht.

/// Gerade gezogener Ordner. Das Ende eines abgebrochenen Ziehens meldet SwiftUI nicht; deshalb entscheidet beim Loslassen
/// zusätzlich der mitgeführte Text (Kennung mit Nummer), und das Ziehen von Artikeln setzt den Wert zurück.
@MainActor enum OrdnerZiehen {
    static var id: Int64?
    static func text(_ id: Int64) -> String { "lotscout-ordner:\(id)" }
    static func beginne(_ o: Ordner) -> NSItemProvider {
        ArtikelZiehen.nummern = []; id = o.id
        return NSItemProvider(object: text(o.id) as NSString)
    }
}

extension AppZustand {
    /// Darf der Ordner dorthin? ziel nil = oberste Ebene
    func ordnerZielErlaubt(_ id: Int64, nach ziel: Int64?) -> Bool {
        guard let o = ordner.first(where: { $0.id == id }), !o.istSystem else { return false }
        let oben = o.ueberordnerId.flatMap { p in p != 0 && p != o.id && ordner.contains { $0.id == p } ? p : nil }
        if oben == ziel { return false }   // liegt schon dort
        guard let ziel else { return true }
        guard let zo = ordner.first(where: { $0.id == ziel }), !zo.istSystem else { return false }
        return !unterordner(id).contains(ziel)
    }
    @discardableResult func ordnerAblegen(_ id: Int64, auf ziel: Int64?) -> Bool {
        guard ordnerZielErlaubt(id, nach: ziel), let o = ordner.first(where: { $0.id == id }) else { return false }
        let von = o.ueberordnerId.flatMap { ordnerNamen[$0] } ?? "oberste Ebene"
        let vorher = fehler
        verschiebeOrdner(id, nach: ziel)
        guard fehler == vorher else { return false }
        status = "Ordner \"\(o.name)\" verschoben von \(von) nach \(ziel.flatMap { ordnerNamen[$0] } ?? "oberste Ebene")"
        return true
    }
}

/// Ablegen auf einer Ordnerzeile (Artikel oder Ordner) oder auf der Kopfzeile (nur Ordner; ziel nil)
struct OrdnerAblage: DropDelegate {
    let z: AppZustand
    let ziel: Int64?
    @Binding var darueber: Bool

    private var passt: Bool {
        if let id = OrdnerZiehen.id { return z.ordnerZielErlaubt(id, nach: ziel) }
        return ziel != nil && !ArtikelZiehen.nummern.isEmpty
    }
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) {
        darueber = passt
        // Zugeklappten Ordner nach kurzem Halten aufklappen, damit auch Unterordner als Ziel erreichbar sind
        guard let ziel, !(z.kinder[ziel] ?? []).isEmpty, !z.aufgeklappt.contains(ziel) else { return }
        AufklappWarter.starte(ziel) { z.setzeAufgeklappt(ziel, true) }
    }
    func dropExited(info: DropInfo) { darueber = false; AufklappWarter.stoppe(ziel) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: passt ? .move : .forbidden) }
    func performDrop(info: DropInfo) -> Bool {
        darueber = false; AufklappWarter.stoppe(ziel)
        guard passt else { OrdnerZiehen.id = nil; return false }
        guard let id = OrdnerZiehen.id else { return ziel.map { z.ablegen(auf: $0) } ?? false }
        OrdnerZiehen.id = nil
        guard let p = info.itemProviders(for: [.plainText]).first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
            let t = s as? String
            DispatchQueue.main.async { if t == OrdnerZiehen.text(id) { z.ordnerAblegen(id, auf: ziel) } }
        }
        return true
    }
}

@MainActor enum AufklappWarter {
    private static var aktuell: Int64?
    static func starte(_ id: Int64, _ tue: @escaping @MainActor () -> Void) {
        aktuell = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if aktuell == id { aktuell = nil; tue() } }
    }
    static func stoppe(_ id: Int64?) { if aktuell == id { aktuell = nil } }
}

/// Ziehen nur für eigene Ordner, nicht für Gelöschte Objekte und Ignorieren
struct OrdnerZiehbar: ViewModifier {
    let o: Ordner
    func body(content: Content) -> some View {
        if o.istSystem { content }
        else {
            content.onDrag { OrdnerZiehen.beginne(o) } preview: {
                Label(o.name, systemImage: "folder").padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
            }
        }
    }
}

/// Kopfzeile über dem Baum; nimmt Ordner für die oberste Ebene an
struct OrdnerKopf: View {
    @EnvironmentObject var z: AppZustand
    @State private var darueber = false
    var body: some View {
        HStack { Text(darueber ? "Auf oberste Ebene verschieben" : "Ordner").font(.caption).bold(); Spacer()
            Button { z.ordnerDialog = .neu(z.gewaehlterOrdner) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(.borderless).help(z.neuerOrdnerHinweis)
        }.padding(.horizontal, 8).padding(.vertical, 4)
        .background(darueber ? Color.accentColor.opacity(0.35) : Color.clear)
        .contentShape(Rectangle())
        .help("Ordner lassen sich mit der Maus auf einen anderen Ordner ziehen; hier loslassen: oberste Ebene")
        .onDrop(of: [UTType.plainText], delegate: OrdnerAblage(z: z, ziel: nil, darueber: $darueber))
    }
}
