import Foundation

/// Excel-Export der Statistik (Wunsch Nutzer 14.11.2026): ein Tabellenblatt je Reiter, Zahlen als echte Zahlen
/// mit Euro- und Prozentformat. Schreibt eine .xlsx-Datei (Office Open XML) und packt sie mit /usr/bin/zip.
enum StatistikExport {
    enum Zelle { case text(String), fett(String), zahl(Int), geld(Double), prozent(Double), datum(Date), leer }

    struct Blatt { let name: String; var zeilen: [[Zelle]]; var breiten: [Double] }

    static func blaetter(_ e: StatistikErgebnis) -> [Blatt] {
        var r = [gesamt(e)]
        for t in e.tabellen { r.append(tabelle(t)) }
        return r
    }

    static func gesamt(_ e: StatistikErgebnis) -> Blatt {
        let g = e.gesamt
        var z: [[Zelle]] = [[.fett("LotScout Statistik"), .text(e.titel)], [.fett("Erstellt"), .text(Datenbank.jetzt)], []]
        z.append([.fett("Gesamtzahlen")])
        z.append([.leer, .fett("Angebote gesamt"), .fett("Erfolgreiche Angebote"), .fett("Erfolgsquote Angebote"), .fett("Gesamte Stückzahl"),
                  .fett("Verkaufte Stückzahl"), .fett("Erfolgsquote Stückzahl"), .fett("Durchschn. Vk-Preis"), .fett("Umsatz")])
        z.append([.fett("Gesamt"), .zahl(g.angebote), .zahl(g.erfolgreich), .prozent(g.erfolgsquote), .zahl(g.stueckGesamt), .zahl(g.vkStueck),
                  .prozent(g.quoteStueck), .geld(g.schnitt), .geld(g.umsatz)])
        z.append([])
        let paare: [(String, Zelle)] = [
            ("Summe laufender Angebote", .geld(e.summeLaufend)), ("Umsatz bei laufenden Angeboten", .geld(e.umsatzLaufend)),
            ("Summe aller Angebote", .geld(e.summeAlle)), ("Summe nicht erfolgreicher Angebote", .geld(e.summeNichtErfolgreich)),
            ("Summe Reststückzahl erfolgreicher Angebote", .geld(e.summeRest)), ("Summe Versandkosten aller Angebote", .geld(e.versandAlle)),
            ("Varianten-Umsatz-Toleranz", .geld(e.toleranz)),
            ("Anzahl laufender Angebote", .zahl(e.laufend)), ("Anzahl laufender Angebote mit Geboten", .zahl(e.laufendMitGeboten)),
            ("Anzahl beendeter Angebote", .zahl(e.beendet)), ("Anzahl nicht erfolgreicher Angebote", .zahl(e.nichtErfolgreich)),
            ("Anzahl Reststückzahl erfolgreicher Angebote", .zahl(e.restStueck)), ("Anzahl nicht verkaufter Stückzahl gesamt", .zahl(e.nichtVerkauftStueck)),
            ("Anzahl nicht vorrätiger Angebote", .zahl(e.nichtVorraetig)), ("Verkaufshistorie-Genauigkeitsquote", .prozent(e.genauigkeitHistorie)),
            ("Sofortkauf-Genauigkeitsquote", .prozent(e.genauigkeitSofort))]
        for (a, b) in paare { z.append([.text(a), b]) }
        z.append([])
        z.append([.fett("Preise")])
        z.append([.leer] + e.preise.map { .fett($0.name) })
        func pz(_ n: String, _ f: (Preisreihe) -> Zelle) { z.append([.text(n)] + e.preise.map(f)) }
        pz("Durchschnitt") { $0.schnitt.map(Zelle.geld) ?? .leer }
        pz("Höchster") { $0.werte.max().map(Zelle.geld) ?? .leer }
        pz("Niedrigster") { $0.werte.min().map(Zelle.geld) ?? .leer }
        pz("Häufigster") { $0.haeufigster.map { Zelle.geld($0.0) } ?? .leer }
        pz("Häufigster (Anzahl)") { $0.haeufigster.map { Zelle.zahl($0.1) } ?? .leer }
        pz("Median") { $0.median.map(Zelle.geld) ?? .leer }
        pz("Standardabweichung") { $0.streuung.map(Zelle.geld) ?? .leer }
        pz("Anzahl Angebote") { .zahl($0.angebote) }
        pz("Stückzahl") { .zahl($0.werte.count) }
        pz("Summe") { .geld($0.werte.reduce(0, +)) }
        if let p = e.pg {
            z.append([])
            z.append([.fett("Preisgruppen")])
            let pg: [(String, Zelle)] = [
                ("Artikel mit Preisgruppe", .zahl(p.mitGruppe)), ("Preisgruppen", .zahl(p.gruppen)), ("Artikel mit Vergleichspreis", .zahl(p.mitVergleich)),
                ("Fremdwährung ohne Kurs (nicht gerechnet)", .zahl(p.ohneKurs)), ("Verkaufte Stück mit Vergleichspreis", .zahl(p.stueckMitVergleich)),
                ("ø Ersparnis je Stück", p.ersparnisSchnitt.map(Zelle.prozent) ?? .leer), ("Median Ersparnis", p.ersparnisMedian.map(Zelle.prozent) ?? .leer),
                ("Ersparnis auf die Summe", p.ersparnisGesamt.map(Zelle.prozent) ?? .leer), ("Verkaufte Stück mit Max-Gebot", .zahl(p.stueckMitMax)),
                ("davon zu oder unter Max-Gebot", .zahl(p.stueckZuMax))]
            for (a, b) in pg { z.append([.text(a), b]) }
        }
        z.append([])
        z.append([.fett("Zeitraum")])
        z.append([.text("Erster Angebotsstart"), e.zeitVon.map(Zelle.datum) ?? .leer])
        z.append([.text("Letztes Angebotsende"), e.zeitBis.map(Zelle.datum) ?? .leer])
        z.append([.text("Ausgewählter Betrachtungszeitraum"), .text(e.zeitraumText)])
        z.append([])
        z.append([.fett("Gebote")])
        z.append([.leer, .fett("Gesamt"), .fett("Durchschnitt gesamt"), .fett("Durchschnitt erfolgreich"), .fett("Höchste Anzahl")])
        for r in e.gebote { z.append([.text(r.0), .zahl(r.1), .zahl(r.2), .zahl(r.3), .zahl(r.4)]) }
        z.append([])
        z.append([.fett("Währungen")])
        z.append([.text("Einbezogene Währungen"), .text(e.waehrungen.joined(separator: ", "))])
        z.append([.text("Unpassende Währungen"), .zahl(e.unpassend)])
        z.append([])
        z.append([.fett("BayWotch Merkmale")])
        for (a, b) in e.merkmale { z.append([.text(a), .zahl(b)]) }
        return Blatt(name: "Gesamt", zeilen: z, breiten: [44, 18, 18, 18, 18, 18, 18, 18, 18])
    }

