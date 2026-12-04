import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct HauptAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @State private var protokollOffen = false
    @State private var protokollReiter = ProtokollReiter.alle
    @Environment(\.openSettings) private var einstellungenOeffnen
    var body: some View {
        VStack(spacing: 0) {
            if let f = z.fehler {
                HStack { Text(f).foregroundColor(.white); Spacer(); Button("OK") { z.fehler = nil } }
                    .padding(6).background(Color.red)
            }
            // Aufteilung wie BayWotch (Bild 010): oben links Ordnerbaum, oben rechts Reiter (Suchen, Statistik, Artikeldetails),
            // unten über die volle Breite die Artikelliste mit allen Angaben in einer Zeile.
            VSplitView {
                HSplitView {
                    OrdnerListe().frame(minWidth: 220, idealWidth: 300, maxWidth: 480)
                    // Mindestbreite 1020 statt 600 (04.12.2026, Update-Test M2, Bild 417): der Inhalt braucht rund 1000 Punkte; mit 600
                    // schnitt das Fenster bei breiter Ordnerspalte links und rechts ab. Jetzt gibt die Ordnerspalte nach.
                    ObererBereich().frame(minWidth: 1020, maxWidth: .infinity, maxHeight: .infinity)
                }.frame(minHeight: 260, idealHeight: 400)
                UntererBereich().frame(minHeight: 220, maxHeight: .infinity)
            }
            HStack {
                if z.laeuft { ProgressView().controlSize(.small); Button("Stop") { z.stoppe() }.controlSize(.small).help("Laufenden Abgleich anhalten") }
                Text(z.status).font(.caption).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Button { protokollReiter = .abrufe; protokollOffen = true } label: { Text("eBay-Abrufe heute: \(z.apiHeute)").font(.caption).foregroundColor(.secondary) }
                    .buttonStyle(.plain).help("Ereignisprotokoll mit den letzten eBay-Abrufen öffnen")
                Button("Ereignisprotokoll") { protokollReiter = .alle; protokollOffen = true }.controlSize(.small)
            }.padding(4)
        }
        .navigationTitle((z.aktuellerOrdner?.name ?? "LotScout") + (z.mitUnterordnern ? " (inklusive Unterordner)" : ""))
        .sheet(isPresented: $protokollOffen) { Protokoll(offen: $protokollOffen, reiter: protokollReiter) }
        .sheet(item: $z.notizArtikel) { n in NotizDialog(auftrag: n).environmentObject(z) }
        .sheet(item: $z.gruppenAuftrag) { a in GruppenDialog(auftrag: a).environmentObject(z) }
        .sheet(item: $z.betragAuftrag) { a in BetragDialog(auftrag: a).environmentObject(z) }
        .alert("Kategorien", isPresented: Binding(get: { z.kategorieWarnung != nil }, set: { if !$0 { z.kategorieWarnung = nil } })) {
            Button("OK") { z.kategorieWarnung = nil }
        } message: { Text(z.kategorieWarnung ?? "") }
        .sheet(isPresented: $z.aufraeumOffen) { AufraeumDialog().environmentObject(z) }
        .sheet(item: $z.verkaeuferAuftrag) { a in VerkaeuferDialog(auftrag: a).environmentObject(z) }
        .sheet(isPresented: $z.textsucheOffen) { TextsucheDialog().environmentObject(z) }
        .sheet(item: $z.historieAuftrag) { a in PreisMengenHistorieDialog(auftrag: a).environmentObject(z) }
        .sheet(item: $z.transaktionAuftrag) { a in TransaktionenDialog(auftrag: a).environmentObject(z) }
        .sheet(item: $z.exportAuftrag) { _ in ExportDialog().environmentObject(z) }
        .sheet(isPresented: $z.aufgabenOffen) { AufgabenDialog().environmentObject(z) }
        .sheet(isPresented: $z.maskeUnterOffen) { MaskeSpeichernUnterDialog().environmentObject(z) }
        .sheet(isPresented: $z.ebayZugangOffen) { EbayZugangAssistent().environmentObject(z) }
        .alert("Bilderordner nicht gefunden", isPresented: $z.bilderOrdnerFehltFrage) {
            Button("Beenden", role: .cancel) { exit(0) }
            Button("Ohne Bilder weiterarbeiten") { z.status = "Bilderordner fehlt: Bilder werden nicht angezeigt und nicht nachgeladen" }
            Button("Leeren Bilderordner anlegen") { z.bilderOrdnerAnlegen() }
        } message: {
            Text("Die Datenbank ist da, aber der Bilderordner fehlt:\n\(Pfade.bilderNeu)\n\nWurde der Ordner umbenannt oder verschoben? Dann bitte Beenden wählen, den Ordner zurückholen und LotScout neu starten. Ein leerer Ordner bedeutet, dass alle Bilder neu von eBay geladen werden müssten; alte Bilder liefert eBay oft nicht mehr.")
        }
        .alert("Keine LotScout-Datenbank gefunden", isPresented: $z.datenbankFehltFrage) {
            Button("In " + z.ersteinrichtungVorgabe.replacingOccurrences(of: Pfade.home + "/Documents", with: "Dokumente") + " anlegen") { z.neueDatenbankAnlegenUndNeustart() }
            Button("Anderen Ort wählen …") { DispatchQueue.main.async { z.ersteinrichtungOrtWaehlen() } }
            Button("Beenden", role: .cancel) { exit(0) }
        } message: {
            Text("Gesucht wurde:\n\(Pfade.datenbank)\n\nLotScout speichert Datenbank, Bilder und Sicherungen in einem Ordner. Vorschlag: \(z.ersteinrichtungVorgabe.replacingOccurrences(of: Pfade.home + "/Documents", with: "Dokumente")). Mit \"Anderen Ort wählen\" bestimmen Sie den Ordner selbst; liegt dort schon eine LotScout-Datenbank, wird sie verwendet. Danach startet LotScout neu. Wenn es auf diesem Mac schon eine Datenbank gibt, die gerade nicht erreichbar ist (zum Beispiel in einem synchronisierten Ordner), bitte Beenden wählen und den Ordner prüfen.")
        }
        // Ansichtstest: Einstellungsfenster öffnen (Startargument -einstellungenansicht, nur in Prüfläufen mit -datenbank <Kopie>)
        .task { if CommandLine.arguments.contains("-einstellungenansicht"), Pfade.testErlaubt { try? await Task.sleep(for: .seconds(3)); einstellungenOeffnen() } }
        .alert(z.grosserAbgleich?.titel ?? "Abgleich", isPresented: Binding(get: { z.grosserAbgleich != nil }, set: { if !$0 { z.grosserAbgleich = nil } })) {
            Button("Abbrechen", role: .cancel) { z.grosserAbgleich = nil }
            Button("Alle \(z.grosserAbgleich?.anzahl ?? 0) abgleichen") { let g = z.grosserAbgleich; z.grosserAbgleich = nil; g?.start() }
        } message: { Text("\(z.grosserAbgleich?.anzahl ?? 0) Artikel abgleichen? Das sind ebenso viele eBay-Abrufe (heute bisher \(z.apiHeute)). Stop in der Statusleiste hält jederzeit an.") }
        .sheet(isPresented: Binding(get: { z.statErgebnis != nil }, set: { if !$0 { z.statErgebnis = nil } })) { if let e = z.statErgebnis { StatistikFenster(e: e).environmentObject(z) } }
    }
}

// MARK: Ordnerbaum

struct OrdnerListe: View {
    @EnvironmentObject var z: AppZustand

    enum OrdnerDialog: Identifiable { case neu(Int64?), umbenennen(Ordner); var id: String { switch self { case .neu(let p): return "n\(p ?? 0)"; case .umbenennen(let o): return "u\(o.id)" } } }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Ordner").font(.caption).bold(); Spacer()
                Button { z.ordnerDialog = .neu(z.gewaehlterOrdner) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(.borderless).help(z.neuerOrdnerHinweis)
            }.padding(.horizontal, 8).padding(.vertical, 4)
            // Baum zum Auf- und Zuklappen wie BayWotch; Zustand wird im Feld expanded des Ordners gespeichert.
            List(selection: Binding(get: { z.gewaehlterOrdner }, set: { if $0 != nil { z.suchbereich = .ebay }; z.waehle($0) })) {
                ForEach(z.kinder[0] ?? []) { o in OrdnerKnoten(o: o) }
            }.listStyle(.sidebar)
            .onExitCommand { z.keinOrdner() }   // Escape: Auswahl aufheben
            .onAppear { LeerKlick.einrichten(z) }
        }
        .toolbar {
            Button { Task { await z.neueArtikelImOrdner() } } label: { Label("Neue Artikel hinzufügen", systemImage: "tray.and.arrow.down") }
                .help("Neue Artikel hinzufügen: gespeicherte eBay-Suchmaske des Ordners ausführen und neue Treffer im Ordner speichern (cmd-U)")
                .disabled(z.laeuft || !(z.gewaehltesOrdnerObjekt?.hatSuche ?? false))
            Button { z.ordnerDialog = .neu(z.gewaehlterOrdner) } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }.help(z.neuerOrdnerHinweis)
            // Wunsch Nutzer 22.11.2026: Alles abgleichen für alle Ordner (mit Dialog davor) und Aufräumen
            Button { z.aufgabenVorgabe = 0; z.aufgabenOffen = true } label: { Label("Alles abgleichen, alle Ordner", systemImage: "arrow.triangle.2.circlepath") }
                .help("Alles abgleichen in der ganzen Datenbank: überfällige, laufende, unvollständige Artikel und fehlende Bilder (Dialog mit Zahlen vor dem Start)")
                .disabled(z.laeuft)
            Button { z.aufraeumenUndEinsortierenMenue() } label: { Label("Aufräumen", systemImage: "archivebox") }
                .help("Aufräumen: beendete, nicht verkaufte Artikel nach Gelöschte Objekte, beendete, verkaufte Artikel mit Preisgruppe in den Ordner ihrer Preisgruppe (Vorschau vor dem Ausführen)")
                .disabled(z.laeuft)
        }
        .sheet(item: $z.ordnerDialog) { d in NamensDialog(dialog: d) { name in
            switch d { case .neu(let p): z.neuerOrdner(name, unter: p); case .umbenennen(let o): z.umbenennen(o.id, name) }
        } }
        .sheet(item: $z.ordnerVerschieben) { o in OrdnerZielDialog(ordner: o) }
        .sheet(item: $z.ordnerEigenschaften) { o in OrdnerEigenschaftenDialog(ordner: o).environmentObject(z) }
        .alert("Ordner löschen?", isPresented: Binding(get: { z.ordnerLoeschen != nil }, set: { if !$0 { z.ordnerLoeschen = nil } }), presenting: z.ordnerLoeschen) { o in
            Button("Löschen", role: .destructive) { z.loesche(o.id) }
            Button("Abbrechen", role: .cancel) {}
        } message: { o in
            Text("\"\(o.name)\" mit allen Unterordnern löschen? Die Artikel (\(o.anzahl) im Ordner selbst) kommen nach \"Gelöschte Objekte\", sie werden nicht endgültig gelöscht. Die Suchmaske bleibt wie bei BayWotch in der Datenbank.")
        }
    }
}

