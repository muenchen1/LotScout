# LotScout

LotScout ist ein Programm für macOS, mit dem Sie eBay-Angebote beobachten, speichern und auswerten: eigene Suchen in Ordnern, Abgleich laufender Angebote, Preis- und Mengenhistorie, Preisgruppen mit Vergleichspreis und Max-Gebot, Statistik und Export. Alle Daten liegen in einer SQLite-Datenbank auf Ihrem Mac.

LotScout ist ein privates Projekt und steht in keiner Verbindung zu eBay.

## Voraussetzungen

- macOS 14 (Sonoma) oder neuer, Intel oder Apple Silicon
- ein eigener, kostenloser eBay-Entwicklerschlüssel (Production), siehe unten. Ohne Schlüssel läuft LotScout, kann aber keine neuen Daten von eBay holen.

## Installation

1. Unter **Releases** die Datei `LotScout-<Version>.zip` herunterladen und entpacken.
2. `LotScout.app` in einen Ordner Ihrer Wahl ziehen, zum Beispiel Programme.
3. Erster Start: Das Programm ist nicht bei Apple notarisiert. macOS meldet deshalb beim ersten Öffnen, dass es den Entwickler nicht prüfen kann. Öffnen Sie dann **Systemeinstellungen > Datenschutz & Sicherheit** und wählen Sie bei der Meldung zu LotScout **Dennoch öffnen**. Danach startet LotScout normal.
4. Beim ersten Start fragt LotScout, wo die Daten liegen sollen:
   - **In Dokumente/LotScout anlegen** (Vorgabe), oder
   - **Anderen Ort wählen …**.
   LotScout legt dort eine leere Datenbank sowie die Ordner Bilder und Sicherungen an und startet neu.

## eBay-Zugang einrichten

eBay erlaubt nicht, Entwicklerschlüssel weiterzugeben. Jeder Nutzer braucht deshalb seinen eigenen Schlüssel.

1. Auf [developer.ebay.com](https://developer.ebay.com) ein Entwicklerkonto anlegen (getrennt vom normalen eBay-Konto; die Freischaltung kann etwa einen Tag dauern).
2. Unter **Application Keys** einen Anwendungsnamen eingeben und bei **Production** ein Keyset erzeugen. Sie erhalten App ID, Dev ID und Cert ID.
3. Bevor der Production-Schlüssel funktioniert, verlangt eBay eine Einstellung zu **Marketplace Account Deletion** (Meldungen über gelöschte eBay-Konten):
   - **Weg A, abonnieren:** Sie betreiben einen kleinen Empfangsdienst mit eigener Adresse und Prüfzeichen (Verification Token). Eine Vorlage folgt in einer späteren Fassung.
   - **Weg B, Ausnahme:** Im Entwicklerportal eine Ausnahme beantragen. Wählen Sie nur einen Grund, der auf Ihre Nutzung tatsächlich zutrifft; LotScout speichert Angebotsdaten mit Verkäufernamen lokal.
   Die Entscheidung und Verantwortung liegt bei Ihnen. Quelle: [eBay, Marketplace Account Deletion](https://developer.ebay.com/develop/guides/sell/marketplace-user-account-deletion).
4. In LotScout **LotScout > Einstellungen …**, Bereich **eBay-Zugang**: **App ID (Client ID)** und **Cert ID (Client Secret)** eintragen und **Prüfen und speichern** wählen. Fehlt der Schlüssel, öffnet LotScout diesen Dialog auch selbst, sobald Sie eine eBay-Funktion nutzen.

Der Schlüssel wird nur im macOS-Schlüsselbund gespeichert, nicht in den Einstellungen und nicht in der Datenbank. Er ist deshalb nicht Teil der Gesamtsicherung; auf einem anderen Mac tragen Sie ihn einmal neu ein.

**Bitte posten Sie Ihre Schlüssel nie in Issues, Screenshots oder Protokollen.**

## Updates und Ihre Daten

- Eine neue Fassung ersetzt nur `LotScout.app`. Datenbank, Bilder, Sicherungen und Einstellungen bleiben, wo sie sind.
- Braucht eine neue Fassung zusätzliche Felder in der Datenbank, ergänzt sie diese beim ersten Start. Vorher legt sie automatisch eine geprüfte Sicherung an (`Sicherungen/LotScout_vor_Update_…sqlite` neben der Datenbank). Es werden nie Tabellen oder Spalten gelöscht.
- Eine ältere Fassung öffnet keine Datenbank, die schon von einer neueren Fassung angehoben wurde, und verändert sie nicht.
- Empfehlung: vor jedem Update **Datenbank > Gesamtsicherung (Datenbank, Bilder, Einstellungen, Programm) …** ausführen.

## Selbst bauen

Mit installierten Xcode Command Line Tools:

```sh
sh bauen.sh
```

Das Skript baut eine Universal-Fassung (Intel und Apple Silicon), signiert sie ad hoc und legt `build/LotScout.app` sowie `build/LotScout-<Version>.zip` an.

## Versionen

Die Versionsnummer steht in `Info.plist` und in **LotScout > Über LotScout**. Änderungen je Fassung stehen in [CHANGELOG.md](CHANGELOG.md).

## Lizenz

MIT, siehe [LICENSE](LICENSE). Die Software wird ohne Gewähr bereitgestellt. Für die Einhaltung der eBay-Bedingungen bei der Nutzung Ihres Schlüssels sind Sie selbst verantwortlich.
