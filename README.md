# LotScout

> **English summary:** LotScout is a macOS app for watching, saving and analysing eBay listings: saved searches in folders, regular updates of running listings, price and quantity history, price groups and statistics. Your listings are stored in a local SQLite database on your Mac and images in a separate folder; settings and your eBay key are kept separately (the key in the macOS Keychain). Only eBay account deletion notices go to the notification service you set up yourself. The user interface is currently **German only** and the app is set up for **ebay.de** (prices and shipping for delivery to Germany). To fetch data from eBay you need your own free eBay developer key; eBay does not allow sharing keys. Licence: MIT.

LotScout ist ein Programm für macOS, mit dem Sie eBay-Angebote beobachten, speichern und auswerten: eigene Suchen in Ordnern, Abgleich laufender Angebote, Preis- und Mengenhistorie, Preisgruppen mit Vergleichspreis und Max-Gebot, Statistik und Export. Ihr Artikelbestand liegt in einer SQLite-Datenbank auf Ihrem Mac, die Bilder in einem eigenen Ordner daneben; Einstellungen und Ihr eBay-Schlüssel werden getrennt gespeichert (der Schlüssel im macOS-Schlüsselbund). Nur die von eBay geschickten Kontolöschmeldungen landen beim Empfangsdienst (siehe unten).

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
   LotScout legt dort eine leere Datenbank und den Ordner Bilder an und startet neu. Der Ordner Sicherungen entsteht bei der ersten Sicherung.

## Warum ein eigener eBay-Schlüssel?

Naheliegend wäre, dass LotScout einfach die eBay-Seiten aufruft und die Angaben daraus abliest, so wie Sie es im Browser tun. Das macht LotScout bewusst nicht:

