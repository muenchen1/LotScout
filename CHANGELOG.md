# Änderungen

Format: jede Fassung mit Datum, darunter die Änderungen in kurzen Punkten.
Versionsnummern: dritte Stelle Fehlerkorrekturen, zweite Stelle neue Funktionen, erste Stelle große Brüche.

## 1.0.0 (04.12.2026)

Erste stabile Fassung: Erstinstallation aus dem Release und Update von 0.9.0 auf einem zweiten Mac geprüft; Daten, Suchmasken und Einstellungen bleiben beim Update erhalten.

- Fenstertitel nur noch "LotScout" (vorher mit altem Arbeitsnamen "Prototyp v2")
- Verkäuferfeld: neuer Dialog über "…" mit einem Verkäufer je Zeile (einzeln hinzufügen und entfernen, früher verwendete Verkäufer einzeln übernehmen)
- Fehlt beim Start der Bilderordner, obwohl die Datenbank da ist, fragt LotScout nach, statt still einen leeren Ordner anzulegen; "Fehlende Bilder nachladen" bricht ohne Bilderordner ab
- Meldung "attempt to write a readonly database" mit Hinweis, dass der LotScout-Ordner wohl bei laufendem Programm verschoben wurde
- README: genauere Angabe, wo Daten, Bilder, Einstellungen und Schlüssel liegen
- Hauptfenster: Startgröße 1500 x 900, Mindestbreite 1440; der obere Bereich behält seine nötige Breite, die Ordnerspalte gibt nach. Vorher war der Inhalt bei der Standardbreite links und rechts abgeschnitten

## 0.9.0 (29.11.2026)

Erste öffentliche Fassung.

- eBay-Suche, Artikel speichern, Ordner mit Suchmasken, Abgleich laufender und beendeter Angebote über die eBay Browse API
- Lokale Suche, Nummernsuche, Statistik, Preisgruppen mit Vergleichspreis und Max-Gebot, Preis- und Mengenhistorie
- Transaktionen eines Artikels anzeigen, Export als CSV mit Feldauswahl
- Datenbank sichern, prüfen, komprimieren, wiederherstellen; Gesamtsicherung mit Bildern und Einstellungen
- eBay-Zugang mit eigenem Schlüssel, gespeichert im macOS-Schlüsselbund
- Erster Start legt eine leere Datenbank an (Vorgabe Dokumente/LotScout, Ort frei wählbar)
- Updates behalten die Datenbank: Schemastand in der Datenbank, vor jedem Anheben automatische Sicherung
- Wiederherstellen lehnt Sicherungen aus einer neueren LotScout-Fassung ab, bevor etwas ersetzt wird
- Sicherungen aufbewahren: je Art nur die neuesten (Vorgabe 1, einstellbar), ältere in den Papierkorb; unfertige Gesamtsicherungen bleiben unberührt
- Beim Beenden während einer Sicherung oder eines Abgleichs fragt LotScout nach, damit nichts abgebrochen wird
- Zustand einheitlich Neu, Gebraucht, Ersatzteil (alle eBay-Zustände werden zugeordnet), auch in Suchtreffern
- Preisfilter: Treffer außerhalb des Bereichs werden ausgeblendet (eBay liefert Auktionen knapp unter der Untergrenze)
- Mehrere Artikel markiert: Details zeigen den zuletzt markierten Artikel
- Erkennung des eBay-Platzhalterbilds über die Prüfsumme statt über die Bildgröße
- Mengen bei Varianten (Artikelgruppen) werden über alle Varianten summiert
- CSV-Export: Versand als Zahl, Selbstabholer als "nur Abholung"
- Artikelliste: Spalten Merker und Daten sortieren nach dem, was sie anzeigen (seit 28.11.2026)
- Abgleich: Festpreisangebote, die eBay nicht mehr liefert (HTTP 404) und deren Ende mehr als 31 Tage zurückliegt, gelten sofort als beendet (angenommen); Auktionen weiter erst nach 90 Tagen (seit 28.11.2026)
- Aufräumen beim Beenden: neue Schalter "Verwaiste Bilder löschen" und "Bilder der Artikel in Gelöschte Objekte und Ignorieren löschen", jeweils in den Papierkorb und mit Schutzgrenze (seit 28.11.2026)
- Erster Start: Wer im Dialog "Keine LotScout-Datenbank gefunden" Beenden wählt, behält keinen leeren Ordner Dokumente/LotScout mit Sperrdatei mehr zurück (seit 29.11.2026)
