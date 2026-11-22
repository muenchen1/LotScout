import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: Eingabemaske (wie BayWotch Bild 220, ohne Voranalyse: Wunsch Nutzer 14.11.2026)

struct StatistikAnsicht: View {
    @EnvironmentObject var z: AppZustand
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Über diese Eingabemaske werden die Artikel ausgewählt, die in der Statistik ausgewertet werden sollen.").font(.caption).foregroundColor(.secondary)
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Zeitraum")
                        Picker("", selection: $z.statOptionen.zeitraum) { ForEach(StatZeitraum.allCases) { Text($0.rawValue).tag($0) } }
                            .labelsHidden().frame(width: 180)
                        Button { z.statOptionen.zeitraum = .alle } label: { Image(systemName: "eraser") }.buttonStyle(.borderless).help("Zeitraum zurücksetzen (Alle)")
                    }
                    if z.statOptionen.zeitraum == .eigener {
                        HStack(spacing: 6) {
                            DatePicker("von", selection: $z.statOptionen.von, displayedComponents: .date)
                            DatePicker("bis", selection: $z.statOptionen.bis, displayedComponents: .date)
                        }.frame(width: 330)
                    }
                    Text("Auswahl").bold().padding(.top, 4)
                    Picker("", selection: $z.statAuswahl) { ForEach(StatistikAuswahl.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.radioGroup).labelsHidden()
                    if z.statAuswahl == .preisgruppe {
                        // Auswahl Preisgruppe (15.11.2026): alle Artikel der Gruppe, egal in welchem Ordner
                        Picker("Preisgruppe", selection: $z.statGruppeId) {
                            Text("bitte wählen").tag(Int64(0))
                            ForEach(z.preisgruppen.filter { $0.anzahl > 0 }) { g in Text("\(g.name) (\(g.anzahl))").tag(g.id) }
                        }.frame(width: 300)
                        .onAppear { if z.preisgruppen.isEmpty { z.ladePreisgruppen() } }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Button { z.starteStatistik() } label: { Label("Statistik starten", systemImage: "chart.bar") }
                        .controlSize(.large).help("Statistik für die gewählte Auswahl berechnen")
                    Text("Filter").bold().padding(.top, 8)
                    Toggle("Nur beendete Artikel", isOn: $z.statNurBeendete)
                    Toggle("Nur erfolgreiche Artikel", isOn: $z.statNurErfolgreiche)
                    Toggle("Gelöschte u. ignorierte ausschließen", isOn: $z.statOhneGeloeschte)
                    Toggle("Transaktionen nutzen, anstatt Verkaufshistorie", isOn: $z.statOptionen.transaktionen).padding(.top, 8)
                        .help("Verkaufszeitpunkte von Festpreis-Angeboten aus den gespeicherten Transaktionen (Kaufdatum) nehmen")
                }
            }.toggleStyle(.checkbox)
        }.font(.caption)
    }
}

// MARK: Ergebnisfenster

struct StatistikFenster: View {
    @EnvironmentObject var z: AppZustand
    let e: StatistikErgebnis
    @State private var reiter = "Gesamt"
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Statistik: \(e.titel)").font(.headline)
                Spacer()
                Button { exportieren() } label: { Label("Exportieren…", systemImage: "square.and.arrow.up") }
                    .help("Statistik als Excel-Datei speichern (ein Tabellenblatt je Reiter, Zahlen zum Weiterrechnen)")
                Button("Schließen") { z.statErgebnis = nil }.keyboardShortcut(.cancelAction)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(["Gesamt"] + e.tabellen.map(\.id), id: \.self) { r in
                        Button { reiter = r } label: {
                            Text(r).font(.callout).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 5).fill(reiter == r ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08)))
                                .fontWeight(reiter == r ? .semibold : .regular)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Divider()
            if reiter == "Gesamt" { ScrollView { GesamtAnsicht(e: e).padding(8) } }
            else if let t = e.tabellen.first(where: { $0.id == reiter }) { TabellenReiter(t: t, schnitt: e.gesamt.schnitt).id(t.id) }
        }.padding().frame(width: 1240, height: 880)
    }

    func exportieren() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
        p.nameFieldStringValue = "LotScout_Statistik_" + String(Datenbank.jetzt.prefix(10)) + ".xlsx"
        p.message = "Statistik als Excel-Datei speichern"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try StatistikExport.schreibe(e, nach: url); z.status = "Statistik exportiert: \(url.path)" }
        catch { z.fehler = "Export fehlgeschlagen: \(error.localizedDescription)" }
    }
}

