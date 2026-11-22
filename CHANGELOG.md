# Änderungen

Format: jede Fassung mit Datum, darunter die Änderungen in kurzen Punkten.
Versionsnummern: dritte Stelle Fehlerkorrekturen, zweite Stelle neue Funktionen, erste Stelle große Brüche.

## 0.9.0 (in Vorbereitung)

Erste öffentliche Fassung.

- eBay-Suche, Artikel speichern, Ordner mit Suchmasken, Abgleich laufender und beendeter Angebote über die eBay Browse API
- Lokale Suche, Nummernsuche, Statistik, Preisgruppen mit Vergleichspreis und Max-Gebot, Preis- und Mengenhistorie
- Transaktionen eines Artikels anzeigen, Export als CSV mit Feldauswahl
- Datenbank sichern, prüfen, komprimieren, wiederherstellen; Gesamtsicherung mit Bildern und Einstellungen
- eBay-Zugang mit eigenem Schlüssel, gespeichert im macOS-Schlüsselbund
- Erster Start legt eine leere Datenbank an (Vorgabe Dokumente/LotScout, Ort frei wählbar)
- Updates behalten die Datenbank: Schemastand in der Datenbank, vor jedem Anheben automatische Sicherung
