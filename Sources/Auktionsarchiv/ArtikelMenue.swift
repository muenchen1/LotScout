import AppKit

// Menü bei Rechtsklick auf einen Artikel (Wunsch Nutzer 27.12.2026, Vorbild BayWotch-Menü "Artikelliste").
// Es ruft nur vorhandene Funktionen auf. Aktionen gelten für alle markierten Artikel; was nur bei einem Artikel geht, ist sonst grau.
// Rechtsklick auf einen nicht markierten Artikel markiert zuerst diesen (wie BayWotch und Finder).

/// Menüeintrag mit Aktion als Funktion
@MainActor final class AktionsEintrag: NSMenuItem {
    private let tue: @MainActor () -> Void
    init(_ titel: String, _ symbol: String? = nil, an: Bool = true, _ tue: @escaping @MainActor () -> Void) {
        self.tue = tue
        super.init(title: titel, action: #selector(ausfuehren), keyEquivalent: "")
        target = self; isEnabled = an
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError("nicht benutzt") }
    @objc func ausfuehren() { tue() }
}

@MainActor enum ArtikelMenue {
    static func menue(_ z: AppZustand, angeklickt nr: String) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        let markiert = z.aktuelleListe.filter { z.auswahl.contains($0.nummer) }
        let gespeichert = markiert.filter { !$0.ungespeichert }
        let einer = markiert.count == 1, treffer = z.modus == .treffer, hatGespeicherte = !gespeichert.isEmpty
        let frei = !z.laeuft || z.abgleichAutomatisch
        func e(_ titel: String, _ symbol: String?, an: Bool = true, _ f: @escaping @MainActor () -> Void) { m.addItem(AktionsEintrag(titel, symbol, an: an, f)) }