struct Abschnitt<Inhalt: View>: View {
    let titel: String
    @ViewBuilder var inhalt: Inhalt
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titel).font(.title3).bold().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 3)
                .background(Color.secondary.opacity(0.18))
            inhalt
        }.padding(.bottom, 10)
    }
}

struct GesamtAnsicht: View {
    let e: StatistikErgebnis
    var body: some View {
        let g = e.gesamt
        VStack(alignment: .leading, spacing: 6) {
            Abschnitt(titel: "Gesamtzahlen") {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 4) {
                    GridRow { Text(""); Text("Angebote gesamt"); Text("Erfolgreiche Angebote"); Text("Erfolgsquote Angebote"); Text("Gesamte Stückzahl"); Text("Verkaufte Stückzahl"); Text("Erfolgsquote Stückzahl"); Text("Durchschn. Vk-Preis"); Text("Umsatz") }.font(.caption).bold()
                    GridRow { Text("Gesamt").bold(); Text(EUR.n(g.angebote)); Text(EUR.n(g.erfolgreich)); Text(EUR.p(g.erfolgsquote)); Text(EUR.n(g.stueckGesamt)); Text(EUR.n(g.vkStueck)); Text(EUR.p(g.quoteStueck)); Text(EUR.t(g.schnitt)); Text(EUR.t(g.umsatz)).bold() }
                }
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                    GridRow { Text("Summe laufender Angebote"); Text(EUR.t(e.summeLaufend)); Text("Anzahl laufender Angebote"); Text(EUR.n(e.laufend)) }
                    GridRow { Text("Umsatz bei laufenden Angeboten"); Text(EUR.t(e.umsatzLaufend)); Text("Anzahl laufender Angebote mit Geboten"); Text(EUR.n(e.laufendMitGeboten)) }
                    GridRow { Text("Summe aller Angebote"); Text(EUR.t(e.summeAlle)); Text("Anzahl beendeter Angebote"); Text(EUR.n(e.beendet)) }
                    GridRow { Text("Summe nicht erfolgreicher Angebote"); Text(EUR.t(e.summeNichtErfolgreich)); Text("Anzahl nicht erfolgreicher Angebote"); Text(EUR.n(e.nichtErfolgreich)) }
                    GridRow { Text("Summe Reststückzahl erfolgreicher Angebote"); Text(EUR.t(e.summeRest)); Text("Anzahl Reststückzahl erfolgreicher Angebote"); Text(EUR.n(e.restStueck)) }
                    GridRow { Text("Summe Versandkosten aller Angebote"); Text(EUR.t(e.versandAlle)); Text("Anzahl nicht verkaufter Stückzahl gesamt"); Text(EUR.n(e.nichtVerkauftStueck)) }
                    GridRow { Text("Varianten-Umsatz-Toleranz"); Text("(\(EUR.p(g.umsatz == 0 ? 0 : e.toleranz / g.umsatz))) " + EUR.t(e.toleranz)); Text("Anzahl nicht vorrätiger Angebote"); Text(EUR.n(e.nichtVorraetig)) }
                    GridRow { Text(""); Text(""); Text("Verkaufshistorie-Genauigkeitsquote"); Text(EUR.p(e.genauigkeitHistorie)) }
                }.font(.callout)
                Text("Erfolgreich ist ein Angebot, wenn mindestens ein Stück verkauft wurde. Preise in Euro, Fremdwährungen über den gespeicherten Umrechnungskurs. Die Varianten-Umsatz-Toleranz zeigt, um wie viel der Umsatz von Varianten-Angeboten höher wäre, wenn mit dem höchsten statt dem niedrigsten Variantenpreis gerechnet würde. Die Verkaufshistorie-Genauigkeitsquote ist der Anteil der verkauften Stückzahl, der direkt aus gespeicherten Daten stammt.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Abschnitt(titel: "Preise") {
                Grid(alignment: .trailing, horizontalSpacing: 22, verticalSpacing: 4) {
                    GridRow { Text(""); ForEach(e.preise.indices, id: \.self) { Text(e.preise[$0].name).bold() } }
                    zeile("Durchschnitt") { EUR.t($0.schnitt) }
                    zeile("Höchster") { EUR.t($0.werte.max()) }
                    zeile("Niedrigster") { EUR.t($0.werte.min()) }
                    zeile("Häufigster") { r in r.haeufigster.map { "(\($0.1)x) " + EUR.t($0.0) } ?? "" }
                    zeile("Median") { EUR.t($0.median) }
                    zeile("Standardabweichung") { EUR.t($0.streuung) }
                    zeile("Anzahl Angebote") { EUR.n($0.angebote) }
                    zeile("Stückzahl") { EUR.n($0.werte.count) }
                    zeile("Summe") { EUR.t($0.werte.reduce(0, +)) }
                }.font(.callout)
                Text("Alle Werte beziehen sich auf verkaufte Stückzahlen. Median: mittlerer Wert der sortierten Reihe. Standardabweichung: Streuung um den Durchschnitt.").font(.caption).foregroundColor(.secondary)
            }
            if let p = e.pg {
                // Abschnitt Preisgruppen (15.11.2026, StatistikPreisgruppen.swift)
                Abschnitt(titel: "Preisgruppen") {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                        GridRow { Text("Artikel mit Preisgruppe"); Text("\(EUR.n(p.mitGruppe)) von \(EUR.n(p.artikel)) (\(EUR.p(p.artikel == 0 ? 0 : Double(p.mitGruppe) / Double(p.artikel))))"); Text("Preisgruppen"); Text(EUR.n(p.gruppen)) }
                        GridRow { Text("Artikel mit Vergleichspreis"); Text(EUR.n(p.mitVergleich)); Text("Fremdwährung ohne Kurs (nicht gerechnet)"); Text(EUR.n(p.ohneKurs)) }
                        GridRow { Text("Verkaufte Stück mit Vergleichspreis"); Text(EUR.n(p.stueckMitVergleich)); Text("ø Ersparnis je Stück"); Text(p.ersparnisSchnitt.map(EUR.p) ?? "") }
                        GridRow { Text("Ersparnis auf die Summe"); Text(p.ersparnisGesamt.map(EUR.p) ?? ""); Text("Median Ersparnis"); Text(p.ersparnisMedian.map(EUR.p) ?? "") }
                        GridRow { Text("Verkaufte Stück mit Max-Gebot"); Text(EUR.n(p.stueckMitMax)); Text("davon zu oder unter Max-Gebot"); Text(p.stueckMitMax == 0 ? "" : "\(EUR.n(p.stueckZuMax)) (\(EUR.p(Double(p.stueckZuMax) / Double(p.stueckMitMax))))") }
                    }.font(.callout)
                    Text("Ersparnis je verkauftem Stück: 1 minus Verkaufspreis geteilt durch Vergleichspreis (ohne Versand, in Euro). Ersparnis auf die Summe: 1 minus Summe der Verkaufspreise geteilt durch Summe der Vergleichspreise. Zu oder unter Max-Gebot: Verkaufspreis höchstens so hoch wie das Max-Gebot des Artikels. Einzelheiten je Gruppe im Reiter Preisgruppen.")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Abschnitt(titel: "Zeitraum") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                    GridRow { Text("Zeitspanne der ausgewerteten Angebote (Start bis Ende)").bold(); Text(zeitspanne) }
                    GridRow { Text("Ausgewählter Betrachtungszeitraum").bold(); Text(e.zeitraumText) }
                }.font(.callout)
            }
            Abschnitt(titel: "Gebote") {
                Grid(alignment: .trailing, horizontalSpacing: 22, verticalSpacing: 4) {
                    GridRow { Text(""); Text("Gesamt"); Text("Durchschnitt gesamt"); Text("Durchschnitt erfolgreich"); Text("Höchste Anzahl") }.font(.caption).bold()
                    ForEach(e.gebote.indices, id: \.self) { i in
                        let r = e.gebote[i]
                        GridRow { Text(r.0).bold().gridColumnAlignment(.leading); Text(EUR.n(r.1)); Text(EUR.n(r.2)); Text(EUR.n(r.3)); Text(EUR.n(r.4)) }
                    }
                }.font(.callout)
            }
            Abschnitt(titel: "Währungen") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                    GridRow { Text("Einbezogene Währungen").bold(); Text(e.waehrungen.joined(separator: ", ")) }
                    GridRow { Text("Unpassende Währungen").bold(); Text(EUR.n(e.unpassend)) }
                }.font(.callout)
                Text("Unpassend: Fremdwährung ohne gespeicherten Umrechnungskurs; diese Beträge sind nicht in Euro umgerechnet. Ein erneuter Abgleich mit eBay holt den Kurs nach.").font(.caption).foregroundColor(.secondary)
            }
            Abschnitt(titel: "BayWotch Merkmale") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                    ForEach(e.merkmale.indices, id: \.self) { i in GridRow { Text(e.merkmale[i].0).bold(); Text(EUR.n(e.merkmale[i].1)) } }
                }.font(.callout)
            }
            Abschnitt(titel: "Begriffe") {
                Text("Angebot und Stückzahl: Ein Angebot hat eine eBay-Artikelnummer und kann je nach Format mehrere Stück enthalten. Erfolgsquote Angebote: erfolgreiche Angebote geteilt durch alle Angebote. Erfolgsquote Stückzahl: verkaufte Stückzahl geteilt durch angebotene Stückzahl. In den Tabellen der übrigen Reiter zählen die Spalten Verkauf Stückzahl, Umsatz, Durchschnitt und Sofortkäufe nach dem Verkaufszeitpunkt, die übrigen Spalten nach dem Angebot.")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    var zeitspanne: String {
        guard let a = e.zeitVon, let b = e.zeitBis else { return "" }
        return "Von \(StatZeit.zeit.string(from: a)) bis \(StatZeit.zeit.string(from: b)) (\(StatZeit.tageZwischen(a, b)) Tage)"
    }
    @ViewBuilder func zeile(_ titel: String, _ w: @escaping (Preisreihe) -> String) -> some View {
        GridRow { Text(titel).bold().gridColumnAlignment(.leading); ForEach(e.preise.indices, id: \.self) { Text(w(e.preise[$0])) } }
    }
}