struct OrdnerKnoten: View {
    @EnvironmentObject var z: AppZustand
    let o: Ordner
    var body: some View {
        let k = z.kinder[o.id] ?? []
        if k.isEmpty {
            OrdnerZeile(o: o)
        } else {
            DisclosureGroup(isExpanded: Binding(get: { z.aufgeklappt.contains(o.id) }, set: { z.setzeAufgeklappt(o.id, $0) })) {
                ForEach(k) { OrdnerKnoten(o: $0) }
            } label: { OrdnerZeile(o: o) }
        }
    }
}

/// Vier Zustände (Wunsch Nutzer 10.11.2026): nichts gespeichert = Ordner, eBay Suche = Fernglas, Lokale Suche = Lupe, beides = Fernglas und Lupe.
struct OrdnerSymbol: View {
    let o: Ordner
    var body: some View {
        Group {
            if o.istSystem {
                Image(systemName: o.id == Datenbank.ordnerGeloescht ? "xmark.bin" : "nosign").foregroundColor(.red)
                    .help(o.id == Datenbank.ordnerGeloescht ? "Systemordner Gelöschte Objekte: gelöschte Artikel; wird beim Beenden geleert, wenn eingestellt" : "Systemordner Ignorieren: ignorierte Artikel; beendete werden beim Beenden gelöscht, wenn eingestellt")
            } else if o.hatSuche && o.hatLokaleSuche {
                HStack(spacing: 1) { Image(systemName: "binoculars"); Image(systemName: "magnifyingglass").font(.caption2) }
                    .help("Ordner mit gespeicherter eBay Suche und Lokaler Suche")
            } else if o.hatSuche {
                Image(systemName: "binoculars").help("Ordner mit gespeicherter eBay Suche")
            } else if o.hatLokaleSuche {
                Image(systemName: "magnifyingglass").help("Ordner mit gespeicherter Lokaler Suche")
            } else {
                Image(systemName: "folder").help("Ordner ohne gespeicherte Suche")
            }
        }.foregroundColor(o.istSystem ? .red : .secondary).frame(width: 30, alignment: .leading)
    }
}

struct OrdnerZeile: View {
    @EnvironmentObject var z: AppZustand
    @AppStorage("start.modus") private var startModus = 0
    @AppStorage("start.ordner") private var startOrdner = 0
    let o: Ordner
    /// Artikel werden gerade über diesen Ordner gezogen (Hervorhebung, 17.11.2026)
    @State private var ziehZiel = false
    /// Fett = fest eingestellter Startordner (Wunsch Nutzer 14.11.2026; vorher fett = Kennzeichen ist_laufend)
    var istStart: Bool { startModus == 2 && Int64(startOrdner) == o.id }
    var body: some View {
        HStack {
            OrdnerSymbol(o: o)
            Text(o.name).fontWeight(istStart ? .bold : .regular).lineLimit(1)
                .help(istStart ? "Startordner: wird beim Start von LotScout geöffnet (Einstellungen)" : "")
            // Schloss: "Beim Aufräumen nicht anfassen" (20.11.2026); offenes Schloss = über einen Oberordner geschützt
            if o.geschuetzt || z.geerbterSchutz(o) {
                Image(systemName: o.geschuetzt ? "lock.fill" : "lock").font(.caption2).foregroundColor(.secondary)
                    .help(o.geschuetzt ? "Beim Aufräumen nicht anfassen (Ordnereigenschaft, gilt auch für Unterordner)" : "Beim Aufräumen nicht anfassen (über einen Oberordner)")
            }
            Spacer()
            Text("\(o.anzahl)").foregroundColor(.secondary).font(.caption)
            // Kästchen "aktiviert" wie BayWotch (Bild 246, Spalte neben dem Ordnerbaum)
            Toggle("", isOn: Binding(get: { o.aktiviert }, set: { z.aktiviere(o.id, $0) })).toggleStyle(.checkbox).labelsHidden()
                .opacity(o.istSystem ? 0 : 1).disabled(o.istSystem)
                .help("Aktiviert: wird bei \"Neue Artikel in allen aktivierten Ordnern hinzufügen\" durchsucht")
        }
        .tag(o.id as Int64?)
        .contentShape(Rectangle())
        // Artikel aus der Liste hierher ziehen und loslassen: verschieben (Wunsch Nutzer 17.11.2026, wie BayWotch)
        .background(RoundedRectangle(cornerRadius: 4).fill(ziehZiel ? Color.accentColor.opacity(0.35) : Color.clear))
        .onDrop(of: [UTType.plainText], isTargeted: $ziehZiel) { _ in z.ablegen(auf: o.id) }
        // Klick öffnet den Ordner (auch Oberordner: deren Zeile ist Teil eines Aufklapp-Elements und wird von der Liste
        // sonst nicht ausgewählt, Fehler gefunden 08.11.2026). Doppelklick wie BayWotch: Ordner mit allen Unterordnern öffnen.
        // Die Klickzahl kommt vom System; so wirkt der Doppelklick auch auf einen noch nicht ausgewählten Ordner.
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            z.suchbereich = .ebay   // Klick auf einen Ordner zeigt "eBay Suche" (Wunsch Nutzer 16.11.2026)
            z.listenStand &+= 1     // Klick auf den Ordner sortiert die Liste neu (Wunsch Nutzer 19.11.2026)
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { z.waehle(o.id, mitUnterordnern: true) }
            else if z.gewaehlterOrdner != o.id { z.waehle(o.id) }
        })
        .contextMenu {
            Button("Öffnen") { z.waehle(o.id, mitUnterordnern: false) }
            Button("Öffnen inklusive Unterordner") { z.waehle(o.id, mitUnterordnern: true) }
            Divider()
            Button("Neuer Unterordner …") { z.ordnerDialog = .neu(o.id) }
            Button("Umbenennen …") { z.ordnerDialog = .umbenennen(o) }.disabled(o.istSystem)
            Button("Klonen") { z.klone(o.id) }.disabled(o.istSystem)
            Button("Verschieben …") { z.ordnerVerschieben = o }.disabled(o.istSystem)
            Button("Eigenschaften …") { z.ordnerEigenschaften = o }.disabled(o.istSystem)
            Divider()
            Button("Fehlende Bilder nachladen") { z.waehle(o.id, abgleich: false); Task { await z.fehlendeBilderNachladen() } }
            Button("Neue Artikel hinzufügen") { z.waehle(o.id, abgleich: false); Task { await z.neueArtikelImOrdner(o.id) } }.disabled(!o.hatSuche || z.laeuft)
            Button("Gespeicherte Suche im Browser öffnen") { z.gespeicherteSucheImBrowser(o.id) }.disabled(!o.hatSuche)
            Button(o.aktiviert ? "Deaktivieren" : "Aktivieren") { z.aktiviere(o.id, !o.aktiviert) }.disabled(o.istSystem)
            Divider()
            Button("Löschen …") { z.ordnerLoeschen = o }.disabled(o.istSystem)
        }
    }
}