        if markiert.count > 1 {
            let k = NSMenuItem(title: "\(markiert.count) Artikel markiert", action: nil, keyEquivalent: ""); k.isEnabled = false
            m.addItem(k); m.addItem(.separator())
        }
        // Suchtreffer: Speichern zuerst
        if treffer {
            let ziel = z.gewaehlterOrdner.flatMap { z.ordnerNamen[$0] }
            e(ziel.map { "Speichern in \"\($0)\"" } ?? "Speichern (links Ordner wählen)", "square.and.arrow.down",
              an: z.gewaehlterOrdner != nil && markiert.contains(where: \.ungespeichert)) { if let o = z.gewaehlterOrdner { z.speichereAuswahl(nach: o) } }
            e("Alle speichern", "square.and.arrow.down.on.square", an: z.gewaehlterOrdner != nil && z.treffer.contains(where: \.ungespeichert)) { z.speichereAlle() }
            m.addItem(.separator())
        }
        // Ansehen
        e("Bei eBay öffnen", "safari") { z.oeffneBeiEbay() }
        e("Preis- und Mengenhistorie …", "chart.line.uptrend.xyaxis", an: einer) { z.zeigePreisMengenHistorie() }
        e("Transaktionen …", "cart", an: einer) { z.zeigeTransaktionen() }
        m.addItem(.separator())
        // Aktualisieren
        e("Abgleichen", "arrow.triangle.2.circlepath", an: frei) { Task { await z.gleicheAb(nurLaufende: false, automatisch: false, nurMarkierte: true) } }
        e("Bild nachladen", "photo.badge.arrow.down", an: !z.laeuft) { Task { await z.bildNachladen() } }
        e("Beschreibung nachladen", "doc.text.magnifyingglass", an: !z.laeuft) { Task { await z.beschreibungNachladen() } }
        m.addItem(.separator())
        // Bearbeiten
        e(markiert.allSatisfy(\.beobachtet) ? "Nicht mehr beobachten" : "Beobachten", "eye") { z.beobachteAuswahl() }
        e("Notiz …", "note.text", an: einer && hatGespeicherte) { z.bearbeiteNotiz(nr) }
        e("\"Neu gespeichert\" umkehren", "staroflife", an: hatGespeicherte && !treffer) { z.kehreNeuFlagUm() }
        m.addItem(.separator())
        // Preisgruppe (nur gespeicherte Artikel)
        let gruppe = Set(gespeichert.compactMap(\.gruppe))
        let pg = NSMenuItem(title: "Preisgruppe", action: nil, keyEquivalent: ""); pg.isEnabled = hatGespeicherte
        pg.image = NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        let u = NSMenu(); u.autoenablesItems = false
        u.addItem(AktionsEintrag("Zuweisen …") { z.gruppeWaehlen(nr) })
        u.addItem(AktionsEintrag("Entfernen", an: !gruppe.isEmpty) { z.pgGruppeSetzen(gespeichert.map(\.nummer), gruppe: nil) })
        u.addItem(.separator())
        u.addItem(AktionsEintrag("Vergleichspreis …") { z.betragBearbeiten(nr, feld: "preis") })
        u.addItem(AktionsEintrag("Max-Gebot …") { z.betragBearbeiten(nr, feld: "max_gebot") })
        u.addItem(.separator())
        u.addItem(AktionsEintrag(gruppe.count == 1 ? "Artikel von \"\(gruppe.first!)\" anzeigen" : "Artikel der Preisgruppe anzeigen", an: gruppe.count == 1) {
            if z.preisgruppen.isEmpty { z.ladePreisgruppen() }
            if let id = z.preisgruppen.first(where: { $0.name == gruppe.first })?.id { z.pgArtikelDerGruppe(id) }
        })
        pg.submenu = u; m.addItem(pg)
        m.addItem(.separator())
        // Einordnen
        let v = NSMenuItem(title: treffer ? "In anderem Ordner speichern" : "In Ordner verschieben", action: nil, keyEquivalent: "")
        v.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil); v.submenu = ordnerMenue(z); m.addItem(v)
        e("Artikel ignorieren", "nosign") { z.ignoriereAuswahl() }
        e("Verkäufer ignorieren …", "person.crop.circle.badge.xmark", an: markiert.contains { !$0.verkaeufer.isEmpty }) { z.verkaeuferIgnorieren() }
        e("Ausblenden", "eye.slash") { z.blendeAuswahlAus() }
        e("Löschen (nach Gelöschte Objekte)", "trash", an: !treffer) { z.loescheAuswahl() }
        m.addItem(.separator())
        // Sonstiges
        e(einer ? "Artikelnummer kopieren" : "Artikelnummern kopieren", "doc.on.doc") { z.kopiereNummern() }
        e("Textsuche …", "text.magnifyingglass") { z.textsucheOffen = true }
        e("Exportieren (CSV) …", "square.and.arrow.up") { z.exportOeffnen() }
        e("Alle markieren", "checklist.checked") { z.alleMarkieren() }
        return m
    }

    /// Ordner wie links im Baum; Ordner mit Unterordnern klappen auf, oben steht der Ordner selbst.
    static func ordnerMenue(_ z: AppZustand) -> NSMenu {
        let alle = z.ordner.filter { !$0.istSystem }
        let kinder = Dictionary(grouping: alle.filter { $0.ueberordnerId != nil && $0.ueberordnerId != $0.id }, by: { $0.ueberordnerId! })
        let reihe = Dictionary(z.ordnerBaum.enumerated().map { ($1.0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func sortiert(_ l: [Ordner]) -> [Ordner] { l.sorted { (reihe[$0.id] ?? Int.max, $0.name) < (reihe[$1.id] ?? Int.max, $1.name) } }
        func ziel(_ o: Ordner, _ titel: String) -> NSMenuItem {
            let i = AktionsEintrag(titel, an: z.modus == .treffer || z.modus == .lokal || z.mitUnterordnern || z.gewaehlterOrdner != o.id) { z.speichereAuswahl(nach: o.id) }
            if z.modus == .ordner, z.gewaehlterOrdner == o.id { i.state = .on }
            return i
        }
        func bau(_ l: [Ordner], tiefe: Int) -> NSMenu {
            let m = NSMenu(); m.autoenablesItems = false
            for o in sortiert(l) {
                if let k = kinder[o.id], !k.isEmpty, tiefe < 12 {
                    let i = NSMenuItem(title: o.name, action: nil, keyEquivalent: "")
                    let s = bau(k, tiefe: tiefe + 1)
                    s.insertItem(ziel(o, "Direkt in \"\(o.name)\""), at: 0); s.insertItem(.separator(), at: 1)
                    i.submenu = s; m.addItem(i)
                } else { m.addItem(ziel(o, o.name)) }
            }
            return m
        }
        let bekannt = Set(alle.map(\.id))
        return bau(alle.filter { $0.ueberordnerId == nil || $0.ueberordnerId == $0.id || !bekannt.contains($0.ueberordnerId!) }, tiefe: 0)
    }

    /// Ansichtstest (Startargument -menueansicht <Zeile>, nur Prüfkopien): echter Weg über einen Rechtsklick auf die Zeile
    static func ansichtstest(_ zeile: Int) {
        func suche(_ v: NSView?) -> ListenTabelle? {
            guard let v else { return nil }
            if let t = v as? ListenTabelle { return t }
            for s in v.subviews { if let t = suche(s) { return t } }
            return nil
        }
        guard let t = NSApp.windows.lazy.compactMap({ suche($0.contentView) }).first, let w = t.window, zeile < t.numberOfRows else { print("Ansichtstest: keine Liste"); return }
        t.scrollRowToVisible(zeile)
        let r = t.rect(ofRow: zeile), p = t.convert(NSPoint(x: t.visibleRect.minX + 200, y: r.midY), to: nil)
        guard let ev = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        t.rightMouseDown(with: ev)
    }
}