// MARK: Tabellen-Reiter

struct StatSpalte {
    let titel: String; let breite: CGFloat
    let text: (StatWert) -> String
    let wert: ((StatWert) -> Double)?
}

enum StatSpalten {
    static func liste(_ t: StatTabelle) -> [StatSpalte] {
        var s: [StatSpalte] = [StatSpalte(titel: t.kopf, breite: t.art == .torten ? 300 : 170, text: { $0.name }, wert: nil)]
        for (i, k) in t.extraKoepfe.enumerated() {
            // Zusatzspalten mit Zahlenwert (z. B. Reiter Preisgruppen) lassen sich nach der Zahl sortieren
            let zahl = i < t.extraArten.count && t.extraArten[i] != "t"
            s.append(StatSpalte(titel: k, breite: 110, text: { $0.extra.count > i ? $0.extra[i] : "" },
                                wert: zahl ? { w in (w.extraZahl.count > i ? w.extraZahl[i] : nil) ?? -Double.greatestFiniteMagnitude } : nil))
        }
        s += [
            StatSpalte(titel: "Verkauf Stückzahl", breite: 66, text: { EUR.n($0.vkStueck) }, wert: { Double($0.vkStueck) }),
            StatSpalte(titel: "Umsatz", breite: 100, text: { EUR.t($0.umsatz) }, wert: { $0.umsatz }),
            StatSpalte(titel: "Durchschnitt", breite: 90, text: { EUR.t($0.schnitt) }, wert: { $0.schnitt }),
            StatSpalte(titel: "Sofortkäufe", breite: 64, text: { EUR.n($0.sofort) }, wert: { Double($0.sofort) }),
            StatSpalte(titel: "Anteil Angebote", breite: 70, text: { EUR.p2($0.anteil) }, wert: { $0.anteil }),
            StatSpalte(titel: "Angebote gesamt", breite: 64, text: { EUR.n($0.angebote) }, wert: { Double($0.angebote) }),
            StatSpalte(titel: "Erfolgreiche Angebote", breite: 70, text: { EUR.n($0.erfolgreich) }, wert: { Double($0.erfolgreich) }),
            StatSpalte(titel: "Erfolgsquote Angebote", breite: 72, text: { EUR.p2($0.erfolgsquote) }, wert: { $0.erfolgsquote }),
            StatSpalte(titel: "Stückzahl gesamt", breite: 64, text: { EUR.n($0.stueckGesamt) }, wert: { Double($0.stueckGesamt) }),
            StatSpalte(titel: "Verkauf Stückzahl (Angebote)", breite: 74, text: { EUR.n($0.stueckVerkauft) }, wert: { Double($0.stueckVerkauft) }),
            StatSpalte(titel: "Erfolgsquote Stückzahl", breite: 72, text: { EUR.p2($0.quoteStueck) }, wert: { $0.quoteStueck }),
            StatSpalte(titel: "Gebote Angebote", breite: 60, text: { EUR.n($0.gebote) }, wert: { Double($0.gebote) }),
            StatSpalte(titel: "Gesamtumsatz Angebote", breite: 104, text: { EUR.t($0.umsatzAngebote) }, wert: { $0.umsatzAngebote }),
            StatSpalte(titel: "Durchschnitt Angebote", breite: 94, text: { EUR.t($0.schnittAngebote) }, wert: { $0.schnittAngebote }),
        ]
        return s
    }
}

