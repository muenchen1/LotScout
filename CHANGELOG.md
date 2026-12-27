# Änderungen

Format: jede Fassung mit Datum, darunter die Änderungen in kurzen Punkten.
Versionsnummern: dritte Stelle Fehlerkorrekturen, zweite Stelle neue Funktionen, erste Stelle große Brüche.

## 1.1.0 (27.12.2026)

- Preis- und Mengenhistorie jetzt für alle Angebote, auch Auktionen: zusätzlich Gebotspreis und Zahl der Gebote; jede Zeile enthält den vollständigen Stand. Artikel ohne eigenen Stand bekommen ihn beim nächsten Abgleich
- Rechtsklick auf Artikel in der Liste öffnet ein Menü mit den passenden Funktionen (bei eBay öffnen, Historie, Abgleichen, Beobachten, Notiz, Preisgruppe, Verschieben, Ignorieren, Löschen, Exportieren und weitere); gilt für alle markierten Artikel
- Ordner lassen sich im Ordnerbaum mit der Maus auf einen anderen Ordner ziehen; auf der Kopfzeile "Ordner" losgelassen kommen sie auf die oberste Ebene
- Nummern Suche bei eBay: beendete, verkaufte Artikel zeigen jetzt den grünen Haken statt des gelben Smileys (verkauft = verkaufte Menge oder bei Auktionen Gebote; bei schon gespeicherten Artikeln zusätzlich aus der Datenbank)
- Datenbank: wird beim ersten Start ergänzt (Schemastand 3); vorher legt LotScout automatisch eine Sicherung an. Fassung 1.0.0 und ältere öffnen die Datenbank danach nicht mehr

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