- **eBay verbietet es.** Die eBay-Nutzungsbedingungen untersagen, eBay ohne ausdrückliche Erlaubnis mit Robotern, Scrapern, Werkzeugen zur Datenerfassung oder anderen automatisierten Mitteln zu nutzen ([eBay User Agreement](https://www.ebay.com/help/policies/member-behavior-policies/user-agreement?id=4259), Abschnitt "Using eBay"). Wer es trotzdem tut, riskiert die Sperre seines eBay-Kontos.
- **Es wäre unzuverlässig.** Die Webseiten sind für Menschen gemacht und ändern ihren Aufbau häufig. Ein Programm, das sie ausliest, liefert dann plötzlich falsche oder gar keine Werte.

Für Programme bietet eBay eine eigene, offizielle Schnittstelle an (die eBay Browse API). Sie liefert die Angaben geordnet und eindeutig: Preis mit Währung, Gebote, verkaufte und verfügbare Menge, Ende, Versandkosten nach Deutschland, Bilder. Genau diese Schnittstelle nutzt LotScout.

Der Zugang zur Schnittstelle läuft über einen Entwicklerschlüssel:

- Der Schlüssel ist **kostenlos**, gehört aber einer bestimmten Person. Laut eBay-Lizenz darf er nicht an andere weitergegeben werden ([eBay API License Agreement](https://developer.ebay.com/support/api-license-agreement)). Deshalb kann LotScout keinen Schlüssel mitliefern, und jeder Nutzer legt sich seinen eigenen an.
- eBay begrenzt die Zahl der Abrufe je Schlüssel und Tag. Für eine private Sammlung mit einigen tausend Artikeln reicht das gut aus.
- LotScout fragt mit dem Schlüssel nur öffentliche Angebotsdaten ab. Es meldet sich nicht mit Ihrem eBay-Konto an und kann weder bieten noch kaufen.

## eBay-Zugang einrichten

eBay erlaubt nicht, Entwicklerschlüssel weiterzugeben. Jeder Nutzer braucht deshalb seinen eigenen Schlüssel.

1. Auf [developer.ebay.com](https://developer.ebay.com) ein Entwicklerkonto anlegen (getrennt vom normalen eBay-Konto; die Freischaltung kann etwa einen Tag dauern).
2. Unter **Application Keys** einen Anwendungsnamen eingeben und bei **Production** ein Keyset erzeugen. Sie erhalten App ID, Dev ID und Cert ID.
3. Bevor der Production-Schlüssel funktioniert, verlangt eBay eine Einstellung zu **Marketplace Account Deletion**. Das ist der aufwendigste Schritt; Einzelheiten im nächsten Abschnitt.
4. In LotScout **LotScout > Einstellungen …**, Bereich **eBay-Zugang**: **App ID (Client ID)** und **Cert ID (Client Secret)** eintragen und **Prüfen und speichern** wählen. Fehlt der Schlüssel, öffnet LotScout diesen Dialog auch selbst, sobald Sie eine eBay-Funktion nutzen.

Der Schlüssel wird nur im macOS-Schlüsselbund gespeichert, nicht in den Einstellungen und nicht in der Datenbank. Er ist deshalb nicht Teil der Gesamtsicherung; auf einem anderen Mac tragen Sie ihn einmal neu ein.

**Bitte posten Sie Ihre Schlüssel nie in Issues, Screenshots oder Protokollen.**

## Die eBay-Pflicht "Marketplace Account Deletion" (ehrlich erklärt)

Dieser Schritt ist eine Vorgabe von eBay für **jeden** Production-Schlüssel; LotScout selbst ruft die Meldungen nicht ab. Er ist für jemanden, der einfach nur seine Artikel verwalten will, leider der komplizierteste Teil.

**Worum es geht:** Wenn ein eBay-Mitglied sein Konto löscht, informiert eBay alle Entwickler, damit diese gespeicherte Daten des Mitglieds löschen können. Dafür muss jeder Entwickler eine Empfangsstelle angeben. Solange das nicht geregelt ist, schaltet eBay den Schlüssel nicht frei.

**Eine E-Mail-Adresse reicht nicht.** eBay verlangt eine Internetadresse mit https, unter der rund um die Uhr ein kleines Programm (ein "Empfangsdienst") läuft. Dieses Programm muss
- eine Prüfanfrage von eBay sofort mit einem berechneten Prüfwert beantworten (aus einem Prüfcode, einem selbst gewählten Kennwort mit 32 bis 80 Zeichen und der eigenen Adresse),
- jede Löschmeldung sofort bestätigen.

Die E-Mail-Adresse, die eBay zusätzlich abfragt, dient nur als Warnadresse, falls der Empfangsdienst nicht erreichbar ist. Ist er länger nicht erreichbar, schickt eBay die Meldungen erneut und nach 24 Stunden eine Warnung; wird das nicht innerhalb von 30 Tagen behoben, kann eBay den Zugang zu den Entwicklerwerkzeugen oder zur Schnittstelle einschränken. Quelle: [eBay, Marketplace Account Deletion](https://developer.ebay.com/develop/guides/sell/marketplace-user-account-deletion).

**Ihre zwei Möglichkeiten:**

| | Weg A: eigener Empfangsdienst | Weg B: Ausnahme beantragen |
|---|---|---|
| Was Sie tun | den Dienst aus der Vorlage bei Cloudflare einrichten (kostenloser Tarif), Adresse und Kennwort bei eBay eintragen, Testmeldung senden | im Entwicklerportal den Schalter "Not persisting eBay data" setzen und einen Grund wählen |
| Aufwand | einmalig, geschätzt eine Stunde; technisches Grundverständnis hilfreich | wenige Minuten |
| Laufend | Dienst muss erreichbar bleiben; die empfangenen Meldungen liegen beim Empfangsdienst (Cloudflare), nicht in LotScout. Wie Sie mit lokal gespeicherten Daten gemeldeter Mitglieder umgehen, entscheiden Sie selbst; eBay erwartet, dass gespeicherte Daten gemeldeter Mitglieder behandelt werden | keiner |
| Passt zu LotScout? | ja | nur eingeschränkt: Die Ausnahme setzt voraus, dass Sie **keine eBay-Daten speichern**. LotScout speichert aber Angebotsdaten mit Verkäufernamen auf Ihrem Mac. Falsche Angaben können laut eBay zu Strafen oder zur Sperre führen. |

Die Entscheidung und die Verantwortung gegenüber eBay liegen bei Ihnen. Für Weg A liegt eine fertige Vorlage mit Schritt-für-Schritt-Anleitung im Ordner [empfangsdienst](empfangsdienst/ANLEITUNG.md): Sie richtet den Dienst bei Cloudflare ein (kostenloser Tarif), wo er rund um die Uhr läuft, auch wenn Ihr Mac aus ist.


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