struct OrdnerZielDialog: View {
    @EnvironmentObject var z: AppZustand
    @Environment(\.dismiss) var dismiss
    let ordner: Ordner
    @State private var ziel: Int64 = 0
    var body: some View {
        let gesperrt = Set(z.unterordner(ordner.id))
        VStack(alignment: .leading, spacing: 12) {
            Text("Ordner \"\(ordner.name)\" verschieben nach").font(.headline)
            // Liste statt Aufklappmenü: bei über 200 Ordnern übersichtlicher
            List(selection: Binding(get: { Optional(ziel) }, set: { ziel = $0 ?? 0 })) {
                Text("(oberste Ebene)").tag(Int64(0))
                ForEach(z.ordnerBaum.filter { !gesperrt.contains($0.0.id) && !$0.0.istSystem }, id: \.0.id) { (o, t) in
                    Text(o.name).padding(.leading, CGFloat(t) * 12).tag(o.id)
                }
            }.frame(width: 380, height: 420)
            HStack { Spacer(); Button("Abbrechen") { dismiss() }
                Button("Verschieben") { z.verschiebeOrdner(ordner.id, nach: ziel == 0 ? nil : ziel); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding()
        .onAppear { ziel = ordner.ueberordnerId ?? 0 }
    }
}

struct NamensDialog: View {
    let dialog: OrdnerListe.OrdnerDialog
    let fertig: (String) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text({ if case .neu = dialog { return "Neuer Ordner" } else { return "Ordner umbenennen" } }()).font(.headline)
            TextField("Name", text: $name).frame(width: 320)
            HStack { Spacer(); Button("Abbrechen") { dismiss() }; Button("OK") { fertig(name.trimmingCharacters(in: .whitespaces)); dismiss() }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding()
        .onAppear { if case .umbenennen(let o) = dialog { name = o.name } }
    }
}

// MARK: Mitte: Suchmaske und Liste

struct ObererBereich: View {
    @EnvironmentObject var z: AppZustand
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Reiterleiste fest oben links mit fester Breite; der Bereich nimmt immer die volle Breite ein, damit die Leiste
            // beim Wechsel des Reiters nicht springt (Hinweis Nutzer 10.11.2026, besonders bei Statistik).
            Picker("", selection: $z.suchbereich) { ForEach(Suchbereich.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 760)
            Group {
                switch z.suchbereich {
                case .ebay: ScrollView { SuchmaskeAnsicht().frame(maxWidth: .infinity, alignment: .leading) }
                case .lokal: ScrollView { LokaleSucheAnsicht().frame(maxWidth: .infinity, alignment: .leading) }
                case .nummern: ScrollView { NummernSucheAnsicht().frame(maxWidth: .infinity, alignment: .leading) }
                case .statistik: ScrollView { StatistikAnsicht().frame(maxWidth: .infinity, alignment: .leading) }
                case .preisgruppen: ScrollView { PreisgruppenAnsicht().frame(maxWidth: .infinity, alignment: .leading) }
                case .details: ArtikelDetail()
                }
            }.frame(maxWidth: .infinity, alignment: .topLeading)
            if !z.hinweise.isEmpty && z.suchbereich == .ebay {
                VStack(alignment: .leading) { ForEach(z.hinweise, id: \.self) { Text("Hinweis: " + $0).font(.caption).foregroundColor(.orange) } }
            }
            Spacer(minLength: 0)
        }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct UntererBereich: View {
    @EnvironmentObject var z: AppZustand
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Picker("", selection: $z.modus) {
                    Text((z.mitUnterordnern ? "Artikel inkl. Unterordner" : "Gespeicherte Artikel") + " (\(z.artikel.count))").tag(Modus.ordner)
                    Text("Suchtreffer (\(z.treffer.count))").tag(Modus.treffer)
                    Text("Lokale Treffer (\(z.lokal.count))").tag(Modus.lokal)
                }.pickerStyle(.segmented).frame(width: 520).onChange(of: z.modus) { _ in z.auswahl = [] }
                AktionsLeiste()
                Spacer()
                Text("\(z.auswahl.count) markiert").font(.caption).foregroundColor(.secondary)
            }.padding(.horizontal, 8).padding(.top, 4)
            ArtikelListe()
        }
    }
}

struct SuchmaskeAnsicht: View {
    @EnvironmentObject var z: AppZustand
    // Preisfelder als Text, damit Eingaben wie "35" oder "35,50" direkt übernommen werden (deutsches Komma erlaubt)
    static func zahl(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.contains(",") { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        return t.isEmpty ? 0 : Double(t)
    }
    static func zahlText(_ d: Double) -> String {
        d == d.rounded() ? String(Int(d)) : String(format: "%.2f", d).replacingOccurrences(of: ".", with: ",")
    }
    @State private var loeschenFragen = false
    /// Bindung an ein Feld der Suchmaske; jede Änderung markiert die Maske als geändert.
    func b<T>(_ k: WritableKeyPath<Suchmaske, T>) -> Binding<T> {
        Binding(get: { z.maske[keyPath: k] }, set: { z.maske[keyPath: k] = $0; z.maskeGeaendert = true })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SuchKopf(art: .ebay, hinweis: "Diese Suchmaske ermöglicht eine Onlinesuche nach laufenden Artikeln bei eBay.",
                     suchtext: b(\.suchtext), inBeschreibung: b(\.inBeschreibung), ortFeld: {
                        Picker("Ort", selection: b(\.ortCode)) { ForEach(SuchListen.ebayOrtListe(aktuell: z.maske.ortCode), id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden()
                     }, kategorie: b(\.kategorie),
                     kategorieName: z.kategorieName(z.maske.kategorie), preisMin: b(\.preisMin), preisMax: b(\.preisMax), ende: b(\.ende),
                     verkaeufer: Binding(get: { z.maske.verkaeufer.joined(separator: "|") },
                                         set: { z.maske.verkaeufer = $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; z.maskeGeaendert = true }),
                     zustand: b(\.zustand), verkaeufertyp: b(\.verkaeufertyp), waehrung: b(\.waehrung), waehrungen: Array(z.waehrungen.values),
                     ortLeeren: { z.maske.ortCode = ""; z.maskeGeaendert = true },
                     geboteVon: b(\.geboteVon), geboteBis: b(\.geboteBis), mengeVon: b(\.mengeVon), mengeBis: b(\.mengeBis)) {
                HStack(spacing: 2) {
                    Button { Task { await z.suche() } } label: { Label("Suche bei eBay", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }
                        .help("Suche mit dieser Suchmaske bei eBay ausführen")
                        .controlSize(.large).keyboardShortcut(.defaultAction).disabled(z.laeuft || z.maske.leer)
                    // Pfeil am Knopf wie BayWotch (Handbuch Kap. 4.1.12)
                    Menu {
                        Button("Suche im Browser öffnen") { z.sucheImBrowser() }.disabled(z.maske.leer)
                        Button("Ergebnis der letzten eBay-Suche") { z.zeigeLetztesSuchergebnis() }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("Weitere Suchbefehle")
                }
            } nurEbayLinks: {
                HStack(spacing: 4) {
                    TextField("PLZ", text: b(\.naehePLZ)).frame(width: 60)
                    TextField("km", text: b(\.naeheKm)).frame(width: 45)
                    Text("km, nur Artikel mit Abholung").font(.caption).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    Button { z.maske.naehePLZ = ""; z.maske.naeheKm = ""; z.maskeGeaendert = true } label: { Image(systemName: "eraser") }.buttonStyle(.borderless).help("Feld zurücksetzen (Alle)")
                }.help("eBay-Filter für Abholung im Umkreis (pickupPostalCode, pickupRadius); findet nur Angebote mit Abholung")
            } nurEbayRechts: {
                SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Auktionstyp", b(\.auktionstyp), SuchListen.auktionstyp)
            }
            HStack(alignment: .top, spacing: 12) {
                GroupBox("eBay Optionen") {
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Versandkostenfrei", isOn: b(\.versandfrei))
                        Toggle("Zahlung via PayPal", isOn: .constant(false)).disabled(true)
                            .help("eBay bietet keinen Filter für PayPal (nur paymentMethods für Kreditkarte)")
                        Toggle("Als Posten eingestellt", isOn: .constant(false)).disabled(true)
                            .help("eBay bietet keinen Filter für Posten (lotSize)")
                    }.frame(width: 170, alignment: .leading)
                }
                GroupBox("Download Optionen") {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                        GridRow {
                            Text("Reihenfolge")
                            SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Reihenfolge", b(\.reihenfolge), SuchListen.reihenfolge).frame(width: 200)
                        }
                        GridRow {
                            Text("Max. Treffer")
                            TextField("alle", text: Binding(get: { z.maske.maxTreffer == 0 ? "" : String(z.maske.maxTreffer) },
                                                             set: { z.maske.maxTreffer = Int($0.filter(\.isNumber)) ?? 0; z.maskeGeaendert = true })).frame(width: 70)
                        }
                        GridRow {
                            Toggle("Treffer automatisch speichern", isOn: b(\.automatischSpeichern))
                            Toggle("Beendete Angebote", isOn: .constant(false)).disabled(true)
                                .help("Die eBay-Suche liefert nach bisherigem Stand nur laufende Angebote (nicht geprüft)")
                        }
                        GridRow {
                            Toggle("Nur ungespeicherte Artikel zeigen", isOn: b(\.nurUngespeicherte)).gridCellColumns(2)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Button("Suchmaske speichern") { z.speichereMaske() }.disabled(!z.maskeGeaendert || z.gewaehlterOrdner == nil)
                    Button("Speichern unter …") { z.maskeUnterOffen = true }.help("Suchmaske in einem anderen Ordner speichern (Handbuch Kap. 6.3)")
                    HStack(spacing: 6) {
                        Button("Reset") { z.maskeReset() }.help("Alle Felder leeren bzw. auf Vorgabe (Kap. 6.4)")
                        Button("Grundeinstellung") { z.grundeinstellungLaden() }.help("Suchmaske auf die gespeicherte Grundeinstellung setzen (Kap. 6.5); speichern über Menü Suche")
                    }
                    Button("Suchmaske löschen") { loeschenFragen = true }.disabled(!(z.gewaehltesOrdnerObjekt?.hatSuche ?? false))
                        .help("Gespeicherte eBay-Suche dieses Ordners löschen; der Ordner zeigt danach wieder das Ordnersymbol")
                    if z.maskeGeaendert { Text("Suchmaske geändert").font(.caption).foregroundColor(.orange) }
                }
            }.toggleStyle(.checkbox)
        }
        .confirmationDialog("Gespeicherte eBay-Suche von \"\(z.gewaehltesOrdnerObjekt?.name ?? "")\" löschen?", isPresented: $loeschenFragen) {
            Button("Suchmaske löschen", role: .destructive) { z.loescheMaske() }
        } message: { Text("Die Artikel im Ordner bleiben erhalten.") }
    }
}

struct LokaleSucheAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @AppStorage("lokaleSuche.unterreiter") private var unterreiter = 0   // zuletzt gewählter Unterreiter (seit 15.11.2026)
    /// Ein Häkchen der eBay Optionen; Versandkostenfrei und Als Posten nutzen die bisherigen Felder (gespeicherte Suchen bleiben gültig).
    func option(_ schluessel: String, _ text: String) -> some View {
        Toggle(text, isOn: Binding(get: {
            switch schluessel { case "versandfrei": return z.lokaleKriterien.versandfrei; case "posten": return z.lokaleKriterien.alsPosten
                default: return z.lokaleKriterien.optionen.contains(schluessel) }
        }, set: { an in
            switch schluessel {
            case "versandfrei": z.lokaleKriterien.versandfrei = an
            case "posten": z.lokaleKriterien.alsPosten = an
            default: if an { if !z.lokaleKriterien.optionen.contains(schluessel) { z.lokaleKriterien.optionen.append(schluessel) } } else { z.lokaleKriterien.optionen.removeAll { $0 == schluessel } }
            }
        }))
    }
    var body: some View {
        let k = $z.lokaleKriterien
        VStack(alignment: .leading, spacing: 10) {
            SuchKopf(art: .lokal, hinweis: "Mit dieser Suchmaske lassen sich Artikel in der lokalen Datenbank suchen.",
                     suchtext: k.suchtext, inBeschreibung: k.inBeschreibung, ortFeld: {
                        SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Ort", k.ort, [(0, "Alle")] + SuchListen.ort.dropFirst())
                     }, kategorie: k.kategorie,
                     kategorieName: z.kategorieName(z.lokaleKriterien.kategorie), preisMin: k.preisMin, preisMax: k.preisMax, ende: k.ende,
                     verkaeufer: k.verkaeufer, zustand: k.zustand, verkaeufertyp: k.verkaeufertyp,
                     waehrung: Binding(get: { z.lokaleKriterien.waehrungId ?? 0 }, set: { z.lokaleKriterien.waehrungId = $0 == 0 ? nil : $0 }),
                     waehrungen: Array(z.waehrungen.values),
                     ortLeeren: { z.lokaleKriterien.ort = 0 },
                     geboteVon: k.geboteVon, geboteBis: k.geboteBis, mengeVon: k.mengeVon, mengeBis: k.mengeBis) {
                Button { z.sucheLokal() } label: { Label("Suche lokal", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }
                    .help("In der eigenen Datenbank suchen")
                    .controlSize(.large).keyboardShortcut(.defaultAction)
            } nurEbayLinks: { EmptyView() } nurEbayRechts: { EmptyView() }
            HStack {
                Picker("", selection: $unterreiter) {
                    Text("Typ / Status").tag(0); Text("eBay Optionen").tag(1); Text("Auswahl").tag(2); Text("Diverse").tag(3); Text("Preisgruppen").tag(4)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 520)
                Spacer()
                Button("Zurücksetzen") { z.lokaleKriterien = LokaleSuche() }
                Button("Lokale Suche speichern") { z.speichereLokaleSuche() }.disabled(z.gewaehlterOrdner == nil || (z.gewaehltesOrdnerObjekt?.istSystem ?? true))
                    .help("Kriterien der Lokalen Suche in diesem Ordner speichern; sie werden beim Öffnen des Ordners geladen")
                Button("Lokale Suche löschen") { z.loescheLokaleSuche() }.disabled(!(z.gewaehltesOrdnerObjekt?.hatLokaleSuche ?? false))
            }
            Group {
                switch unterreiter {
                case 0:
                    // Wie BayWotch Bild 203: sechs Auktionstypen, fünf Status, drei Flags, je "Alle/Keine"
                    HStack(alignment: .top, spacing: 18) {
                        GroupBox("Auktionstyp") {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Toggle("Auktion", isOn: k.auktion); Toggle("Multiauktion", isOn: k.multiauktion); Toggle("Festpreis", isOn: k.festpreis)
                                    Toggle("Shop", isOn: k.shop); Toggle("Anzeige", isOn: k.anzeige); Toggle("Angebot an Unterlegene", isOn: k.unterlegene)
                                }
                                Button("Alle/Keine") {
                                    var l = z.lokaleKriterien; let an = !(l.auktion && l.multiauktion && l.festpreis && l.shop && l.anzeige && l.unterlegene)
                                    l.auktion = an; l.multiauktion = an; l.festpreis = an; l.shop = an; l.anzeige = an; l.unterlegene = an; z.lokaleKriterien = l
                                }.controlSize(.small).help("Alle Auktionstypen an- oder abwählen")
                            }
                        }
                        GroupBox("Auktionsstatus") {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Toggle("Laufend", isOn: k.laufend); Toggle("Überfällig", isOn: k.ueberfaellig); Toggle("Verkauft", isOn: k.verkauft)
                                    Toggle("Nicht verkauft", isOn: k.nichtVerkauft); Toggle("Ungültig", isOn: k.ungueltig)
                                }
                                Button("Alle/Keine") {
                                    var l = z.lokaleKriterien; let an = !(l.laufend && l.ueberfaellig && l.verkauft && l.nichtVerkauft && l.ungueltig)
                                    l.laufend = an; l.ueberfaellig = an; l.verkauft = an; l.nichtVerkauft = an; l.ungueltig = an; z.lokaleKriterien = l
                                }.controlSize(.small).help("Alle Status an- oder abwählen")
                            }
                        }
                        GroupBox("BayWotch Flags") {
                            VStack(alignment: .leading, spacing: 2) {
                                Toggle("Vollständig", isOn: k.nurVollstaendig).help("Nur Artikel, deren Daten vollständig von eBay geladen sind (ohne Fahne mit !)")
                                Toggle("Beobachten-Flag", isOn: k.nurBeobachten); Toggle("Neu gespeichert", isOn: k.nurNeuGespeichert)
                            }
                        }
                    }
                case 1:
                    // Wie BayWotch Bild 204: Artikel muss alle angehakten Eigenschaften haben
                    GroupBox("eBay Optionen") {
                        let alle = LokaleSuche.ebayOptionen
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 2) {
                            ForEach(0..<5, id: \.self) { zeile in
                                GridRow {
                                    ForEach(0..<4, id: \.self) { spalte in
                                        let i = spalte * 5 + zeile
                                        if i < alle.count { option(alle[i].0, alle[i].1) } else { Color.clear.frame(width: 1, height: 1) }
                                    }
                                }
                            }
                        }
                    }
                case 2:
                    // Wie BayWotch Bild 205
                    GroupBox("Auswahl eingrenzen") {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Nur in angezeigter Artikelliste", isOn: k.nurAngezeigt).help("Nur unter den Artikeln suchen, die gerade unten in der Liste stehen")
                            HStack {
                                Toggle("Nur in aktuell ausgewähltem Ordner", isOn: k.nurAktuellerOrdner)
                                Toggle("inklusive Unterordner", isOn: k.inklUnterordner).disabled(!z.lokaleKriterien.nurAktuellerOrdner)
                            }
                            HStack {
                                Toggle("Nur in Ordner", isOn: Binding(get: { z.lokaleKriterien.nurOrdner > 0 }, set: { if !$0 { z.lokaleKriterien.nurOrdner = 0 } else if z.lokaleKriterien.nurOrdner == 0 { z.lokaleKriterien.nurOrdner = z.gewaehlterOrdner ?? (z.ordnerBaum.first?.0.id ?? 0) } }))
                                Picker("", selection: k.nurOrdner) {
                                    Text("bitte wählen").tag(Int64(0))
                                    ForEach(z.ordnerBaum.prefix(400), id: \.0.id) { (o, t) in Text(String(repeating: "   ", count: t) + o.name).tag(o.id) }
                                }.labelsHidden().frame(width: 240)
                                Toggle("inklusive Unterordner", isOn: k.nurOrdnerInkl).disabled(z.lokaleKriterien.nurOrdner == 0)
                            }
                            Toggle("Ordner \"Ignorieren\" u. \"Gelöschte Objekte\" einbeziehen", isOn: k.ignorierenGeloeschteEinbeziehen)
                            Toggle("Nur in aktivierten Ordnern", isOn: k.nurAktivierte).help("Nur Ordner, die in BayWotch aktiviert sind (Ordnereigenschaften)")
                        }
                    }
                case 4:
                    // Preisgruppen (Wunsch Nutzer 15.11.2026), gleiche Kriterien wie die Suche im Reiter Preisgruppen
                    GroupBox("Preisgruppen") {
                        HStack(alignment: .top, spacing: 24) {
                            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                                GridRow {
                                    Text("Preisgruppe")
                                    Picker("Preisgruppe", selection: Binding(get: { z.lokaleKriterien.pgGruppe == 3 ? z.lokaleKriterien.pgGruppeId : -Int64(z.lokaleKriterien.pgGruppe) },
                                                                            set: { v in if v > 0 { z.lokaleKriterien.pgGruppe = 3; z.lokaleKriterien.pgGruppeId = v } else { z.lokaleKriterien.pgGruppe = Int(-v); z.lokaleKriterien.pgGruppeId = 0 } })) {
                                        Text("egal").tag(Int64(0)); Text("ohne Preisgruppe").tag(Int64(-1)); Text("mit Preisgruppe").tag(Int64(-2))
                                        Divider()
                                        ForEach(z.preisgruppen) { g in Text("\(g.name) (\(g.anzahl))").tag(g.id) }
                                    }.labelsHidden().frame(width: 260)
                                    .onAppear { if z.preisgruppen.isEmpty { z.ladePreisgruppen() } }
                                }
                                GridRow {
                                    Text("Vergleichspreis")
                                    Picker("Vergleichspreis", selection: k.pgVergleich) { Text("egal").tag(0); Text("leer").tag(1); Text("belegt").tag(2) }.labelsHidden().frame(width: 120)
                                }
                                GridRow {
                                    Text("Max-Gebot")
                                    Picker("Max-Gebot", selection: k.pgMax) { Text("egal").tag(0); Text("leer").tag(1); Text("belegt").tag(2) }.labelsHidden().frame(width: 120)
                                }
                            }
                            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                                GridRow {
                                    Text("Ersparnis")
                                    HStack(spacing: 4) { TextField("von", text: k.pgErsparnisVon).frame(width: 50); Text("bis"); TextField("bis", text: k.pgErsparnisBis).frame(width: 50); Text("%").foregroundColor(.secondary) }
                                        .help("Ersparnis wie in der Spalte Ersparnis: Vergleichspreis gegenüber aktuellem Gebot, sonst Sofortkaufpreis; verschiedene Währungen über den eBay-Kurs")
                                }
                                GridRow { Toggle("Gebot über Max-Gebot", isOn: k.pgUeberMax).gridCellColumns(2) }
                            }
                        }
                    }
                default:
                    // Wie BayWotch Bild 206
                    GroupBox("Diverse") {
                        HStack(alignment: .top, spacing: 24) {
                            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                                GridRow { Text("Start"); SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Start", k.startTage, LokaleSuche.tageListe).frame(width: 220) }
                                GridRow { Text("Gespeichert"); SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Gespeichert", k.gespeichertTage, LokaleSuche.tageListe).frame(width: 220) }
                                GridRow { Text("Aktualisiert"); SuchKopf<EmptyView, EmptyView, EmptyView, EmptyView>.liste("Aktualisiert", k.aktualisiertTage, LokaleSuche.tageListe).frame(width: 220) }
                                GridRow {
                                    Text("Versandkosten")
                                    HStack(spacing: 4) { TextField("von", text: k.versandVon).frame(width: 60); Text("bis"); TextField("bis", text: k.versandBis).frame(width: 60) }
                                }
                            }
                            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                                GridRow { Toggle("Nicht öffentliche Bieter-/Käuferliste", isOn: k.nichtOeffentlich).gridCellColumns(2) }
                                GridRow {
                                    Text("Notiz")
                                    Picker("Notiz", selection: k.notiz) { Text("Keine Auswahl").tag(0); Text("mit Notiz").tag(1); Text("ohne Notiz").tag(2) }.labelsHidden().frame(width: 160)
                                }
                                GridRow {
                                    Text("Gesamtmenge")
                                    HStack(spacing: 4) { TextField("von", text: k.gesamtVon).frame(width: 60); Text("bis"); TextField("bis", text: k.gesamtBis).frame(width: 60) }
                                        .help("Angebotene Stückzahl")
                                }
                            }
                        }
                    }
                }
            }.toggleStyle(.checkbox).font(.callout)
        }
    }
}

