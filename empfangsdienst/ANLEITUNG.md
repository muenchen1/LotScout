# Empfangsdienst für die eBay-Pflicht "Marketplace Account Deletion"

Diese Vorlage richtet den Dienst ein, den eBay für jeden Production-Schlüssel verlangt (Hintergrund: README, Abschnitt "Die eBay-Pflicht Marketplace Account Deletion"). Er läuft bei Cloudflare rund um die Uhr, auch wenn Ihr Mac aus ist. LotScout selbst ruft den Dienst nicht auf.

**Was der Dienst tut:** Er beantwortet die Prüfanfrage von eBay, nimmt Löschmeldungen an, prüft deren Unterschrift bei eBay und speichert sie 90 Tage in einer kleinen Datenbank bei Cloudflare.

**Kosten:** Der kostenlose Cloudflare-Tarif reicht. Laut Cloudflare (Stand November 2026) enthält er für Workers 100.000 Anfragen pro Tag und für D1 100.000 geschriebene Zeilen pro Tag bei 5 GB Speicher; die Grenzen sind harte Stopps, ohne Kosten. Quelle: https://developers.cloudflare.com/workers/platform/pricing

**Zeitbedarf:** geschätzt eine Stunde.

**Was Sie vorher brauchen:**
- Ihren eBay-Production-Schlüssel (App ID und Cert ID, siehe README)
- die Datei `worker.js` aus diesem Ordner

Hinweis: Die Bezeichnungen im Cloudflare-Dashboard sind so notiert, wie sie im November 2026 hießen. Cloudflare ändert seine Oberfläche gelegentlich; sinngemäß sind die Schritte gleich.

## Teil 1: Cloudflare-Konto

1. https://dash.cloudflare.com öffnen und ein kostenloses Konto anlegen (E-Mail und Passwort geben Sie selbst ein).

Kontrollpunkt: Sie sehen das Cloudflare-Dashboard.

## Teil 2: Datenbank anlegen (D1)

1. Im Dashboard links **Storage & Databases > D1 SQL Database** öffnen.
2. **Create** wählen.
3. Name: `ebay_kontoloeschung`. Standort: Vorgabe lassen.
4. **Create** bestätigen.

Kontrollpunkt: Die Datenbank `ebay_kontoloeschung` erscheint in der Liste.

## Teil 3: Dienst anlegen (Worker)

1. Links **Workers & Pages** öffnen, **Create** wählen, dann **Start with Hello World**.
2. Name: `ebay-kontoloeschung`. **Deploy** wählen.
3. Die Adresse des Dienstes notieren. Sie hat die Form `https://ebay-kontoloeschung.<ihr-name>.workers.dev/`.
4. **Edit code** wählen, den gesamten Beispielcode löschen, den Inhalt von `worker.js` einfügen, **Deploy** wählen.

Kontrollpunkt: Die Adresse im Browser zeigt `ok`.

## Teil 4: Datenbank verbinden

1. Im Worker **Settings > Bindings** öffnen, **Add** wählen, Art **D1 database**.
2. Variable name: `DB` (genau so, in Großbuchstaben).
3. D1 database: `ebay_kontoloeschung`.
4. Speichern bzw. **Deploy**.

## Teil 5: Einstellungen und Geheimwerte

Im Worker **Settings > Variables and Secrets** öffnen und vier Einträge anlegen:

| Name | Art | Wert |
|---|---|---|
| `ENDPOINT` | Text | Ihre Adresse aus Teil 3, genau so, wie Sie sie später bei eBay eintragen, mit `/` am Ende |
| `VERIFICATION_TOKEN` | Secret | ein selbst erzeugtes Kennwort mit 32 bis 80 Zeichen aus Buchstaben und Ziffern. Zum Erzeugen im Terminal: `openssl rand -hex 24` (ergibt 48 Zeichen). Gut aufbewahren, Sie brauchen es in Teil 7. |
| `EBAY_CLIENT_ID` | Secret | App ID (Client ID) Ihres Production-Schlüssels |
| `EBAY_CLIENT_SECRET` | Secret | Cert ID (Client Secret) Ihres Production-Schlüssels |

App ID und Cert ID braucht der Dienst, um die Unterschrift der eBay-Meldungen bei eBay zu prüfen. Danach **Deploy**.

## Teil 6: Dienst prüfen

1. Im Browser `https://<ihre-adresse>/?challenge_code=test` öffnen.
2. Erwartet: eine Zeile wie `{"challengeResponse":"…"}`. Steht dort `Token fehlt` oder `ENDPOINT fehlt`, fehlt ein Eintrag aus Teil 5.

## Teil 7: Bei eBay eintragen

1. https://developer.ebay.com anmelden, **Application Keys** öffnen, beim Production-Keyset den Link zu den Benachrichtigungen (**Alerts & Notifications**) wählen.
2. Feld **Email to notify if marketplace account deletion notification endpoint is down**: Ihre E-Mail-Adresse, **Save**.
3. Feld für den Endpunkt (Marketplace account deletion notification endpoint): Ihre Adresse aus Teil 3 (gleich wie `ENDPOINT`).
4. Feld **Verification token**: das Kennwort aus Teil 5. **Save**.
5. **Send Test Notification** wählen.

Kontrollpunkt: eBay meldet, dass Einstellungen gespeichert und die Testmeldung gesendet wurden; der Hinweis, dass Ihr Keyset deaktiviert ist, verschwindet.

Optional: Die gespeicherten Meldungen zeigt `https://<ihre-adresse>/liste` (nur mit dem Kennwort als `Authorization: Bearer <Kennwort>`, zum Beispiel mit `curl`).

## Prüfung der Vorlage (für Entwickler)

`node test_worker.mjs worker.js` (Node 22 oder neuer) prüft Unterschriften, doppelte Meldungen, Fehlerfälle und die Prüfanfrage mit nachgebildeter Datenbank, ohne Netzzugriff.
