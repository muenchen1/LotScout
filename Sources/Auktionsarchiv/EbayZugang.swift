import Foundation
import Security
import SwiftUI
import AppKit

/// eBay-Zugang (21.11.2026, Konzept Projekt_Tracking Teil 1 Abschnitt 8): jeder Nutzer trägt seinen eigenen
/// eBay-Schlüssel in LotScout ein. Gespeichert wird im macOS-Schlüsselbund (Teil von macOS, kein weiteres Programm).
/// Nicht in Einstellungen oder Datenbank, weil beide im Klartext in jede Gesamtsicherung gehen.
/// Bisheriger Weg bleibt gültig: Datei ~/.auktionsarchiv/ebay_production.json wird gelesen, wenn im Schlüsselbund nichts steht.
enum EbayZugang {
    enum Quelle: Equatable { case schluesselbund, datei, keiner }
    struct Werte: Codable, Equatable { let app_id: String; let cert_id: String }

    static let datei = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".auktionsarchiv/ebay_production.json")
    static let konto = "eBay Production"
    /// Nur für Prüfläufe: eigener Eintrag im Schlüsselbund und Datei nicht lesen, damit der echte Zugang unberührt bleibt
    static var testDienst: String?
    static var dienst: String { testDienst ?? "LotScout eBay-Zugang" }
    static let fehltText = "eBay-Zugang fehlt. Bitte eigenen eBay-Schlüssel eintragen: LotScout > Einstellungen > eBay-Zugang."
    static let portal = URL(string: "https://developer.ebay.com/my/keys")!
    static let anleitung = URL(string: "https://developer.ebay.com/api-docs/static/gs_create-the-ebay-api-keysets.html")!

    private static func abfrage(_ extra: [String: Any] = [:]) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: dienst,
                                kSecAttrAccount as String: konto]
        for (k, v) in extra { q[k] = v }
        return q
    }

    static func ausSchluesselbund() -> Werte? {
        var ergebnis: AnyObject?
        let s = SecItemCopyMatching(abfrage([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) as CFDictionary, &ergebnis)
        guard s == errSecSuccess, let d = ergebnis as? Data else { return nil }
        return try? JSONDecoder().decode(Werte.self, from: d)
    }

    static func ausDatei() -> Werte? {
        guard testDienst == nil, let d = try? Data(contentsOf: datei) else { return nil }
        return try? JSONDecoder().decode(Werte.self, from: d)
    }

    /// Schlüsselbund zuerst, dann die bisherige Datei
    static func lesen() -> (werte: Werte, quelle: Quelle)? {
        if let w = ausSchluesselbund() { return (w, .schluesselbund) }
        if let w = ausDatei() { return (w, .datei) }
        return nil
    }
    static var quelle: Quelle { lesen()?.quelle ?? .keiner }

    struct Fehler: LocalizedError { let text: String; var errorDescription: String? { text } }

    static func speichern(_ w: Werte) throws {
        let daten = try JSONEncoder().encode(w)
        let s0 = SecItemDelete(abfrage() as CFDictionary)
        guard s0 == errSecSuccess || s0 == errSecItemNotFound else { throw Fehler(text: "Schlüsselbund: alter Eintrag nicht löschbar (\(meldung(s0)))") }
        let s = SecItemAdd(abfrage([kSecValueData as String: daten,
                                    kSecAttrLabel as String: dienst,
                                    kSecAttrDescription as String: "eBay App ID und Cert ID für LotScout"]) as CFDictionary, nil)
        guard s == errSecSuccess else { throw Fehler(text: "Schlüsselbund: Speichern fehlgeschlagen (\(meldung(s)))") }
    }

    /// Entfernt nur den Eintrag im Schlüsselbund; die Datei ~/.auktionsarchiv bleibt unberührt
    static func entfernen() throws {
        let s = SecItemDelete(abfrage() as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw Fehler(text: "Schlüsselbund: Entfernen fehlgeschlagen (\(meldung(s)))") }
    }

    static func meldung(_ s: OSStatus) -> String { (SecCopyErrorMessageString(s, nil) as String?) ?? "Code \(s)" }

    /// Prüfung der Eingabe ohne eBay-Abruf. nil = in Ordnung, sonst Hinweis.
    static func formFehler(appId: String, certId: String) -> String? {
        let a = appId.trimmingCharacters(in: .whitespacesAndNewlines), c = certId.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty || c.isEmpty { return "Bitte App ID und Cert ID eintragen." }
        if a.contains(" ") || c.contains(" ") { return "App ID und Cert ID enthalten keine Leerzeichen. Bitte die Werte vollständig kopieren." }
        if a.uppercased().contains("-SBX-") || c.uppercased().hasPrefix("SBX-") { return "Das ist ein Sandbox-Schlüssel (SBX). LotScout braucht den Production-Schlüssel (PRD)." }
        return nil
    }
}

/// Einstellungsbereich und Assistent "eBay-Zugang". Der Nutzer tippt seine Werte selbst ein; das Secret wird nie angezeigt.
struct EbayZugangAnsicht: View {
    @EnvironmentObject var z: AppZustand
    var assistent = false
    var fertig: (() -> Void)?
    @State private var appId = ""
    @State private var certId = ""
    @State private var meldung = ""
    @State private var meldungOk = false
    @State private var arbeitet = false
    @State private var aendern = false