struct TabellenReiter: View {
    let t: StatTabelle
    let schnitt: Double
    @State private var spalte = -1
    @State private var absteigend = false
    var body: some View {
        VSplitView {
            tabelle.frame(minHeight: 140, idealHeight: 250)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !t.infos.isEmpty {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 3) {
                            ForEach(t.infos.indices, id: \.self) { i in GridRow { Text(t.infos[i].0).bold(); Text(t.infos[i].1) } }
                        }.font(.callout)
                    }
                    StatDiagramme(t: t, schnitt: schnitt)
                    if !t.hinweis.isEmpty { Text(t.hinweis).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 200)
        }
    }

    var sortiert: [StatWert] {
        let sp = StatSpalten.liste(t)
        guard spalte >= 0, spalte < sp.count else { return t.zeilen }
        let s = sp[spalte]
        let r: [StatWert]
        if let w = s.wert { r = t.zeilen.sorted { w($0) < w($1) } }
        else if spalte == 0 && t.art != .torten && t.art != .seiten { r = t.zeilen.sorted { $0.ordnung < $1.ordnung } }
        else { r = t.zeilen.sorted { s.text($0).localizedStandardCompare(s.text($1)) == .orderedAscending } }
        return absteigend ? r.reversed() : r
    }

    var tabelle: some View {
        let sp = StatSpalten.liste(t)
        let zeilen = sortiert
        return GeometryReader { geo in ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section(header:
                    HStack(spacing: 0) {
                        ForEach(sp.indices, id: \.self) { i in
                            Button { if spalte == i { absteigend.toggle() } else { spalte = i; absteigend = sp[i].wert != nil } } label: {
                            HStack(spacing: 2) {
                                Text(sp[i].titel).font(.caption2).bold().lineLimit(2).multilineTextAlignment(i == 0 ? .leading : .trailing)
                                if spalte == i { Image(systemName: absteigend ? "chevron.down" : "chevron.up").font(.caption2) }
                            }
                            .frame(width: sp[i].breite, alignment: i == 0 || sp[i].wert == nil ? .leading : .trailing).padding(.horizontal, 3)
                            .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .help("Nach \"\(sp[i].titel)\" sortieren")
                        }
                    }.padding(.vertical, 3).background(Color(nsColor: .windowBackgroundColor))
                ) {
                    ForEach(Array(zeilen.enumerated()), id: \.element.id) { n, z in
                        HStack(spacing: 0) {
                            ForEach(sp.indices, id: \.self) { i in
                                Text(sp[i].text(z)).font(.caption).monospacedDigit().lineLimit(1)
                                    .frame(width: sp[i].breite, alignment: i == 0 || sp[i].wert == nil ? .leading : .trailing).padding(.horizontal, 3)
                            }
                        }
                        .foregroundColor(z.grau ? .secondary : .primary)
                        .padding(.vertical, 1)
                        .background(n % 2 == 1 ? Color.secondary.opacity(0.07) : Color.clear)
                    }
                }
            }
            .frame(minHeight: geo.size.height, alignment: .top)
        }
        .defaultScrollAnchor(.topLeading) }
    }
}