    static func tabelle(_ t: StatTabelle) -> Blatt {
        var kopf: [Zelle] = [.fett(t.kopf)] + t.extraKoepfe.map { .fett($0) }
        kopf += ["Verkauf Stückzahl", "Umsatz", "Durchschnitt", "Sofortkäufe", "Anteil Angebote", "Angebote gesamt", "Erfolgreiche Angebote",
                 "Erfolgsquote Angebote", "Stückzahl gesamt", "Verkauf Stückzahl (Angebote)", "Erfolgsquote Stückzahl", "Gebote Angebote",
                 "Gesamtumsatz Angebote", "Durchschnitt Angebote"].map { .fett($0) }
        var z: [[Zelle]] = [kopf]
        for w in t.zeilen {
            var r: [Zelle] = [w.datum.map(Zelle.datum) ?? .text(w.name)]
            r += t.extraKoepfe.indices.map { i -> Zelle in
                // Zusatzspalten mit Zahlenwert als echte Zahl (Reiter Preisgruppen, 15.11.2026)
                let art = i < t.extraArten.count ? t.extraArten[i] : "t"
                if art != "t", i < w.extraZahl.count, let x = w.extraZahl[i] {
                    switch art { case "g": return .geld(x); case "p": return .prozent(x); default: return .zahl(Int(x.rounded())) }
                }
                return i < w.extra.count ? .text(w.extra[i]) : .leer
            }
            r += [.zahl(w.vkStueck), .geld(w.umsatz), .geld(w.schnitt), .zahl(w.sofort), .prozent(w.anteil), .zahl(w.angebote), .zahl(w.erfolgreich),
                  .prozent(w.erfolgsquote), .zahl(w.stueckGesamt), .zahl(w.stueckVerkauft), .prozent(w.quoteStueck), .zahl(w.gebote),
                  .geld(w.umsatzAngebote), .geld(w.schnittAngebote)]
            z.append(r)
        }
        if !t.infos.isEmpty || !t.hinweis.isEmpty { z.append([]) }
        for (a, b) in t.infos { z.append([.text(a), .text(b)]) }
        if !t.hinweis.isEmpty { z.append([.text(t.hinweis)]) }
        let erste: Double = t.art == .torten ? 50 : (t.id == "Preisverlauf" ? 14 : 26)
        return Blatt(name: t.id, zeilen: z, breiten: [erste] + t.extraKoepfe.map { _ in 18 } + Array(repeating: 14, count: 14))
    }