struct NummernSucheAnsicht: View {
    @EnvironmentObject var z: AppZustand
    @FocusState private var nummernFokus: Bool
    @State private var gespeichert = 0   // nur bei Textänderung neu zählen, nicht bei jedem Neuzeichnen
    var body: some View {
        let erfasst = NummernSuche.nummern(z.nummernText)
        VStack(alignment: .leading, spacing: 6) {
            Text("Mit dieser Suche lassen sich bestimmte Artikelnummern aus der Datenbank oder direkt über eBay suchen.").font(.caption).foregroundColor(.secondary)
            HStack(alignment: .top) {
                TextEditor(text: $z.nummernText).font(.system(.body, design: .monospaced)).focused($nummernFokus).frame(height: 90).eingabeFlaeche(fokus: nummernFokus)
                VStack(alignment: .leading, spacing: 6) {
                    Button { Task { await z.sucheNummernEbay() } } label: { Label("Suche bei eBay", systemImage: "globe").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(erfasst.isEmpty || z.laeuft).help("Die erfassten Artikelnummern bei eBay abrufen")
                    Button { z.sucheNummernLokal() } label: { Label("Suche lokal", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(erfasst.isEmpty).help("Die erfassten Artikelnummern in der eigenen Datenbank suchen")
                    Button("Text leeren") { z.nummernText = "" }
                    // Suchknöpfe blau wie eBay Suche, Lokale Suche, Preisgruppen (Wunsch Nutzer 22.11.2026); kein Standardknopf, damit Return im Textfeld eine neue Zeile bleibt
                }.frame(width: 150)
            }
            Text("Bei Eingabe mehrerer Artikelnummern werden alle nicht-numerischen Zeichen als Trennzeichen erkannt. Doppelte Artikelnummern werden ignoriert. Es ist auch möglich, komplette HTML-Quelltexte von eBay-Seiten einzufügen.").font(.caption).foregroundColor(.secondary)
            // Wie BayWotch Bild 207 (ergänzt 14.11.2026)
            HStack {
                Button { z.ladeNummernText() } label: { Label("Text laden", systemImage: "folder") }
                    .help("Text aus einer Datei laden (z. B. gespeicherte eBay-Seite oder Liste mit Artikelnummern) und anhängen")
                Button { z.nummernText = NummernSuche.nummern(z.nummernText).joined(separator: "\n") } label: { Label("Text bereinigen", systemImage: "wand.and.stars") }
                    .help("Nur die erkannten Artikelnummern behalten, eine je Zeile, ohne doppelte").disabled(z.nummernText.isEmpty)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading) {
                    Text("Onlinesuche Optionen").font(.caption).bold()
                    Toggle("Bereits gespeicherte Artikel übergehen", isOn: $z.nummernUebergehen)
                    Toggle("Treffer automatisch speichern (in aktuellen Ordner)", isOn: $z.nummernAutoSpeichern)
                }.toggleStyle(.checkbox).font(.caption)
                VStack(alignment: .leading) {
                    Text("Info").font(.caption).bold()
                    Text("Erfasste Artikelnummern: \(erfasst.count)").font(.caption)
                    Text("Bereits gespeichert: \(gespeichert)").font(.caption)
                }
            }
        }
        .onAppear { gespeichert = (try? z.db?.gespeichert(NummernSuche.nummern(z.nummernText)).count) ?? 0 }
        .onChange(of: z.nummernText) { t in gespeichert = (try? z.db?.gespeichert(NummernSuche.nummern(t)).count) ?? 0 }
    }
}

struct AktionsLeiste: View {
    @EnvironmentObject var z: AppZustand
    /// Passt die Leiste mit Beschriftung nicht in die Breite, nur Symbole (Erklärung beim Darüberfahren); Hinweis Nutzer 09.11.2026:
    /// bei schmalem Fenster waren die Schaltflächen abgeschnitten ("Sp…", "All…").
    var body: some View {
        ViewThatFits(in: .horizontal) {
            inhalt.labelStyle(.titleAndIcon).fixedSize(horizontal: true, vertical: false)
            inhalt.labelStyle(.iconOnly).fixedSize(horizontal: true, vertical: false)
        }
    }
    var inhalt: some View {
        let leer = z.auswahl.isEmpty
        return HStack(spacing: 8) {
            // Wie BayWotch: einzelne Festplatte = markierte Treffer speichern, mehrere Festplatten = ganze Trefferliste speichern
            Button { if let o = z.gewaehlterOrdner { z.speichereAuswahl(nach: o) } } label: { Label("Speichern", systemImage: "square.and.arrow.down") }
                .help("Markierte Treffer im aktuellen Ordner speichern").disabled(leer || z.modus != .treffer)
            Button { z.speichereAlle() } label: { Label("Alle speichern", systemImage: "square.and.arrow.down.on.square") }
                .help("Alle noch nicht gespeicherten Treffer der Liste im aktuellen Ordner speichern")
                .disabled(z.modus != .treffer || z.gewaehlterOrdner == nil || !z.treffer.contains(where: \.ungespeichert))
            Button { z.beobachteAuswahl() } label: { Label("Beobachten", systemImage: "eye") }.help("Markierte Artikel beobachten (Auge in der Liste)").disabled(leer)
            Button { z.ignoriereAuswahl() } label: { Label("Ignorieren", systemImage: "nosign") }.help("Markierte Artikel in den Ordner \"Ignorieren\" verschieben").disabled(leer)
            Button { z.loescheAuswahl() } label: { Label("Löschen", systemImage: "trash") }.help("Markierte Artikel in den Ordner \"Gelöschte Objekte\" verschieben").disabled(leer || z.modus == .treffer)
            Menu("Verschieben nach") {
                ForEach(z.ordnerBaum.prefix(400), id: \.0.id) { (o, t) in
                    Button(String(repeating: "  ", count: t) + o.name) { z.speichereAuswahl(nach: o.id) }
                }
            }.disabled(leer).frame(width: 160).help("Markierte Artikel in einen anderen Ordner verschieben")
            Divider().frame(height: 18)
            // Wie BayWotch zwei Schaltflächen: "Abgleichen" nur die markierten, "Alle abgleichen" (Kreispfeil mit *) die ganze Liste
            Button { Task { await z.gleicheAb(nurLaufende: false, automatisch: false, nurMarkierte: true) } } label: { Label("Abgleichen", systemImage: "arrow.triangle.2.circlepath") }
                .help("Markierte Artikel mit eBay abgleichen (bei nicht gespeicherten Suchtreffern: volle Daten für die Artikeldetails laden)").disabled(leer || (z.laeuft && !z.abgleichAutomatisch))
            Button { Task { await z.gleicheAb(nurLaufende: false, automatisch: false, nurMarkierte: false) } } label: { Label("Alle abgleichen", systemImage: "arrow.triangle.2.circlepath.circle") }
                .help("Alle Artikel der Liste mit eBay abgleichen (ab 500 Artikeln mit Rückfrage)").disabled(z.aktuelleListe.isEmpty || (z.laeuft && !z.abgleichAutomatisch))
            Button { z.oeffneBeiEbay() } label: { Label("Bei eBay", systemImage: "safari") }.help("Markierte Artikel bei eBay im Browser öffnen").disabled(leer)
            Divider().frame(height: 18)
            // Weitere Schaltflächen wie BayWotch (Bild 014), nur als Symbol; Erklärung beim Darüberfahren
            Group {
                Button { z.alleMarkieren() } label: { Image(systemName: "checklist.checked") }.help("Alle markieren (in der Liste auch cmd-A)").disabled(z.aktuelleListe.isEmpty)
                Button { z.blendeAuswahlAus() } label: { Image(systemName: "eye.slash") }.help("Artikel ausblenden: nur aus der Ansicht nehmen, nicht verschieben oder löschen (wieder sichtbar nach der nächsten Suche oder beim Öffnen des Ordners)").disabled(leer)
                Button { z.kehreNeuFlagUm() } label: { Image(systemName: "staroflife") }.help("\"Neu gespeichert\"-Flag der markierten Artikel umkehren (✱ in der Liste)").disabled(leer || z.modus == .treffer)
                Button { z.verkaeuferIgnorieren() } label: { Image(systemName: "person.crop.circle.badge.xmark") }.help("Verkäufer der markierten Artikel ignorieren …").disabled(leer)
                Button { z.kopiereNummern() } label: { Image(systemName: "doc.on.doc") }.help("Artikelnummer kopieren (mehrere durch Kommas getrennt; in der Liste auch cmd-C)").disabled(leer)
                // Ergänzt 15.11.2026 wie BayWotch-Toolbar (Bilder 290, 291): Bild nachladen, Beschreibung nachladen, Suchergebnis
                Button { Task { await z.bildNachladen() } } label: { Image(systemName: "photo.badge.arrow.down") }.help("Bild der markierten Artikel nachladen, wenn es fehlt").disabled(leer || z.laeuft)
                Button { Task { await z.beschreibungNachladen() } } label: { Image(systemName: "doc.text.magnifyingglass") }.help("Beschreibung der markierten Artikel nachladen, wenn sie fehlt").disabled(leer || z.laeuft)
                Button { z.zeigeLetztesSuchergebnis() } label: { Image(systemName: "arrow.uturn.backward.circle") }.help("Ergebnis der letzten eBay-Suche wieder anzeigen")
                Button { z.zeigePreisMengenHistorie() } label: { Image(systemName: "chart.line.uptrend.xyaxis") }.help("Preis- und Mengenhistorie des markierten Artikels (shift-cmd-H)").disabled(z.auswahl.count != 1)
                Button { z.textsucheOffen = true } label: { Image(systemName: "text.magnifyingglass") }.help("Textsuche in der Artikelliste (cmd-F, weitersuchen cmd-G)").disabled(z.aktuelleListe.isEmpty)
            }.labelStyle(.iconOnly)
        }.controlSize(.small)
    }
}

struct ArtikelTabelle: View {
    @EnvironmentObject var z: AppZustand
    static let tagFormat: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "EE"; return f }()
    static let lesen: DateFormatter = { let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
    static func anzeige(_ s: String?) -> String {
        guard let s, let d = lesen.date(from: s) else { return s ?? "" }
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Berlin"); f.dateFormat = "dd.MM.yyyy HH:mm:ss"; return f.string(from: d)
    }
    func geld(_ e4: Int64?, _ a: Zeile) -> String { guard let e4 else { return "" }; return Geld.text(e4, z.waehrungen[a.waehrungId]).replacingOccurrences(of: " €", with: "").replacingOccurrences(of: " " + (z.waehrungen[a.waehrungId]?.code ?? "#"), with: "") }
    var body: some View {
        // Spalten wie BayWotch (Bild 049): alles zu einem Artikel in einer Zeile
        Table(z.aktuelleListe, selection: $z.auswahl) {
            Group {
                TableColumn("Merker") { (a: Zeile) in
                    HStack(spacing: 2) {
                        if a.beobachtet { Image(systemName: "eye.fill").foregroundColor(.blue).help("Beobachten") }
                        if a.istTreffer, a.gespeichertIn != nil { Image(systemName: "checkmark.circle.fill").foregroundColor(.green).help("gespeichert in \(a.gespeichertIn ?? "")") }
                        if a.beendet { Image(systemName: "flag.checkered").foregroundColor(.secondary).help("beendet") }
                    }
                }.width(44)
                TableColumn("Bild") { (a: Zeile) in
                    if let b = z.bilder.bild(a.nummer, max: 96) { Image(nsImage: b).resizable().scaledToFit().frame(width: 30, height: 22) }
                    else if let u = a.bildURL, let url = URL(string: u) { AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }.frame(width: 30, height: 22) }
                    else { Image(systemName: "photo").foregroundColor(.secondary) }
                }.width(36)
                TableColumn("Artikelname") { (a: Zeile) in Text(a.titel).lineLimit(1).help(a.titel + "\n" + a.nummer) }.width(min: 200, ideal: 380)
                TableColumn("Währung") { (a: Zeile) in Text(z.waehrungen[a.waehrungId]?.code == "EUR" ? "€" : (z.waehrungen[a.waehrungId]?.code ?? "")) }.width(32)
                TableColumn("Sofortkauf") { (a: Zeile) in Text(a.sofortE4 > 0 ? geld(a.sofortE4, a) : "").frame(maxWidth: .infinity, alignment: .trailing) }.width(76)
                TableColumn("Preis") { (a: Zeile) in Text(a.gebotE4 > 0 ? geld(a.gebotE4, a) : "").frame(maxWidth: .infinity, alignment: .trailing) }.width(76)
                TableColumn("Versand") { (a: Zeile) in Text(a.versandE4.map { geld($0, a) } ?? "").frame(maxWidth: .infinity, alignment: .trailing) }.width(60)
                TableColumn("Gesamt") { (a: Zeile) in Text(geld(a.aktuellE4 + (a.versandE4 ?? 0), a)).frame(maxWidth: .infinity, alignment: .trailing) }.width(80)
                TableColumn("Gebote") { (a: Zeile) in Text(a.gebote > 0 ? "\(a.gebote)" : "").frame(maxWidth: .infinity, alignment: .trailing) }.width(30)
                TableColumn("Restlaufzeit") { (a: Zeile) in Text(a.restzeit).frame(maxWidth: .infinity, alignment: .trailing) }.width(76)
            }
            Group {
                TableColumn("Tag") { (a: Zeile) in Text(ArtikelTabelle.lesen.date(from: a.ende).map { ArtikelTabelle.tagFormat.string(from: $0) } ?? "") }.width(30)
                TableColumn("Ende") { (a: Zeile) in Text(ArtikelTabelle.anzeige(a.ende)) }.width(132)
                TableColumn("Start") { (a: Zeile) in Text(ArtikelTabelle.anzeige(a.start)) }.width(132)
                TableColumn("Zustand") { (a: Zeile) in Text(a.zustandText) }.width(80)
                TableColumn("Typ") { (a: Zeile) in Text(a.typ) }.width(96)
                TableColumn("Notiz-Text") { (a: Zeile) in Text(a.notiz ?? "").lineLimit(1).help(a.notiz ?? "") }.width(min: 80, ideal: 140)
                TableColumn("Verkäufer") { (a: Zeile) in Text(a.verkaeufer) }.width(110)
                TableColumn("Ordner") { (a: Zeile) in Text(a.gespeichertIn ?? "") }.width(120)
                TableColumn("Artikelnummer") { (a: Zeile) in Text(a.nummer).textSelection(.enabled) }.width(105)
            }
        }
        .font(.callout)
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { nr in
            // Doppelklick: wie BayWotch-Option "Artikel bei Doppelklick im Browser öffnen" (Bild 025, an)
            z.auswahl = nr; z.oeffneBeiEbay()
        }
    }
}

// MARK: Details

struct ArtikelDetail: View {
    @EnvironmentObject var z: AppZustand
    @State private var html: String?
    @State private var extra: ArtikelExtra?
    @State private var details: DetailDaten?
    @State private var laedt = false
    @State private var zoom: Double = UserDefaults.standard.object(forKey: "beschreibung.zoom") as? Double ?? 1.0
    @AppStorage("beschreibung.lesemodus") private var lesemodus = true
    @AppStorage("details.merkmaleOffen") private var merkmaleOffen = true
    var body: some View {
        // Bei mehreren markierten Artikeln den zuletzt markierten zeigen (Wunsch Nutzer 19.11.2026)
        let zeigeNr: String? = z.auswahl.count == 1 ? z.auswahl.first : (z.zuletztMarkiert.flatMap { z.auswahl.contains($0) ? $0 : nil })
        if let nr = zeigeNr, let a = z.aktuelleListe.first(where: { $0.nummer == nr }) {
            let w = z.waehrungen[a.waehrungId]
            HStack(alignment: .top, spacing: 12) {
                ScrollView { VStack(alignment: .leading, spacing: 4) {
                    Galerie(lokal: z.bilder.bild(a.nummer, max: 500), hauptURL: a.bildURL, weitere: extra?.bilder ?? [])
                    Text(a.titel).font(.headline).lineLimit(3).frame(width: 260, alignment: .leading)
                    // Notiz direkt unter dem Artikelnamen wie BayWotch (Handbuch Kap. 7.13): Eingabefeld mit Rahmen, zwei Zeilen hoch
                    NotizFeld(nummer: a.nummer, titel: a.titel, text: a.notiz ?? "", gespeichert: !(a.istTreffer && a.gespeichertIn == nil))
                        .id(a.nummer)
                    DetailFelder(a: a, d: details ?? z.trefferDaten[a.nummer].map(DetailFelder.ausTreffer), w: w)
                    Button("Preis- und Mengenhistorie …") { z.zeigePreisMengenHistorie() }.controlSize(.small)
                }.frame(width: 270, alignment: .leading) }.frame(width: 280)
                VStack(alignment: .leading, spacing: 6) {
                    if let e = extra, !e.merkmale.isEmpty {
                        DisclosureGroup(isExpanded: $merkmaleOffen) {
                            ScrollView {
                                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                                    ForEach(Array(e.merkmale.enumerated()), id: \.offset) { _, m in
                                        GridRow {
                                            Text(m.first ?? "").foregroundColor(.secondary).frame(width: 170, alignment: .leading)
                                            Text(m.count > 1 ? m[1] : "").textSelection(.enabled)
                                        }.font(.callout)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(maxHeight: 150)
                        } label: { Text("Artikelmerkmale (\(e.merkmale.count))").font(.headline) }
                    } else {
                        Text("Weitere Bilder und Artikelmerkmale noch nicht von eBay geladen (Abgleichen oder \"Bei eBay nachladen\").")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    HStack { Text("Artikelbeschreibung").font(.headline)
                        Picker("", selection: $lesemodus) { Text("Lesemodus").tag(true); Text("Original").tag(false) }
                            .pickerStyle(.segmented).frame(width: 170).labelsHidden()
                            .help("Lesemodus: einheitliche Schrift und Größe; Original: Gestaltung des Verkäufers")
                        Spacer()
                        Button { zoom = max(0.5, zoom - 0.1); UserDefaults.standard.set(zoom, forKey: "beschreibung.zoom") } label: { Image(systemName: "textformat.size.smaller") }.buttonStyle(.borderless).help("Beschreibung kleiner")
                        Button { zoom = min(2.0, zoom + 0.1); UserDefaults.standard.set(zoom, forKey: "beschreibung.zoom") } label: { Image(systemName: "textformat.size.larger") }.buttonStyle(.borderless).help("Beschreibung größer")
                        Button(laedt ? "lädt …" : "Bei eBay nachladen") { Task { await nachladen(a.nummer) } }.controlSize(.small).disabled(laedt) }
                    if let html { HTMLAnsicht(html: html, zoom: zoom, lesemodus: lesemodus) } else { Text("Die Artikelbeschreibung wurde noch nicht geladen.").foregroundColor(.secondary); Spacer() }
                }
            }.padding()
            .id(nr)
            .task(id: nr + "|" + (a.aktualisiert ?? "")) {
                html = try? z.db?.beschreibung(nr); extra = try? z.db?.extra(nr); details = try? z.db?.details(nr)
                // Suchtreffer (Wunsch Nutzer 14.11.2026): volle Daten aus dieser Sitzung zeigen, sonst einmal automatisch von eBay laden
                if let c = z.trefferDetails[nr] {
                    if html == nil { html = c.beschreibung }
                    if extra == nil || extra!.leer { extra = c.extra }
                    if details == nil { details = DetailFelder.ausTreffer(c.treffer) }
                } else if html == nil && a.istTreffer && (a.ungespeichert || !a.vollstaendig) && !z.laeuft {
                    await nachladen(nr)
                }
            }
        } else {
            Text(z.auswahl.count > 1 ? "\(z.auswahl.count) Artikel markiert" : "Artikel auswählen").foregroundColor(.secondary)
        }
    }
    func nachladen(_ nr: String) async {
        laedt = true; defer { laedt = false }
        do {
            if let d = try await z.ebay.artikel(nr) {
                html = d.beschreibung ?? html
                if !d.extra.leer { extra = d.extra }
                let gespeichert = !(z.aktuelleListe.first { $0.nummer == nr }?.ungespeichert ?? false)
                if gespeichert { try z.db?.abgleich(d); z.aktualisiereZeilen([nr]) } else { z.trefferDetails[nr] = d }
                details = (gespeichert ? (try? z.db?.details(nr)) : nil) ?? DetailFelder.ausTreffer(d.treffer)
            } else { z.status = "Artikel \(nr) ist bei eBay nicht abrufbar (z. B. Verkäufer abwesend)" }
        } catch {
            // Wechselt die Auswahl während des Ladens, bricht SwiftUI das Laden ab; das ist kein Fehler (gemeldet 19.11.2026: rotes "Abgebrochen")
            let abgebrochen = error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled
            if !abgebrochen { z.fehler = error.localizedDescription }
        }
        z.apiHeute = z.db?.apiAufrufeHeute() ?? z.apiHeute
    }
}

/// Felder der Artikeldetails in der Reihenfolge von BayWotch (Bild vom Nutzer 10.11.2026).
/// Nicht angezeigt, weil die eBay Browse API sie nicht liefert (Datentyp Item, geprüft 10.11.2026): Höchstbietender,
/// Besucherzähler, Gebühren. Unklar und daher noch offen: Laufzeit in Klammern, Verkaufsoptionen, Versand nach.
struct DetailFelder: View {
    let a: Zeile
    let d: DetailDaten?
    let w: Waehrung?
    static func ausTreffer(_ t: Treffer) -> DetailDaten {
        var x = DetailDaten()
        x.mengeGesamt = t.mengeGesamt; x.mengeVerkauft = t.verkauft; x.ort = t.ort
        x.land = t.land.flatMap { Locale(identifier: "de_DE").localizedString(forRegionCode: $0) }
        x.kategorie1 = t.kategoriePfad?.replacingOccurrences(of: "|", with: "/")
        x.posten = t.posten; x.verkaeuferPunkte = t.verkaeuferBewertung; x.verkaeuferProzent = t.verkaeuferProzent
        x.versandNach = t.versandNach
        x.verkaufsoptionen = Datenbank.verkaufsoptionen(fett: nil, hervor: nil, rahmen: nil, top: nil, startseite: nil, premium: nil, galerie: nil,
            bilder: nil, xxl: nil, bilderschau: nil, sofortNeu: nil, vorlage: nil, preisvorschlag: nil, kaufoptionen: t.kaufoptionen, bilderApi: nil, mindestpreis: nil)
        return x
    }
    var festpreis: Bool { !a.kaufoptionen.uppercased().contains("AUCTION") }
    /// Wie BayWotch Bild 171 "35T 20:50:17 (31T)": tatsächliche Laufzeit, in Klammern die geplante (ursprüngliches Ende origin_end
    /// minus Start, belegt an Artikel <Artikelnummer>: 21.07. bis 21.08. = 31 Tage). Klammer nur, wenn das Ende sich verschoben hat
    /// (Bild 044: Auktion "7T" ohne Klammer).
    var laufzeit: String {
        let f = ArtikelTabelle.lesen
        guard let s = a.start.flatMap({ f.date(from: $0) }), let e = f.date(from: a.ende), e > s else { return "" }
        let sek = Int(e.timeIntervalSince(s))
        let t = sek % 86400 == 0 ? "\(sek / 86400)T" : String(format: "%dT %02d:%02d:%02d", sek / 86400, (sek % 86400) / 3600, (sek % 3600) / 60, sek % 60)
        guard let g = d?.geplantesEnde.flatMap({ f.date(from: $0) }), g > s, abs(g.timeIntervalSince(e)) > 60 else { return t }
        return t + " (\(Int((g.timeIntervalSince(s) / 86400).rounded()))T)"
    }
    var verkaeufer: String {
        var t = a.verkaeufer
        var teile: [String] = []
        if let p = d?.verkaeuferPunkte { teile.append(String(p)) }
        if let q = d?.verkaeuferProzent { teile.append(String(format: "%.1f %%", q).replacingOccurrences(of: ".", with: ",")) }
        if !teile.isEmpty { t += " (" + teile.joined(separator: " | ") + ")" }
        return t
    }
    var zeilen: [(String, String)] {
        func g(_ e4: Int64?) -> String { guard let e4, e4 > 0 else { return "" }; return Geld.text(e4, w) }
        return [
            ("Artikelnummer", a.nummer),
            ("Auktionstyp", a.typ),
            ("Aktuelles Gebot", g(a.gebotE4)),
            ("Startpreis", g(d?.startpreisE4)),
            ("Sofortkauf", g(a.sofortE4)),
            ("Gebote", festpreis ? "" : String(a.gebote)),
            ("Angebotene Stückzahl", d?.mengeGesamt.map(String.init) ?? ""),
            ("Verkaufte Stückzahl", d?.mengeVerkauft.map(String.init) ?? ""),
            ("Start", ArtikelTabelle.anzeige(a.start)),
            ("Laufzeit", laufzeit),
            ("Endet", ArtikelTabelle.anzeige(a.ende)),
            ("Restlaufzeit", (d?.endeAngenommen ?? false) ? "Beendet (nur angenommen, eBay liefert den Artikel nicht mehr)" : a.restzeit),
            ("Verkäufer", verkaeufer),
            ("Verkaufsoptionen", d?.verkaufsoptionen ?? ""),
            ("Versand nach", d?.versandNach ?? ""),
            ("Land", d?.land ?? ""),
            ("eBay Seite", d?.seite ?? ""),
            ("Ort", d?.ort ?? ""),
            ("Versandkosten", a.x.versandCode == -3 ? "keine, nur Abholung" : (a.versandE4.map { Geld.text($0, w) } ?? "")),
            ("1. Kategorie", d?.kategorie1 ?? ""),
            ("Zustand", a.zustandText),
            ("Posten", (d?.posten ?? 0) > 1 ? String(d!.posten!) : ""),
            ("Gespeichert in", a.gespeichertIn ?? "nicht gespeichert"),
            ("Zuletzt aktualisiert", a.aktualisiert ?? ""),
        ]
    }
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
            ForEach(Array(zeilen.enumerated()), id: \.offset) { _, z in
                GridRow(alignment: .top) {
                    Text(z.0 + ":").fontWeight(.semibold).frame(width: 112, alignment: .leading)
                    Text(z.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.font(.caption)
            }
        }.frame(width: 262, alignment: .leading)
    }
}

/// Bildergalerie wie bei eBay: Hauptbild plus weitere Bilder, Blättern mit Pfeilen oder Vorschaubildern.
/// Doppelklick öffnet das Bild in voller Größe im Browser.
struct Galerie: View {
    let lokal: NSImage?
    let hauptURL: String?
    let weitere: [String]
    @State private var index = 0
    var anzahl: Int { 1 + weitere.count }
    /// eBay-Bildadressen enden auf s-l<Pixel>; für die Anzeige reicht eine kleinere Fassung.
    static func groesse(_ u: String, _ px: Int) -> String {
        u.replacingOccurrences(of: #"s-l\d+"#, with: "s-l\(px)", options: .regularExpression)
    }
    var body: some View {
        VStack(spacing: 4) {
            bild(index, 500).frame(width: 260, height: 220)
                .onTapGesture(count: 2) { if let u = url(index, 1600), let x = URL(string: u) { NSWorkspace.shared.open(x) } }
                .help(anzahl > 1 ? "Doppelklick: Bild groß im Browser" : "")
            if anzahl > 1 {
                HStack {
                    Button { index = (index + anzahl - 1) % anzahl } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless).help("Vorheriges Bild")
                    Text("Bild \(index + 1) von \(anzahl)").font(.caption)
                    Button { index = (index + 1) % anzahl } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless).help("Nächstes Bild")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(0..<anzahl, id: \.self) { i in
                            bild(i, 140).frame(width: 40, height: 40).clipped()
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(i == index ? Color.accentColor : Color.clear, lineWidth: 2))
                                .onTapGesture { index = i }
                        }
                    }
                }.frame(width: 260, height: 44)
            }
        }.frame(width: 260)
    }
    func url(_ i: Int, _ px: Int) -> String? {
        if i == 0 { return hauptURL.map { Galerie.groesse($0, px) } }
        return Galerie.groesse(weitere[i - 1], px)
    }
    @ViewBuilder func bild(_ i: Int, _ px: Int) -> some View {
        if i == 0, let l = lokal { Image(nsImage: l).resizable().scaledToFit() }
        else if let u = url(i, px), let x = URL(string: u) { AsyncImage(url: x) { $0.resizable().scaledToFit() } placeholder: { ProgressView() } }
        else { Text("Kein Bild").foregroundColor(.secondary) }
    }
}

/// Zeigt die Artikelbeschreibung ohne JavaScript an.
/// Lesemodus (Standard, Wunsch Nutzer 09.11.2026): Schriftart, Schriftgröße, Farben, feste Breiten und Hintergründe der
/// Händlervorlagen werden überschrieben, damit jede Beschreibung gleich aussieht; Text, Absätze, Listen, Tabellen und Bilder bleiben.
/// Original: Gestaltung des Verkäufers, Vorlagen mit eigenem Layout auf 80 % verkleinert.
struct HTMLAnsicht: NSViewRepresentable {
    let html: String
    var zoom: Double = 1.0
    var lesemodus = false
    /// Beschreibungen mit eigenem eBay-Layout (feste Breiten, Tabellen, eigene Schriftgrößen) werden verkleinert,
    /// damit sie in das Feld passen; einfacher Text wird mit etwas größerer Standardschrift gezeigt (Wunsch Nutzer 08.11.2026).
    static func hatLayout(_ h: String) -> Bool {
        let l = h.lowercased()
        return l.contains("<table") || l.contains("width:") || l.contains("width=") || l.contains("font-size") || l.contains("<style")
    }
    static let leseStil = """
        <style>*{font-family:-apple-system,Helvetica,sans-serif!important;font-size:15px!important;line-height:1.45!important;color:#222!important;\
        background-color:transparent!important;background-image:none!important;max-width:100%!important;\
        letter-spacing:normal!important;text-align:left!important;float:none!important;position:static!important;\
        text-shadow:none!important;border-color:#ddd!important}\
        html,body{background:#fff!important;margin:8px!important;padding:0!important}\
        *:not(img){width:auto!important;min-width:0!important;height:auto!important;min-height:0!important}\
        input,button,select{display:none!important}\
        svg{width:1.2em!important;height:1.2em!important;vertical-align:middle!important}\
        h1,h2,h3,h4,h5{font-size:17px!important;font-weight:600!important;margin:12px 0 4px!important}\
        b,strong{font-weight:600!important}\
        img{max-width:100%!important;height:auto!important;margin:6px 0}\
        table{border-collapse:collapse!important}td,th{padding:2px 6px!important;vertical-align:top!important}</style>
        """
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        let w = WKWebView(frame: .zero, configuration: c)
        // Beschreibungen sind für hellen Hintergrund gestaltet (z. B. Schrift rgb(51,51,51)); im dunklen Modus sonst unlesbar.
        w.appearance = NSAppearance(named: .aqua)
        return w
    }
    func updateNSView(_ v: WKWebView, context: Context) {
        let layout = HTMLAnsicht.hatLayout(html)
        v.pageZoom = (lesemodus ? 1.0 : (layout ? 0.8 : 1.0)) * zoom
        let stil = "<style>html,body{background:#fff;color:#222;font-family:-apple-system,Helvetica,sans-serif;font-size:15px;line-height:1.45}</style>"
        // Externe Stylesheets der Händlervorlagen werden entfernt: Bei manchen (Test 08.11.2026: <Artikelnummer>, <Artikelnummer>)
        // blieb die Beschreibung sonst weiß. Inline-Formatierungen bleiben erhalten.
        var text = html.replacingOccurrences(of: #"<link[^>]*stylesheet[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
        if lesemodus {
            // Eigene Stilblöcke der Vorlagen entfernen (können sonst mit höherer Priorität gewinnen); Inline-Angaben überschreibt leseStil.
            text = text.replacingOccurrences(of: #"<style[^>]*>[\s\S]*?</style>"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        let inhalt = (lesemodus ? HTMLAnsicht.leseStil : stil) + text
        if context.coordinator.letztes != inhalt { context.coordinator.letztes = inhalt; v.loadHTMLString(inhalt, baseURL: nil) }
    }
    func makeCoordinator() -> K { K() }
    final class K { var letztes: String? }
}

enum ProtokollReiter: String, CaseIterable, Identifiable { case alle = "Alle", kritisch = "Fehler und Warnungen", abrufe = "eBay-Abrufe"; var id: String { rawValue } }

/// Ereignisprotokoll mit drei Reitern (Wunsch Nutzer 14.11.2026: alles im Ereignisprotokoll statt eigenem Onlinemonitor)
struct Protokoll: View {
    @EnvironmentObject var z: AppZustand
    @Binding var offen: Bool
    @State var reiter: ProtokollReiter
    init(offen: Binding<Bool>, reiter: ProtokollReiter = .alle) { _offen = offen; _reiter = State(initialValue: reiter) }

    /// Fehler und Warnungen: eBay-Fehler, Fehler, abgebrochene oder fehlgeschlagene Läufe, fehlende Kategorien, nicht abrufbare Artikel
    static func kritisch(_ art: String, _ text: String) -> Bool {
        if art == "eBay-Fehler" || art == "Fehler" { return true }
        let t = text.lowercased()
        return ["fehlgeschlagen", "abgebrochen", "fehlender kategorie", "mit fehler", "artikel bei ebay nicht abrufbar"].contains { t.contains($0) }
            || ["[1-9]\\d* fehler", "[1-9]\\d* nicht abrufbar"].contains { t.range(of: $0, options: .regularExpression) != nil }
    }

    var body: some View {
        let heute = z.db?.apiAufrufeHeute() ?? 0, fehlerHeute = z.db?.apiFehlerHeute() ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Ereignisprotokoll").font(.headline)
                Spacer()
                Text("Heute: \(EUR.n(heute)) eBay-Abrufe, davon \(EUR.n(fehlerHeute)) Fehler").font(.callout).foregroundColor(fehlerHeute > 0 ? .red : .secondary)
            }
            Picker("", selection: $reiter) { ForEach(ProtokollReiter.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 460)
            if reiter == .abrufe {
                List(Array((z.db?.apiAufrufe() ?? []).enumerated()), id: \.offset) { _, a in
                    let ok = (200..<300).contains(a.2)
                    HStack {
                        Text(a.0).frame(width: 140, alignment: .leading)
                        Text(EbayClient.klartext(a.1)).frame(width: 140, alignment: .leading)
                        Text(EbayClient.statusText(a.2)).foregroundColor(ok ? .primary : .red)
                    }.font(.caption)
                }.frame(width: 900, height: 460)
                Text("Die letzten 500 Abrufe. Artikel mit 404 (bei eBay nicht mehr abrufbar) behandelt der Abgleich selbst; sie stehen als Hinweis unter \"Alle\".")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                let l = (z.db?.ereignisse(limit: 1000) ?? []).filter { reiter == .alle || Protokoll.kritisch($0.1, $0.2) }
                List(Array(l.enumerated()), id: \.offset) { _, e in
                    HStack(alignment: .top) {
                        Text(e.0).frame(width: 130, alignment: .leading)
                        Text(e.1).frame(width: 110, alignment: .leading)
                        Text(e.2).textSelection(.enabled)
                    }.font(.caption).foregroundColor(Protokoll.kritisch(e.1, e.2) ? .red : .primary)
                }.frame(width: 900, height: 460)
            }
            HStack { Spacer(); Button("Schließen") { offen = false }.keyboardShortcut(.defaultAction) }
        }.padding()
    }
}


/// Klick in den leeren Bereich der Ordnerliste hebt die Auswahl auf (Wunsch Nutzer 14.11.2026).
/// Die SwiftUI-Liste meldet solche Klicks nicht; deshalb prüft ein lokaler Ereignis-Beobachter, ob ein Mausklick in der
/// Ordnerliste (NSOutlineView) auf keine Zeile fällt.
@MainActor enum LeerKlick {
    private static var eingerichtet = false
    static func einrichten(_ z: AppZustand) {
        guard !eingerichtet else { return }
        eingerichtet = true
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak z] e in
            guard let fenster = e.window, fenster.sheetParent == nil, !(fenster is NSPanel), let inhalt = fenster.contentView,
                  let getroffen = inhalt.hitTest(inhalt.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow) else { return e }
            // Klick auf einen Rollbalken ist kein Klick in die leere Fläche (Fehler gemeldet 19.11.2026: Rollen im Ordnerbaum
            // hob die Ordnerauswahl auf, die Artikelliste wurde leer)
            var r: NSView? = getroffen
            while let x = r { if x is NSScroller { return e }; r = x.superview }
            // Die Liste selbst oder ihr Rollbereich (unterhalb der letzten Zeile trifft der Klick oft nur den Rollbereich)
            var v: NSView? = getroffen, liste: NSOutlineView?
            while let x = v, liste == nil {
                if let o = x as? NSOutlineView { liste = o }
                else if let sv = x as? NSScrollView, let o = sv.documentView as? NSOutlineView { liste = o }
                v = x.superview
            }
            // Rand des Rollbalkens auch dann, wenn macOS ihn gerade ausgeblendet hat (16 Punkte am rechten Rand)
            if let sv = liste?.enclosingScrollView {
                let p = sv.convert(e.locationInWindow, from: nil)
                if sv.bounds.contains(p), p.x > sv.bounds.width - 16 { return e }
            }
            if let liste, liste.row(at: liste.convert(e.locationInWindow, from: nil)) < 0 {
                DispatchQueue.main.async { z?.keinOrdner() }
            }
            return e
        }
    }
}