// MARK: Diagramme

enum StatFarbe {
    static let lachs = Color(red: 0.91, green: 0.47, blue: 0.44)
    static let blau = Color(red: 0.0, green: 0.1, blue: 0.75)
    static let hellblau = Color(red: 0.35, green: 0.75, blue: 0.95)
    static let ocker = Color(red: 0.88, green: 0.72, blue: 0.40)
    static let gelb = Color(red: 0.97, green: 0.93, blue: 0.30)
    static let gruen = Color(red: 0.25, green: 0.65, blue: 0.20)
}

struct StatDiagramme: View {
    let t: StatTabelle
    let schnitt: Double
    var labels: [String] { t.achse.count == t.zeilen.count ? t.achse : t.zeilen.map { $0.kurz.isEmpty ? $0.name : $0.kurz } }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            switch t.art {
            case .preisverlauf: Preisverlauf(t: t)
            case .torten: torten
            case .seiten:
                Torte(titel: "TOP-10 eBay Seiten (mit den meisten Angeboten)", daten: top(t.zeilen) { Double($0.angebote) })
                balken
            case .preisbereich:
                Torte(titel: "Preisbereich (verkaufte Stückzahlen)", daten: top(t.zeilen, n: 18) { Double($0.vkStueck) })
                Torte(titel: "Preisbereich (Umsatz)", daten: top(t.zeilen, n: 18) { $0.umsatz })
                balken
            case .uhrzeit:
                balken
                UhrzeitWochentag(t: t)
            case .standard: balken
            case .ersparnis:
                Torte(titel: "Ersparnis-Bereiche (verkaufte Stückzahlen)", daten: top(t.zeilen.filter { !$0.grau }, n: 18) { Double($0.vkStueck) })
                Torte(titel: "Ersparnis-Bereiche (Umsatz)", daten: top(t.zeilen.filter { !$0.grau }, n: 18) { $0.umsatz })
                balken
            }
        }
    }

    @ViewBuilder var balken: some View {
        let z = t.zeilen, l = labels, grau = z.map(\.grau)
        Balken(titel: "Verkaufte Stückzahl", labels: l, reihen: [("Verkaufte Stückzahl", z.map { Double($0.vkStueck) }, StatFarbe.lachs)], grau: grau)
        Balken(titel: "Umsatz", labels: l, reihen: [("Umsatz", z.map(\.umsatz), StatFarbe.lachs)], grau: grau)
        let oG = Array(zip(z, l).filter { !$0.0.grau })
        Balken(titel: "Verkaufserfolg Angebote (bei Angebotsende)", labels: oG.map(\.1),
               reihen: [("Angebote gesamt", oG.map { Double($0.0.angebote) }, StatFarbe.blau), ("Erfolgreiche Angebote", oG.map { Double($0.0.erfolgreich) }, StatFarbe.hellblau)])
        Balken(titel: "Verkaufserfolg Stückzahl (bei Angebotsende)", labels: oG.map(\.1),
               reihen: [("Gesamte Stückzahl", oG.map { Double($0.0.stueckGesamt) }, StatFarbe.ocker), ("Stückzahl verkauft", oG.map { Double($0.0.stueckVerkauft) }, StatFarbe.gelb)])
        Verhaeltnis(labels: l, werte: z.map { $0.vkStueck > 0 && schnitt > 0 ? $0.schnitt / schnitt - 1 : nil }, grau: grau)
    }

    @ViewBuilder var torten: some View {
        let n = t.id, z = t.zeilen.filter { !$0.grau }   // graue Zeilen (z. B. "Ohne Preisgruppe") nicht in den Torten
        Torte(titel: "TOP-10 \(n) (mit dem größten Umsatz)", daten: top(z) { $0.umsatzAngebote })
        Torte(titel: "TOP-10 \(n) (mit den meisten Angeboten)", daten: top(z) { Double($0.angebote) })
        Torte(titel: "TOP-10 \(n) (mit der meistverkauften Stückzahl)", daten: top(z) { Double($0.stueckVerkauft) })
    }

    /// Die zehn größten Werte und "Alle anderen"
    func top(_ z: [StatWert], n: Int = 10, _ w: (StatWert) -> Double) -> [(String, Double)] {
        let s = z.filter { w($0) > 0 }.sorted { w($0) > w($1) }
        var r = s.prefix(n).map { ($0.kurz.isEmpty ? $0.name : $0.kurz, w($0)) }
        let rest = s.dropFirst(n).reduce(0) { $0 + w($1) }
        if rest > 0 { r.append(("Alle anderen", rest)) }
        return r
    }
}