    // MARK: xlsx schreiben

    static func schreibe(_ e: StatistikErgebnis, nach ziel: URL) throws {
        let b = blaetter(e)
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("lotscout_xlsx_" + UUID().uuidString)
        try fm.createDirectory(at: tmp.appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        func w(_ pfad: String, _ s: String) throws { try s.write(to: tmp.appendingPathComponent(pfad), atomically: true, encoding: .utf8) }
        let kopf = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        try w("[Content_Types].xml", kopf + """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\(b.indices.map { "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined())</Types>
            """)
        try w("_rels/.rels", kopf + """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
            """)
        var namen = Set<String>()
        let blattNamen = b.map { bl -> String in
            var n = String(bl.name.filter { !":\\/?*[]".contains($0) }.prefix(31)); var i = 2
            while namen.contains(n) { n = String(n.prefix(28)) + " \(i)"; i += 1 }
            namen.insert(n); return n
        }
        try w("xl/workbook.xml", kopf + """
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>\(blattNamen.enumerated().map { "<sheet name=\"\(xml($0.element))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined())</sheets></workbook>
            """)
        try w("xl/_rels/workbook.xml.rels", kopf + """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(b.indices.map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>" }.joined())<Relationship Id="rId\(b.count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
            """)
        // Formate: 1 Euro, 2 Prozent, 3 fett, 4 Datum, 5 Ganzzahl mit Tausenderpunkt
        try w("xl/styles.xml", kopf + """
            <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.00\\ &quot;€&quot;"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="6"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="10" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="14" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
            """)
        for (i, bl) in b.enumerated() { try w("xl/worksheets/sheet\(i + 1).xml", blattXML(bl)) }
        let zip = tmp.appendingPathComponent("aus.xlsx")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = tmp
        p.arguments = ["-q", "-X", "-r", zip.path, "[Content_Types].xml", "_rels", "xl"]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Datenbank.Fehler("zip beendet mit Status \(p.terminationStatus)") }
        if fm.fileExists(atPath: ziel.path) { try fm.removeItem(at: ziel) }
        try fm.moveItem(at: zip, to: ziel)
    }

