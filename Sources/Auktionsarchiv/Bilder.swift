import AppKit
import ImageIO

/// Bilder aus zwei Ordnern: dem BayWotch-Ordner pics (nur lesen, nie schreiben, verschieben oder löschen)
/// und einem eigenen Ordner für nachgeladene Bilder (Prototyp/pics_neu). Gleiche Nummer: pics hat Vorrang.
final class Bilder {
    let ordner: URL?         // BayWotch pics, nur lesen; nil = nicht mitlesen (Einstellungen > Speicherorte, 20.11.2026)
    let zusatz: URL          // nachgeladene Bilder
    private var index: [String: URL] = [:]
    private let cache = NSCache<NSString, NSImage>()
    private(set) var anzahlDateien = 0

    init(ordner: URL?, zusatz: URL, anlegen: Bool = true) {
        self.ordner = ordner; self.zusatz = zusatz
        if anlegen { try? FileManager.default.createDirectory(at: zusatz, withIntermediateDirectories: true) }   // anlegen = false beim Erststart ohne Datenbank (29.11.2026)
        lies(zusatz); if let ordner { lies(ordner) }   // pics zuletzt, überschreibt also gleiche Nummern
    }

    private func lies(_ dir: URL) {
        let namen = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        anzahlDateien += namen.count
        let rang = ["jpg": 0, "jpeg": 1, "png": 2, "gif": 3, "webp": 4]
        var lokal: [String: String] = [:]
        for n in namen {
            let url = URL(fileURLWithPath: n)
            let ext = url.pathExtension.lowercased()
            guard let r = rang[ext] else { continue }
            let nr = url.deletingPathExtension().lastPathComponent
            if let vorhanden = lokal[nr], let rv = rang[URL(fileURLWithPath: vorhanden).pathExtension.lowercased()], rv <= r { continue }
            lokal[nr] = n
        }
        for (nr, n) in lokal { index[nr] = dir.appendingPathComponent(n) }
    }

    func vorhanden(_ nummer: String) -> Bool { index[nummer] != nil }
    func dateiname(_ nummer: String) -> String? { index[nummer]?.lastPathComponent }

    /// Schreibt nur in den eigenen Ordner, nie nach pics.
    func speichere(_ nummer: String, daten: Data, endung: String) throws {
        let url = zusatz.appendingPathComponent("\(nummer).\(endung)")
        try daten.write(to: url, options: .atomic)
        index[nummer] = url
    }

    /// Löscht die Bilder der Nummern nur im eigenen Ordner (in den Papierkorb). pics bleibt unverändert.
    /// Ergebnis: (Dateien in den Papierkorb, Bilder in pics nicht angetastet).
    func entferne(_ nummern: [String]) -> (Int, Int) {
        let fm = FileManager.default
        var neu: [String: [String]] = [:]
        for n in (try? fm.contentsOfDirectory(atPath: zusatz.path)) ?? [] {
            neu[URL(fileURLWithPath: n).deletingPathExtension().lastPathComponent, default: []].append(n)
        }
        let picsPfad = ordner?.standardizedFileURL.path
        var weg = 0, bleiben = 0
        for nr in nummern {
            for datei in neu[nr] ?? [] {
                if (try? fm.trashItem(at: zusatz.appendingPathComponent(datei), resultingItemURL: nil)) != nil { weg += 1 }
            }
            if let u = index[nr] {
                if u.deletingLastPathComponent().standardizedFileURL.path == picsPfad { bleiben += 1 } else { index[nr] = nil }
            }
        }
        cache.removeAllObjects()
        return (weg, bleiben)
    }

    /// Verwaiste Bilder (28.11.2026): Bilddateien im eigenen Ordner, deren Name (ohne Endung) keine Artikelnummer der
    /// Datenbank ist, auch Dateien ohne Nummer im Namen. Nur Bildendungen; nie im BayWotch-Ordner pics.
    /// Leer, wenn der eigene Ordner gleich pics ist oder die Datenbank keine Artikel hat (Schutz vor Fehlgriff).
    func verwaisteDateien(artikel: Set<String>) -> [String] {
        guard !artikel.isEmpty else { return [] }
        if let o = ordner, o.standardizedFileURL.path == zusatz.standardizedFileURL.path { return [] }
        let endungen: Set<String> = ["jpg", "jpeg", "png", "gif", "webp"]
        let namen = (try? FileManager.default.contentsOfDirectory(atPath: zusatz.path)) ?? []
        return namen.filter { n in
            let u = URL(fileURLWithPath: n)
            return !n.hasPrefix(".") && endungen.contains(u.pathExtension.lowercased()) && !artikel.contains(u.deletingPathExtension().lastPathComponent)
        }.sorted()
    }

    /// Legt die genannten Dateien des eigenen Ordners in den Papierkorb. Ergebnis: Anzahl.
    func entferneDateien(_ namen: [String]) -> Int {
        var weg = 0
        for n in namen where !n.contains("/") {
            let url = zusatz.appendingPathComponent(n)
            if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil {
                weg += 1
                let nr = URL(fileURLWithPath: n).deletingPathExtension().lastPathComponent
                if index[nr] == url { index[nr] = nil }
            }
        }
        cache.removeAllObjects()
        return weg
    }

    /// Schutzgrenze: Mehr als die Hälfte des Ordners (und mehr als 100 Dateien) als verwaist gilt als Fehlgriff
    /// (z. B. falsche Datenbank geöffnet); dann wird nichts gelöscht.
    static func verwaistZuViele(_ verwaist: Int, gesamt: Int) -> Bool { verwaist > 100 && verwaist * 2 > gesamt }

    func bild(_ nummer: String, max: Int) -> NSImage? {
        guard let url = index[nummer] else { return nil }
        let key = "\(url.path)#\(max)" as NSString
        if let b = cache.object(forKey: key) { return b }
        guard let quelle = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opt: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceThumbnailMaxPixelSize: max,
                                    kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(quelle, 0, opt as CFDictionary) else { return nil }
        let b = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(b, forKey: key)
        return b
    }
}