struct Balken: View {
    let titel: String
    let labels: [String]
    let reihen: [(String, [Double], Color)]
    var grau: [Bool] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titel).font(.headline)
            Chart {
                ForEach(reihen.indices, id: \.self) { r in
                    ForEach(labels.indices, id: \.self) { i in
                        if reihen.count == 1 {
                            BarMark(x: .value("Kategorie", "\(i)"), y: .value(reihen[r].0, reihen[r].1[i]))
                                .foregroundStyle(i < grau.count && grau[i] ? Color.gray : reihen[r].2)
                        } else {
                            BarMark(x: .value("Kategorie", "\(i)"), y: .value("Wert", reihen[r].1[i]))
                                .foregroundStyle(by: .value("Reihe", reihen[r].0))
                                .position(by: .value("Reihe", reihen[r].0))
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: reihen.map(\.0), range: reihen.map(\.2))
            .chartLegend(reihen.count > 1 ? .visible : .hidden)
            .chartXAxis {
                AxisMarks(values: labels.indices.map { "\($0)" }) { v in
                    AxisValueLabel(orientation: labels.contains { $0.count > 4 } ? .verticalReversed : .horizontal) {
                        if let s = v.as(String.self), let i = Int(s), i < labels.count { Text(labels[i]).font(.caption2) }
                    }
                }
            }
            .frame(width: max(560, min(1050, CGFloat(labels.count) * 22)), height: labels.contains { $0.count > 4 } ? 300 : 200)
        }
    }
}

