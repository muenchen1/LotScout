import SwiftUI
import AppKit

/// Einheitliches Aussehen aller Eingabefelder in der ganzen App (Wunsch Nutzer 14.11.2026).
/// Vorbild sind die einzeiligen Textfelder der eBay Suche (Systemstandard). Gemessen im Fenster (dunkles Erscheinungsbild):
/// Hintergrund 43/48/46, Feld innen 54/59/57 (weiß mit etwa 5 % Deckkraft), Rand oben 70, Rand unten 98 (Rand liegt über der Fläche: weiß 8 % oben, 22 % unten).
/// Mehrzeilige Felder (TextEditor) bekommen dieselbe Fläche und denselben Rand über .eingabeFlaeche().
enum Gestaltung {
    private static func dunkel(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    static let feldFlaeche = Color(nsColor: NSColor(name: nil) { a in dunkel(a) ? NSColor(white: 1, alpha: 0.052) : NSColor.textBackgroundColor })
    static let randOben = Color(nsColor: NSColor(name: nil) { a in dunkel(a) ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.22) })
    static let randUnten = Color(nsColor: NSColor(name: nil) { a in dunkel(a) ? NSColor(white: 1, alpha: 0.22) : NSColor(white: 0, alpha: 0.14) })
}

struct EingabeFlaeche: ViewModifier {
    var fokus: Bool
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 1).padding(.vertical, 2)
            .background(Gestaltung.feldFlaeche)
            .overlay(Rectangle().strokeBorder(LinearGradient(colors: [Gestaltung.randOben, Gestaltung.randUnten], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor.opacity(fokus ? 0.6 : 0), lineWidth: 3).padding(-2))
    }
}

extension View {
    /// Mehrzeiliges Eingabefeld im Aussehen der einzeiligen Textfelder. fokus: Fokusring wie bei den Systemfeldern.
    func eingabeFlaeche(fokus: Bool = false) -> some View { modifier(EingabeFlaeche(fokus: fokus)) }
}