// Notizfeld in den Artikeldetails: direkt bearbeitbar, speichert bei Eingabe, beim Verlassen des Felds oder beim Artikelwechsel
struct NotizFeld: View {
    @EnvironmentObject var z: AppZustand
    let nummer: String
    let titel: String
    let text: String
    let gespeichert: Bool
    @State private var eingabe = ""
    @State private var geladen = false
    @State private var basis = ""
    @FocusState private var fokus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("Notiz").fontWeight(.semibold)
                Spacer(minLength: 0)
                Text("\(eingabe.count)/255").foregroundColor(.secondary).monospacedDigit()
                Button { speichern(); z.bearbeiteNotiz(nummer) } label: { Label("Notiz im eigenen Fenster bearbeiten", systemImage: "square.and.pencil").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless).help("Notiz im eigenen Fenster bearbeiten").disabled(!gespeichert)
            }.font(.caption)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $eingabe)
                    .font(.callout)
                    .focused($fokus)
                    .disabled(!gespeichert)
                if eingabe.isEmpty {
                    Text(gespeichert ? "Notiz eingeben" : "Erst speichern, dann Notiz möglich")
                        .font(.callout).foregroundColor(.secondary).padding(.leading, 6).allowsHitTesting(false)
                }
            }
            .frame(height: 40)
            .eingabeFlaeche(fokus: fokus)
            .help("Notiz erfassen oder ändern (höchstens 255 Zeichen). Gespeichert wird beim Verlassen des Felds oder beim Wechsel des Artikels.")
            .onChange(of: eingabe) { _, neu in if neu.count > 255 { eingabe = String(neu.prefix(255)) } }
            .onChange(of: fokus) { _, f in if !f { speichern() } }
        }
        .frame(width: 260, alignment: .leading)
        .onAppear { if !geladen { eingabe = text; basis = text; geladen = true } }
        .onChange(of: text) { _, neu in if !fokus { eingabe = neu; basis = neu } }
        .onDisappear { speichern() }
    }
    private func speichern() {
        guard geladen, gespeichert, eingabe != basis else { return }
        basis = eingabe
        z.speichereNotiz(nummer, eingabe)
    }
}