struct Verhaeltnis: View {
    let labels: [String]
    let werte: [Double?]
    var grau: [Bool] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Verhältnis zum Gesamtdurchschnittspreis").font(.headline)
            Chart {
                ForEach(labels.indices, id: \.self) { i in
                    BarMark(x: .value("Kategorie", "\(i)"), y: .value("Abweichung", (werte[i] ?? 0) * 100))
                        .foregroundStyle(i < grau.count && grau[i] ? Color.gray : StatFarbe.gruen)
                        .annotation(position: (werte[i] ?? 0) >= 0 ? .top : .bottom) {
                            if let w = werte[i] { Text(String(format: "%.0f%%", w * 100)).font(.system(size: 8)) }
                        }
                }
                RuleMark(y: .value("Null", 0)).foregroundStyle(.black)
            }
            .chartXAxis {
                AxisMarks(values: labels.indices.map { "\($0)" }) { v in
                    AxisValueLabel(orientation: labels.contains { $0.count > 4 } ? .verticalReversed : .horizontal) {
                        if let s = v.as(String.self), let i = Int(s), i < labels.count { Text(labels[i]).font(.caption2) }
                    }
                }
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(String(format: "%.0f%%", d)) } } } }
            .frame(width: max(560, min(1050, CGFloat(labels.count) * 22)), height: labels.contains { $0.count > 4 } ? 300 : 200)
        }
    }
}

struct Torte: View {
    let titel: String
    let daten: [(String, Double)]
    var body: some View {
        let summe = daten.reduce(0) { $0 + $1.1 }
        VStack(alignment: .leading, spacing: 4) {
            Text(titel).font(.headline)
            if daten.isEmpty { Text("Keine Werte").font(.caption).foregroundColor(.secondary) } else {
                Chart {
                    ForEach(daten.indices, id: \.self) { i in
                        SectorMark(angle: .value("Wert", daten[i].1), angularInset: 0.8)
                            .foregroundStyle(by: .value("Name", "\(i + 1). " + daten[i].0))
                            .annotation(position: .overlay) {
                                if summe > 0, daten[i].1 / summe >= 0.03 { Text(String(format: "%.0f%%", daten[i].1 / summe * 100)).font(.caption2).foregroundColor(.white) }
                            }
                    }
                }
                .chartLegend(position: .trailing, alignment: .center)
                .frame(width: 700, height: 260)
            }
        }
    }
}

