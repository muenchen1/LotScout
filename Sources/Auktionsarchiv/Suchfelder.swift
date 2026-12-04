import SwiftUI

// Gemeinsamer Aufbau von "eBay Suche" und "Lokale Suche" wie BayWotch (Bilder des Nutzers 10.11.2026):
// oben dieselben Felder an derselben Stelle, unten je Reiter die passenden Optionen.

/// Weitere Felder der BayWotch-Suchmaske (tblSearchform). Gelesen und geschrieben über die BayWotch-Schlüssel, soweit belegt;
/// LotScout-eigene Felder mit Präfix "ls_" (BayWotch kennt sie nicht, die Werte von BayWotch bleiben unverändert erhalten).
/// Auswertung der 80 Masken in bestehenden Ordnern (10.11.2026): condition 0 oder 2, currency_id 0 oder 7, cat "0,0"/"0,3"/"0,77",
/// search_in_desc 0 oder -1, alle übrigen Felder 0. Ja/Nein speichert BayWotch als -1/0.
extension Suchmaske {
    private func zahl(_ k: String) -> Int { Int(roh[k] ?? "0") ?? 0 }
    private func jaNein(_ k: String) -> Bool { let v = roh[k] ?? "0"; return v != "0" && !v.isEmpty }
    private mutating func setze(_ k: String, _ b: Bool) { roh[k] = b ? "-1" : "0" }