    static func xml(_ s: String) -> String {
        var r = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            default: if c.value >= 0x20 || c == "\t" || c == "\n" { r.unicodeScalars.append(c) }
            }
        }
        return r
    }

    static func spalte(_ n: Int) -> String {
        var n = n + 1, s = ""
        while n > 0 { let m = (n - 1) % 26; s = String(UnicodeScalar(65 + m)!) + s; n = (n - 1) / 26 }
        return s
    }

    static let excelNull: Date = { var k = Calendar(identifier: .gregorian); k.timeZone = StatZeit.zone; return k.date(from: DateComponents(year: 1899, month: 12, day: 30))! }()

    static func blattXML(_ b: Blatt) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        s += "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>"
        s += "<cols>" + b.breiten.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\($0.element)\" customWidth=\"1\"/>" }.joined() + "</cols><sheetData>"
        for (r, zeile) in b.zeilen.enumerated() {
            s += "<row r=\"\(r + 1)\">"
            for (c, z) in zeile.enumerated() {
                let ref = spalte(c) + "\(r + 1)"
                switch z {
                case .leer: continue
                case .text(let t): s += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xml(t))</t></is></c>"
                case .fett(let t): s += "<c r=\"\(ref)\" s=\"3\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xml(t))</t></is></c>"
                case .zahl(let n): s += "<c r=\"\(ref)\" s=\"5\"><v>\(n)</v></c>"
                case .geld(let d): s += "<c r=\"\(ref)\" s=\"1\"><v>\(zahl(d))</v></c>"
                case .prozent(let d): s += "<c r=\"\(ref)\" s=\"2\"><v>\(zahl(d))</v></c>"
                case .datum(let d):
                    let k = StatZeit.kalender, t0 = k.startOfDay(for: d)
                    let tage = Double(k.dateComponents([.day], from: excelNull, to: t0).day ?? 0) + d.timeIntervalSince(t0) / 86400
                    s += "<c r=\"\(ref)\" s=\"4\"><v>\(zahl(tage))</v></c>"
                }
            }
            s += "</row>"
        }
        return s + "</sheetData></worksheet>"
    }

    static func zahl(_ d: Double) -> String { d.isFinite ? String(format: "%.6f", d).replacingOccurrences(of: ",", with: ".") : "0" }
}