struct Preisverlauf: View {
    let t: StatTabelle
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Preisverlauf").font(.headline)
            if t.verlauf.isEmpty { Text("Keine Verkäufe mit bekanntem Zeitpunkt").font(.caption).foregroundColor(.secondary) } else {
                Chart {
                    ForEach(t.verlauf.indices, id: \.self) { i in
                        LineMark(x: .value("Tag", t.verlauf[i].0), y: .value("Preis", t.verlauf[i].2), series: .value("Reihe", "Preis inkl. Versand"))
                            .foregroundStyle(by: .value("Reihe", "Preis inkl. Versand"))
                        LineMark(x: .value("Tag", t.verlauf[i].0), y: .value("Preis", t.verlauf[i].1), series: .value("Reihe", "Preis ohne Versand"))
                            .foregroundStyle(by: .value("Reihe", "Preis ohne Versand"))
                    }
                    // Linien der Preisgruppe (15.11.2026): Vergleichspreis je Jahr als Stufen, aktuelles Max-Gebot
                    ForEach(t.linien.indices, id: \.self) { k in
                        ForEach(t.linien[k].1.indices, id: \.self) { i in
                            LineMark(x: .value("Tag", t.linien[k].1[i].0), y: .value("Preis", t.linien[k].1[i].1), series: .value("Reihe", t.linien[k].0 + "#\(i / 2)"))
                                .foregroundStyle(by: .value("Reihe", t.linien[k].0)).lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                    RuleMark(y: .value("ø inkl.", t.verlaufSchnitt.1)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(StatFarbe.ocker)
                    RuleMark(y: .value("ø ohne", t.verlaufSchnitt.0)).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(Color(red: 0.75, green: 0.15, blue: 0.1))
                }
                .chartForegroundStyleScale(domain: ["Preis inkl. Versand", "Preis ohne Versand"] + t.linien.map(\.0),
                                           range: [StatFarbe.ocker, Color(red: 0.75, green: 0.15, blue: 0.1)] + t.linien.map { $0.0 == "Max-Gebot" ? StatFarbe.blau : StatFarbe.gruen })
                .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(EUR.n(Int(d))) } } } }
                .frame(width: 760, height: 300)
                Text(t.verlaufText).font(.headline)
                Text("Mehrere Verkäufe an einem Tag sind als Durchschnitt zusammengefasst. Die gestrichelten Linien zeigen die Durchschnittspreise."
                     + (t.linien.isEmpty ? "" : " Grün: Vergleichspreis der Preisgruppe je Jahr (aus der Vergleichspreis-Historie, danach der aktuelle Wert; nur Beträge in Euro). Blau: aktuelles Max-Gebot der Gruppe.")).font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

struct UhrzeitWochentag: View {
    let t: StatTabelle
    static let tage = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So", "??"]
    static let farben: [Color] = [.blue, .green, Color(red: 0.6, green: 0.9, blue: 0.5), .yellow, .orange, Color(red: 0.95, green: 0.5, blue: 0.5), Color(red: 0.7, green: 0.1, blue: 0.1), .gray]
    var body: some View {
        let m = t.uhrzeitWochentag
        let summe = m.flatMap { $0 }.reduce(0, +)
        VStack(alignment: .leading, spacing: 4) {
            Text("Umsatz (Uhrzeit & Wochentag)").font(.headline)
            Chart {
                ForEach(m.indices, id: \.self) { h in
                    ForEach(0..<8, id: \.self) { w in
                        BarMark(x: .value("Stunde", h < 24 ? String(format: "%02d", h) : "??"), y: .value("Umsatz", m[h][w]))
                            .foregroundStyle(by: .value("Tag", Self.tage[w]))
                    }
                }
                RuleMark(y: .value("Durchschnitt", summe / 24)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.red)
            }
            .chartForegroundStyleScale(domain: Self.tage, range: Self.farben)
            .frame(width: 760, height: 260)
        }
    }
}