    /// Zustand wie Artikel: 0 Alle, 1 Neu, 2 Gebraucht, 11 Als Ersatzteil (belegt in Masken: 0 und 2).
    var zustand: Int { get { zahl("condition") } set { roh["condition"] = String(newValue) } }
    /// currency_id: 0 Alle, 7 EUR (belegt).
    var waehrung: Int64 { get { Int64(zahl("currency_id")) } set { roh["currency_id"] = String(newValue) } }
    /// cat = "Kategorienummer,Seite" (belegt "0,0", "0,3", "0,77"); 0 = alle.
    var kategorie: String {
        get { let k = (roh["cat"] ?? "0,0").split(separator: ",").first.map(String.init) ?? "0"; return k == "0" ? "" : k }
        set {
            let seite = (roh["cat"] ?? "0,77").split(separator: ",").dropFirst().first.map(String.init) ?? "77"
            let id = newValue.filter(\.isNumber)
            roh["cat"] = (id.isEmpty ? "0" : id) + "," + seite
        }
    }
    /// business_type: 0 Alle (einziger belegter Wert); 1 Privat, 2 Gewerblich sind Vermutung, nicht geprüft.
    var verkaeufertyp: Int { get { zahl("business_type") } set { roh["business_type"] = String(newValue) } }
    /// buy_type: 0 Alle (einziger belegter Wert); 1 Auktion, 2 Sofortkauf, 3 Preisvorschlag sind Vermutung, nicht geprüft.
    var auktionstyp: Int { get { zahl("buy_type") } set { roh["buy_type"] = String(newValue) } }
    var versandfrei: Bool { get { jaNein("shipping_free_mode") } set { setze("shipping_free_mode", newValue) } }
    /// sort_prop: 0 = "Bald Endende zuerst" (BayWotch-Bild); 1 bis 3 eigene Zuordnung.
    var reihenfolge: Int { get { zahl("sort_prop") } set { roh["sort_prop"] = String(newValue) } }
    /// max_hits: 0 = leer (alle, LotScout höchstens 1.000).
    var maxTreffer: Int { get { zahl("max_hits") } set { roh["max_hits"] = String(max(0, newValue)) } }
    var automatischSpeichern: Bool { get { jaNein("autosave") } set { setze("autosave", newValue) } }
    var nurUngespeicherte: Bool { get { jaNein("only_unsaved") } set { setze("only_unsaved", newValue) } }
    var beendete: Bool { get { jaNein("only_finished") } set { setze("only_finished", newValue) } }
    /// BayWotch-Ort "Seite,Art,Land" (Bilder des Nutzers 10.11.2026): kein Wert und 77,0,77 = "Nur auf eBay Deutschland [ebay.de]",
    /// 77,2,77 = "Versand nach Deutschland [eBay Deutschland]", 3,0,77 = "Nur auf eBay Großbritannien [ebay.co.uk]". 77,1,0 nicht belegt.
    var ortCode: String {
        get { let c = roh["location"] ?? ""; return c.isEmpty ? "77,0,77" : c }
        set { roh["location"] = newValue }
    }
    var ortTeile: (seite: Int64, art: Int, land: Int64) {
        let t = ortCode.split(separator: ",").map { Int64($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return (t.count > 0 ? t[0] : 77, t.count > 1 ? Int(t[1]) : 0, t.count > 2 ? t[2] : 77)
    }
    // LotScout-eigene Felder
    var ort: Int { get { zahl("ls_ort") } set { roh["ls_ort"] = String(newValue) } }
    var ende: Int { get { zahl("ls_ende") } set { roh["ls_ende"] = String(newValue) } }
    var geboteVon: String { get { teil("ls_gebote", 0) } set { setzeTeil("ls_gebote", 0, newValue) } }
    var geboteBis: String { get { teil("ls_gebote", 1) } set { setzeTeil("ls_gebote", 1, newValue) } }
    var mengeVon: String { get { teil("ls_menge", 0) } set { setzeTeil("ls_menge", 0, newValue) } }
    var mengeBis: String { get { teil("ls_menge", 1) } set { setzeTeil("ls_menge", 1, newValue) } }
    var naehePLZ: String { get { teil("ls_naehe", 0) } set { setzeTeil("ls_naehe", 0, newValue) } }
    var naeheKm: String { get { teil("ls_naehe", 1) } set { setzeTeil("ls_naehe", 1, newValue) } }

    private func teil(_ k: String, _ i: Int) -> String {
        let t = (roh[k] ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        return i < t.count ? t[i] : ""
    }
    private mutating func setzeTeil(_ k: String, _ i: Int, _ v: String) {
        var t = (roh[k] ?? ",").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        while t.count < 2 { t.append("") }
        t[i] = v.filter(\.isNumber)
        roh[k] = t.joined(separator: ",")
    }
}

/// Auswahllisten, die beide Masken gleich anzeigen.
enum SuchListen {
    /// Ort der eBay Suche. Belegt durch BayWotch-Bilder: 77,0,77; 77,2,77; 3,0,77. Übrige nach demselben Muster abgeleitet (nicht geprüft).
    static let ebayOrt: [(String, String)] = [
        ("77,0,77", "Nur auf eBay Deutschland [ebay.de]"), ("77,2,77", "Versand nach Deutschland [eBay Deutschland]"),
        ("3,0,77", "Nur auf eBay Großbritannien [ebay.co.uk]"), ("16,0,77", "Nur auf eBay Österreich [ebay.at]"),
        ("193,0,77", "Nur auf eBay Schweiz [ebay.ch]"), ("0,0,77", "Nur auf eBay USA [ebay.com]")]
    static func ebayOrtListe(aktuell: String) -> [(String, String)] {
        ebayOrt.contains { $0.0 == aktuell } ? ebayOrt : ebayOrt + [(aktuell, "BayWotch-Code \(aktuell) (Bedeutung nicht belegt)")]
    }
    static let marktplatz: [Int64: String] = [77: "EBAY_DE", 3: "EBAY_GB", 16: "EBAY_AT", 193: "EBAY_CH", 0: "EBAY_US",
                                               71: "EBAY_FR", 101: "EBAY_IT", 186: "EBAY_ES", 146: "EBAY_NL"]
    static let landISO: [Int64: String] = [77: "DE", 3: "GB", 16: "AT", 193: "CH", 0: "US", 71: "FR", 101: "IT", 186: "ES", 146: "NL"]
    static let ort: [(Int, String)] = [(0, "Alle (eBay Deutschland)"), (1, "Artikelstandort Deutschland"), (2, "Artikelstandort Österreich"), (3, "Artikelstandort Schweiz")]
    static let ortISO: [Int: String] = [1: "DE", 2: "AT", 3: "CH"]
    static let ortSeite: [Int: Int64] = [1: 77, 2: 16, 3: 193]
    static let ende: [(Int, String)] = [(0, "Alle"), (1, "in 1 Stunde"), (3, "in 3 Stunden"), (24, "in 24 Stunden"), (72, "in 3 Tagen"), (168, "in 7 Tagen")]
    static let zustand: [(Int, String)] = [(0, "Alle"), (1, "Neu"), (2, "Gebraucht"), (11, "Ersatzteil")]
    static let verkaeufertyp: [(Int, String)] = [(0, "Alle"), (1, "Privat"), (2, "Gewerblich")]
    static let auktionstyp: [(Int, String)] = [(0, "Alle"), (1, "Auktion"), (2, "Sofortkauf"), (3, "Preisvorschlag")]
    static let reihenfolge: [(Int, String)] = [(0, "Bald Endende zuerst"), (1, "Neu eingestellt zuerst"), (2, "Preis aufsteigend"), (3, "Preis absteigend")]
}

/// Oberer Teil beider Masken: dieselben Felder an derselben Stelle.
struct SuchKopf<Knopf: View, NurEbayLinks: View, NurEbayRechts: View, OrtFeld: View>: View {
    enum Art { case ebay, lokal }
    let art: Art
    let hinweis: String
    @Binding var suchtext: String
    @Binding var inBeschreibung: Bool
    @ViewBuilder let ortFeld: () -> OrtFeld
    @Binding var kategorie: String
    let kategorieName: String?
    @Binding var preisMin: Double
    @Binding var preisMax: Double
    @Binding var ende: Int
    @Binding var verkaeufer: String
    @Binding var zustand: Int
    @Binding var verkaeufertyp: Int
    @Binding var waehrung: Int64
    let waehrungen: [Waehrung]
    /// Radiergummi am Feld Ort (Ort steckt im ortFeld der jeweiligen Maske)
    var ortLeeren: () -> Void = {}
    @Binding var geboteVon: String
    @Binding var geboteBis: String
    @Binding var mengeVon: String
    @Binding var mengeBis: String
    @ViewBuilder let knopf: () -> Knopf
    @ViewBuilder let nurEbayLinks: () -> NurEbayLinks
    @ViewBuilder let nurEbayRechts: () -> NurEbayRechts

    @EnvironmentObject var z: AppZustand
    @State private var kategorieDialog = false
    // Historie und Suchtext-Assistent (Handbuch Kap. 4.1.2 und 5); Eintrag in die Historie, sobald das Feld den Fokus verliert
    enum Feld: Hashable, Identifiable { case suchtext, verkaeufer; var id: Self { self } }
    @FocusState private var fokus: Feld?
    @State private var letzterFokus: Feld?
    @State private var historieFeld: Feld?
    @State private var assistentOffen = false

    /// Eingabehilfe "…" rechts am Feld wie BayWotch (Bild 172): öffnet die Historie des Feldes
    func historieKnopf(_ f: Feld) -> some View {
        Button("…") { historieFeld = f }.help("Historie dieses Feldes: frühere Eingaben übernehmen, löschen, hinzufügen")
    }

    /// Radiergummi wie BayWotch (Bild 202): setzt das Feld auf "Alle" bzw. leer zurück
    func radierer(_ aktion: @escaping () -> Void) -> some View {
        Button(action: aktion) { Image(systemName: "eraser") }.buttonStyle(.borderless).help("Feld zurücksetzen (Alle)")
    }
    static func liste(_ titel: String, _ wert: Binding<Int>, _ werte: [(Int, String)]) -> some View {
        Picker(titel, selection: wert) { ForEach(werte, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden()
    }
    func vonBis(_ von: Binding<String>, _ bis: Binding<String>) -> some View {
        HStack(spacing: 4) {
            TextField("von", text: von).frame(width: 60)
            Text("bis")
            TextField("bis", text: bis).frame(width: 60)
            Text("(leer = alle)").font(.caption).foregroundColor(.secondary)
        }
    }
    var preisVonBis: some View {
        HStack(spacing: 4) {
            TextField("von", text: Binding(get: { SuchmaskeAnsicht.zahlText(preisMin) }, set: { if let w = SuchmaskeAnsicht.zahl($0) { preisMin = w } })).frame(width: 60)
            Text("bis")
            TextField("bis", text: Binding(get: { SuchmaskeAnsicht.zahlText(preisMax) }, set: { if let w = SuchmaskeAnsicht.zahl($0) { preisMax = w } })).frame(width: 60)
            Text("(0 = alle)").font(.caption).foregroundColor(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hinweis).font(.caption).foregroundColor(.secondary)
            HStack(alignment: .top, spacing: 16) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        Text("Suchtext").frame(width: 80, alignment: .leading)
                        HStack(spacing: 4) {
                            TextField("Wörter, (a, b) = eines davon, -wort = ohne", text: $suchtext).focused($fokus, equals: .suchtext)
                            historieKnopf(.suchtext)
                            radierer { suchtext = "" }
                            Button { assistentOffen = true } label: { Image(systemName: "wand.and.stars") }.buttonStyle(.borderless)
                                .help("Suchtext-Assistent: Suchtext ohne Kenntnis der Suchsprache zusammenstellen")
                        }
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Toggle("Suche auch in Beschreibung und Untertitel", isOn: $inBeschreibung).toggleStyle(.checkbox)
                    }
                }
                knopf().frame(width: 170)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    Text("Ort").frame(width: 80, alignment: .leading)
                    HStack(spacing: 4) { ortFeld(); radierer(ortLeeren) }
                    Text("Zustand").frame(width: 90, alignment: .leading)
                    Self.liste("Zustand", $zustand, SuchListen.zustand)
                }
                GridRow {
                    Text("Kategorie")
                    HStack(spacing: 4) {
                        TextField("Nummer, leer = alle", text: $kategorie).frame(width: 90)
                        // Knopf direkt neben dem Feld, vor dem Kategorienamen (Wunsch Nutzer 14.11.2026)
                        Button("…") { kategorieDialog = true }.help("Kategorie aus dem Kategoriebaum wählen")
                            .sheet(isPresented: $kategorieDialog) { KategorieDialog(kategorie: $kategorie, offen: $kategorieDialog).environmentObject(z) }
                        Text(kategorieName ?? "").font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 0)
                        radierer { kategorie = "" }
                    }
                    Text("Verkäufertyp")
                    Self.liste("Verkäufertyp", $verkaeufertyp, SuchListen.verkaeufertyp)
                        .disabled(art == .lokal).help(art == .lokal ? "In der Datenbank nicht belegt (BayWotch speichert den Verkäufertyp nicht auswertbar)" : "Privat oder gewerblich (eBay-Filter sellerAccountTypes)")
                }
                GridRow {
                    Text("Preis")
                    HStack(spacing: 4) { preisVonBis; Spacer(minLength: 0); radierer { preisMin = 0; preisMax = 0 } }
                    Text("Währung")
                    Picker("Währung", selection: $waehrung) {
                        Text("Alle").tag(Int64(0))
                        ForEach(waehrungen.sorted { $0.code < $1.code }, id: \.id) { w in Text(w.code).tag(w.id) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Ende")
                    HStack(spacing: 4) { Self.liste("Ende", $ende, SuchListen.ende); radierer { ende = 0 } }
                    Text("Gebote")
                    HStack(spacing: 4) { vonBis($geboteVon, $geboteBis); Spacer(minLength: 0); radierer { geboteVon = ""; geboteBis = "" } }
                }
                GridRow {
                    Text("Verkäufer")
                    HStack(spacing: 4) { TextField("Nur: Name, mehrere mit | getrennt", text: $verkaeufer).focused($fokus, equals: .verkaeufer); historieKnopf(.verkaeufer).help("Verkäufer einzeln hinzufügen oder entfernen, frühere Verkäufer übernehmen"); radierer { verkaeufer = "" } }
                    Text("Menge")
                    HStack(spacing: 4) {
                        vonBis($mengeVon, $mengeBis).disabled(art == .ebay)
                            .help(art == .ebay ? "eBay bietet keinen Filter für die Stückzahl (Liste der Suchfilter, geprüft 10.11.2026)" : "Verkaufte Stückzahl (angebotene Stückzahl: Diverse, Gesamtmenge)")
                        Spacer(minLength: 0)
                        radierer { mengeVon = ""; mengeBis = "" }.disabled(art == .ebay)
                    }
                }
                if art == .ebay {
                    GridRow {
                        Text("Nähe")
                        nurEbayLinks()
                        Text("Auktionstyp")
                        nurEbayRechts()
                    }
                }
            }
        }
        .onChange(of: fokus) { neu in
            if letzterFokus == .suchtext, neu != .suchtext { EingabeHistorie.merke("suchtext", suchtext) }
            if letzterFokus == .verkaeufer, neu != .verkaeufer { EingabeHistorie.merke("verkaeufer", verkaeufer) }
            letzterFokus = neu
        }
        .sheet(item: $historieFeld) { f in
            // Verkäufer: eigener Dialog mit einem Verkäufer je Zeile (29.11.2026, Wunsch Nutzer); Suchtext: Historie wie bisher
            if f == .verkaeufer { SuchVerkaeuferDialog(wert: $verkaeufer) }
            else { HistorieDialog(titel: "Suchtext", feld: "suchtext", wert: $suchtext) }
        }
        .sheet(isPresented: $assistentOffen) { SuchtextAssistent(suchtext: $suchtext) }
    }
}