/// Prüflauf der Statistik ohne Oberfläche: -stattest <Ordner-ID|alle> [-transaktionen]
/// Schreibt Prototyp/Testdaten/stattest_<Datum>.txt und .xlsx und beendet die App.
enum StatTest {
    static func lauf(db: Datenbank, ordnerNamen: [Int64: String]) {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-stattest"), i + 1 < a.count else { return }
        let ziel = a[i + 1]
        var o = StatOptionen(); o.transaktionen = a.contains("-transaktionen")
        let t0 = Date()
        var z: [String] = ["Statistiktest " + Datenbank.jetzt + " Auswahl " + ziel + (o.transaktionen ? " mit Transaktionen" : "")]
        do {
            // "gruppe:<id>" = Auswahl Preisgruppe (15.11.2026)
            let gid: Int64? = ziel.hasPrefix("gruppe:") ? Int64(ziel.dropFirst(7)) : nil
            let l = try db.statistikArtikel(ordnerIds: ziel == "alle" || gid != nil ? nil : [Int64(ziel) ?? -1], nummern: nil, nurBeendete: false, nurErfolgreiche: false,
                                            ohneGeloeschteIgnorierte: ziel == "alle", transaktionen: o.transaktionen, gruppeId: gid)
            let t1 = Date()
            let gruppen = (try? db.statGruppen()) ?? [:]
            let e = StatistikErgebnis.rechne(l, ordnerNamen: ordnerNamen, titel: "Test " + ziel, optionen: o, gruppen: gruppen, einzelGruppe: gid.flatMap { gruppen[$0] })
            if let p = e.pg {
                z.append("PREISGRUPPEN Artikel \(p.artikel) mit Gruppe \(p.mitGruppe) Gruppen \(p.gruppen) mit Vergleich \(p.mitVergleich) ohne Kurs \(p.ohneKurs) Stück mit Vergleich \(p.stueckMitVergleich) ø Ersparnis \(p.ersparnisSchnitt.map(EUR.p) ?? "-") Median \(p.ersparnisMedian.map(EUR.p) ?? "-") Summe \(p.ersparnisGesamt.map(EUR.p) ?? "-") Stück mit Max \(p.stueckMitMax) zu/unter Max \(p.stueckZuMax)")
            }
            for t in e.tabellen where !t.linien.isEmpty {
                for (n, pkt) in t.linien { z.append("LINIE \(n): " + pkt.map { StatZeit.tag.string(from: $0.0) + "=" + EUR.zahl($0.1) }.joined(separator: " ")) }
            }
            let t2 = Date()
            z.append(String(format: "Laufzeit: Lesen %.2f s, Rechnen %.2f s", t1.timeIntervalSince(t0), t2.timeIntervalSince(t1)))
            let g = e.gesamt
            z.append("GESAMT Angebote \(g.angebote) Erfolgreich \(g.erfolgreich) Quote \(EUR.p(g.erfolgsquote)) Stück \(g.stueckGesamt) Verkauft \(g.vkStueck) Quote \(EUR.p(g.quoteStueck)) Schnitt \(EUR.t(g.schnitt)) Umsatz \(EUR.t(g.umsatz))")
            z.append("Summen: laufend \(EUR.t(e.summeLaufend)) Umsatz laufend \(EUR.t(e.umsatzLaufend)) alle \(EUR.t(e.summeAlle)) nicht erfolgreich \(EUR.t(e.summeNichtErfolgreich)) Rest \(EUR.t(e.summeRest)) Versand \(EUR.t(e.versandAlle)) Toleranz \(EUR.t(e.toleranz))")
            z.append("Anzahl: laufend \(e.laufend) mit Geboten \(e.laufendMitGeboten) beendet \(e.beendet) nicht erfolgreich \(e.nichtErfolgreich) Rest \(e.restStueck) nicht verkauft \(e.nichtVerkauftStueck) nicht vorrätig \(e.nichtVorraetig) Historie \(EUR.p(e.genauigkeitHistorie)) Sofort \(EUR.p(e.genauigkeitSofort))")
            for p in e.preise {
                z.append("PREIS \(p.name): Schnitt \(EUR.t(p.schnitt)) Max \(EUR.t(p.werte.max())) Min \(EUR.t(p.werte.min())) Häufigster \(p.haeufigster.map { "(\($0.1)x) " + EUR.t($0.0) } ?? "") Median \(EUR.t(p.median)) Stdabw \(EUR.t(p.streuung)) Angebote \(p.angebote) Stück \(p.werte.count) Summe \(EUR.t(p.werte.reduce(0, +)))")
            }
            z.append("ZEITRAUM \(e.zeitVon.map(StatZeit.zeit.string) ?? "") bis \(e.zeitBis.map(StatZeit.zeit.string) ?? "") (\(e.zeitVon.flatMap { a in e.zeitBis.map { StatZeit.tageZwischen(a, $0) } } ?? 0) Tage) \(e.zeitraumText)")
            for r in e.gebote { z.append("GEBOTE \(r.0): \(r.1) / \(r.2) / \(r.3) / \(r.4)") }
            z.append("WÄHRUNGEN \(e.waehrungen.joined(separator: ",")) unpassend \(e.unpassend)")
            z.append("MERKMALE " + e.merkmale.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
            for t in e.tabellen {
                z.append("== \(t.id) (\(t.zeilen.count) Zeilen)")
                for w in t.zeilen.prefix(40) where w.angebote > 0 || w.vkStueck > 0 {
                    z.append("  \(w.name)\(w.extra.isEmpty ? "" : " [" + w.extra.joined(separator: "; ") + "]") | Vk \(w.vkStueck) U \(EUR.zahl(w.umsatz)) S \(EUR.zahl(w.schnitt)) Sof \(w.sofort) Ant \(EUR.p2(w.anteil)) | Ang \(w.angebote) Erf \(w.erfolgreich) \(EUR.p2(w.erfolgsquote)) Stk \(w.stueckGesamt) Vk \(w.stueckVerkauft) \(EUR.p2(w.quoteStueck)) Geb \(w.gebote) GU \(EUR.zahl(w.umsatzAngebote)) GS \(EUR.zahl(w.schnittAngebote))")
                }
                for (a, b) in t.infos { z.append("  INFO \(a): \(b)") }
                if !t.verlaufText.isEmpty { z.append("  \(t.verlaufText)") }
                if !t.hinweis.isEmpty { z.append("  HINWEIS \(t.hinweis)") }
            }
            let basis = Pfade.projekt + "/Prototyp/Testdaten/stattest_" + String(Datenbank.jetzt.prefix(16)).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "_") + "_" + ziel
            let t3 = Date()
            try StatistikExport.schreibe(e, nach: URL(fileURLWithPath: basis + ".xlsx"))
            z.append(String(format: "Export %.2f s: %@.xlsx", Date().timeIntervalSince(t3), basis))
            try z.joined(separator: "\n").write(toFile: basis + ".txt", atomically: true, encoding: .utf8)
        } catch {
            z.append("FEHLER \(error)")
            try? z.joined(separator: "\n").write(toFile: Pfade.projekt + "/Prototyp/Testdaten/stattest_fehler.txt", atomically: true, encoding: .utf8)
        }
    }
}