    private var statusText: String {
        switch z.ebayZugangQuelle {
        case .schluesselbund: return "Eingerichtet, gespeichert im macOS-Schlüsselbund."
        case .datei: return "Eingerichtet über die Datei ~/.auktionsarchiv/ebay_production.json (bisheriger Weg)."
        case .keiner: return "Nicht eingerichtet. Ohne eBay-Zugang arbeitet LotScout nur mit den gespeicherten Daten."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if assistent {
                Text("eBay-Zugang einrichten").font(.title3).bold()
                Text("Für Abgleich und Suche braucht LotScout einen eigenen kostenlosen eBay-Schlüssel (Production). Er gehört Ihnen und wird nur auf diesem Mac im Schlüsselbund gespeichert.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("1. Im eBay-Entwicklerportal anmelden (eigenes Konto, Freischaltung kann rund einen Tag dauern).\n2. Unter Application Keys bei Production \"Create a keyset\" wählen.\n3. Bei \"Marketplace Account Deletion\" ein Abonnement einrichten oder eine Ausnahme beantragen; vorher bleibt der Schlüssel gesperrt.\n4. App ID (Client ID) und Cert ID (Client Secret) hier eintragen.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Image(systemName: z.ebayZugangQuelle == .keiner ? "exclamationmark.triangle" : "checkmark.seal")
                    .foregroundColor(z.ebayZugangQuelle == .keiner ? .orange : .green)
                Text(statusText).fixedSize(horizontal: false, vertical: true)
            }
            if z.ebayZugangQuelle == .keiner || aendern || assistent {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow { Text("App ID (Client ID)"); TextField("z. B. MeinName-LotScout-PRD-…", text: $appId).frame(width: 360) }
                    GridRow { Text("Cert ID (Client Secret)"); SecureField("wird nicht angezeigt", text: $certId).frame(width: 360) }
                }
                HStack {
                    Button(arbeitet ? "Wird geprüft …" : "Prüfen und speichern") { Task { await pruefenUndSpeichern() } }
                        .disabled(arbeitet).keyboardShortcut(.defaultAction)
                    if aendern { Button("Abbrechen") { aendern = false; appId = ""; certId = ""; meldung = "" } }
                }
            } else {
                HStack {
                    Button("Ändern …") { aendern = true; meldung = "" }
                    Button("Zugang prüfen") { Task { await nurPruefen() } }.disabled(arbeitet)
                    if z.ebayZugangQuelle == .schluesselbund {
                        Button("Aus dem Schlüsselbund entfernen") { entfernen() }
                    }
                }
            }
            if !meldung.isEmpty {
                Text(meldung).font(.caption).foregroundColor(meldungOk ? .green : .red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("eBay-Entwicklerportal öffnen") { NSWorkspace.shared.open(EbayZugang.portal) }
                Button("Anleitung bei eBay") { NSWorkspace.shared.open(EbayZugang.anleitung) }
                if assistent { Spacer(); Button(z.ebayZugangQuelle == .keiner ? "Später" : "Fertig") { fertig?() } }
            }
            if !assistent {
                Text("Der Schlüssel liegt nicht in den Einstellungen und nicht in der Datenbank und ist deshalb nicht Teil der Gesamtsicherung. Auf einem anderen Mac einmal neu eintragen.")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func pruefenUndSpeichern() async {
        let a = appId.trimmingCharacters(in: .whitespacesAndNewlines), c = certId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let f = EbayZugang.formFehler(appId: a, certId: c) { meldung = f; meldungOk = false; return }
        arbeitet = true; defer { arbeitet = false }
        let w = EbayZugang.Werte(app_id: a, cert_id: c)
        let (ok, text) = await z.ebay.pruefeZugang(w)
        guard ok else { meldung = text; meldungOk = false; return }
        do {
            try EbayZugang.speichern(w)
            z.ebayZugangAktualisieren()
            z.db?.ereignis("Info", "eBay-Zugang im Schlüsselbund gespeichert und geprüft")
            // Neue Datenbank ohne Kategoriebaum: gleich laden (sonst erst bei der wöchentlichen Prüfung)
            if let d = z.db, d.kategorieVersion(seite: 77) == nil { Task { await z.pruefeKategorien(erzwingen: true) } }
            appId = ""; certId = ""; aendern = false
            meldung = "Zugang geprüft und im Schlüsselbund gespeichert."; meldungOk = true
        } catch { meldung = error.localizedDescription; meldungOk = false }
    }

    private func nurPruefen() async {
        guard let (w, _) = EbayZugang.lesen() else { z.ebayZugangAktualisieren(); return }
        arbeitet = true; defer { arbeitet = false }
        let (ok, text) = await z.ebay.pruefeZugang(w)
        meldung = ok ? "Zugang in Ordnung." : text; meldungOk = ok
    }

    private func entfernen() {
        let a = NSAlert(); a.alertStyle = .warning
        a.messageText = "eBay-Zugang aus dem Schlüsselbund entfernen?"
        a.informativeText = (EbayZugang.ausDatei() != nil)
            ? "Danach nutzt LotScout wieder die Datei ~/.auktionsarchiv/ebay_production.json."
            : "Danach kann LotScout nichts mehr bei eBay abrufen, bis ein Schlüssel eingetragen ist. Der Schlüssel bei eBay selbst bleibt bestehen."
        a.addButton(withTitle: "Entfernen"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try EbayZugang.entfernen(); z.ebay.zugangGeaendert(); z.ebayZugangAktualisieren()
            z.db?.ereignis("Info", "eBay-Zugang aus dem Schlüsselbund entfernt")
            meldung = "Entfernt."; meldungOk = true
        } catch { meldung = error.localizedDescription; meldungOk = false }
    }
}

/// Assistent als Fenster über dem Hauptfenster: beim Start ohne Schlüssel und bei jedem eBay-Abruf ohne Schlüssel
struct EbayZugangAssistent: View {
    @EnvironmentObject var z: AppZustand
    var body: some View {
        EbayZugangAnsicht(assistent: true) { z.ebayZugangOffen = false }
            .environmentObject(z).padding(20).frame(width: 600).fixedSize(horizontal: false, vertical: true)
    }
}
