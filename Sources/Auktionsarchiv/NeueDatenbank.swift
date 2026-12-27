import Foundation
import SQLite3

/// Neue leere LotScout-Datenbank ohne Vorlage (21.11.2026, Wunsch Nutzer: "Sollte nicht, wenn keine Datenbank gefunden wird, eine erstellt werden?").
/// Schema und Grunddaten stammen aus der leeren Datenbank vom 21.11.2026 (Schema der Betriebsdatenbank, Version 33):
/// Währungen, Feldinfo, Ordner 1 "Gelöschte Objekte" und 2 "Ignorieren". Der eBay-Kategoriebaum fehlt bewusst
/// (17.051 Einträge); er wird bei der ersten Kategorieprüfung mit eBay-Zugang geladen.
enum NeueDatenbank {
    static let aufbau: [String] = [
        #"""
CREATE TABLE feldinfo (tabelle TEXT, feld TEXT, herkunft TEXT, einheit TEXT)
"""#,
        #"""
CREATE TABLE archiv_umzug (tabelle TEXT, schluessel TEXT, feld TEXT, wert TEXT)
"""#,
        #"""
CREATE TABLE umzug_meldung (art TEXT, schluessel TEXT, text TEXT)
"""#,
        #"""
CREATE TABLE waehrung (id INTEGER PRIMARY KEY, code TEXT NOT NULL, symbol TEXT NOT NULL, beleg TEXT)
"""#,
        #"""
CREATE TABLE ordner (id INTEGER PRIMARY KEY, name TEXT NOT NULL, ueberordner_id INTEGER, anzeigen INTEGER NOT NULL DEFAULT 0, ist_laufend INTEGER NOT NULL DEFAULT 0, "expanded" INTEGER, "folder_function" INTEGER, "folder_level" INTEGER, "folder_activated" INTEGER, "last_scan" TEXT, "update_date" TEXT, "load_pics" INTEGER, "load_desc" INTEGER, "note_text" TEXT, "search_type" INTEGER, aufraeumen_schutz INTEGER)
"""#,
        #"""
CREATE TABLE artikelgruppe (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, neupreis_e4 INTEGER, max_gebot_e4 INTEGER, ziel_ordner_id INTEGER REFERENCES ordner(id), alt_id INTEGER, preis_waehrung TEXT, preis_bezeichnung TEXT, max_waehrung TEXT, max_bezeichnung TEXT)
"""#,
        #"""
CREATE TABLE gruppenpreis_historie (artikelgruppe_id INTEGER NOT NULL REFERENCES artikelgruppe(id), reihenfolge INTEGER NOT NULL, zeitraum TEXT NOT NULL, preis_e4 INTEGER NOT NULL, waehrung TEXT, PRIMARY KEY (artikelgruppe_id, zeitraum))
"""#,
        #"""
CREATE TABLE artikel (article_no TEXT PRIMARY KEY, ordner_id INTEGER NOT NULL REFERENCES ordner(id),
  artikelgruppe_id INTEGER REFERENCES artikelgruppe(id), neupreis_e4 INTEGER, max_gebot_e4 INTEGER,
  preis_zusammensetzung TEXT, notiz_baywotch TEXT, notiz_preisersparnis TEXT, "article_name" TEXT, "subtitle" TEXT, "current_bid" INTEGER, "start_price" INTEGER, "currency_id" INTEGER, "bid_count" INTEGER, "quant_total" INTEGER, "quant_sold" INTEGER, "quant_bestoffersold" INTEGER, "start" TEXT, "ends" TEXT, "origin_end" TEXT, "seller_id" INTEGER, "finished" INTEGER, "watch" INTEGER, "invalid" INTEGER, "invalid_err_code" INTEGER, "buyitnow_price" INTEGER, "picture" INTEGER, "pic_saved" INTEGER, "pic_url" TEXT, "private_auction" INTEGER, "auction_type" INTEGER, "insert_date" TEXT, "update_date" TEXT, "cat_1_id" INTEGER, "article_desc" TEXT, "desc_textonly" INTEGER, "countrycode" INTEGER, "saved" INTEGER, "kombi_ends_buynow" INTEGER, "completed_data" INTEGER, "location" TEXT, "pieces_per_lot" INTEGER, "condition" INTEGER, "revised" INTEGER, "highlight" INTEGER, "bold" INTEGER, "paypal_accept" INTEGER, "top_search" INTEGER, "top_home" INTEGER, "shipping_to" INTEGER, "reserve_price_set" INTEGER, "reserve_price_met" INTEGER, "shipping_cost" INTEGER, "shipping_cost_prop" INTEGER, "pic_xxl" INTEGER, "pic_diashow" INTEGER, "pic_count" INTEGER, "design_template" INTEGER, "gallery_prop" INTEGER, "first_save_source" INTEGER, "exchange_rate" REAL, "exchange_currency" INTEGER, "reserve_price" INTEGER, "border" INTEGER, "secchance_orgno" TEXT, "item_site_id" INTEGER, "bestoffer_prop" INTEGER, "bestoffer_price" INTEGER, "newly_saved" INTEGER, "premium" INTEGER, "quant_sold_trans" INTEGER, "outofstock" INTEGER, "variation" INTEGER, "ean" TEXT, "vari_upper_price" INTEGER, kaufoptionen TEXT, land_iso TEXT, kategorie_pfad TEXT, versand_nach TEXT, mindestgebot_e4 INTEGER, bieter INTEGER, ende_angenommen INTEGER, neupreis_waehrung TEXT, max_gebot_waehrung TEXT)
"""#,
        #"""
CREATE TABLE transaktion ("tid" TEXT, "article_no" TEXT, "quantity_purchased" INTEGER, "purchase_date" TEXT, "create_date" TEXT, "best_offer" INTEGER, "price" INTEGER)
"""#,
        #"""
CREATE TABLE menge ("article_no" TEXT, "update_date" TEXT, "quantity_sold" INTEGER)
"""#,
        #"""
CREATE TABLE verkaeufer ("id" INTEGER, "user_name" TEXT, "profile" INTEGER, "positive_feedback" INTEGER, "private_profile" INTEGER, "insert_date" TEXT, "update_date" TEXT, "name_changed" INTEGER, "businesstype" INTEGER, "ignore_seller" INTEGER, "shop_type" INTEGER)
"""#,
        #"""
CREATE TABLE kategorie ("id" INTEGER, "cat_id" INTEGER, "cat_parent" INTEGER, "cat_desc" TEXT, "cat_level" INTEGER, "cat_site_id" INTEGER, "cat_nest_l" INTEGER, "cat_nest_r" INTEGER, "cat_has_child" INTEGER, "cat_path" TEXT)
"""#,
        #"""
CREATE TABLE suchmaske ("id" INTEGER, "filter_name" TEXT, "filter_value" TEXT, "folder_id" INTEGER)
"""#,
        #"""
CREATE TABLE system ("key_text" TEXT, "value_text" TEXT)
"""#,
        #"""
CREATE TABLE bild (article_no TEXT NOT NULL, dateiname TEXT NOT NULL PRIMARY KEY)
"""#,
        #"""
CREATE TABLE aenderungsprotokoll (zeitpunkt TEXT NOT NULL, article_no TEXT NOT NULL, feld TEXT NOT NULL, alt TEXT, neu TEXT)
"""#,
        #"""
CREATE TABLE ereignisprotokoll (zeitpunkt TEXT NOT NULL, art TEXT NOT NULL, text TEXT NOT NULL)
"""#,
        #"""
CREATE TABLE api_protokoll (zeitpunkt TEXT NOT NULL, aufruf TEXT NOT NULL, status INTEGER)
"""#,
        #"""
CREATE TABLE geloeschte_ordnernummer (id INTEGER PRIMARY KEY, zeitpunkt TEXT)
"""#,
        #"""
CREATE TABLE artikel_extra (article_no TEXT PRIMARY KEY, bilder TEXT, merkmale TEXT, geladen TEXT)
"""#,
        #"""
CREATE TABLE preis_menge_historie (article_no TEXT NOT NULL, zeitpunkt TEXT NOT NULL, waehrung TEXT,
    sofortpreis_e4 INTEGER, menge_angeboten INTEGER, menge_verkauft INTEGER, quelle TEXT NOT NULL, gebot_e4 INTEGER, gebote INTEGER)
"""#,
        #"""
CREATE TABLE maxgebot_historie (artikelgruppe_id INTEGER NOT NULL REFERENCES artikelgruppe(id), reihenfolge INTEGER NOT NULL, zeitraum TEXT NOT NULL, preis_e4 INTEGER NOT NULL, waehrung TEXT, PRIMARY KEY (artikelgruppe_id, zeitraum))
"""#,
        #"""
CREATE INDEX ix_artikel_ordner ON artikel(ordner_id)
"""#,
        #"""
CREATE INDEX ix_artikel_gruppe ON artikel(artikelgruppe_id)
"""#,
        #"""
CREATE INDEX ix_artikel_ends ON artikel(ends)
"""#,
        #"""
CREATE INDEX ix_transaktion_artikel ON transaktion(article_no)
"""#,
        #"""
CREATE INDEX ix_bild_artikel ON bild(article_no)
"""#,
        #"""
CREATE INDEX ix_suchmaske_ordner ON suchmaske(folder_id)
"""#,
        #"""
CREATE INDEX ix_preis_menge_historie ON preis_menge_historie(article_no, zeitpunkt)
"""#,
    ]
    static let grunddaten: [String] = [
        #"""
INSERT INTO "waehrung" (id, code, symbol, beleg) VALUES (1, 'USD', '$', 'abgeleitet: item_site_id 0 (USA), Kurs zu EUR ca. 0,90')
"""#,
        #"""
INSERT INTO "waehrung" (id, code, symbol, beleg) VALUES (2, 'CAD', 'CA$', 'abgeleitet: item_site_id 2 (Kanada), Kurs ca. 0,64')
"""#,
        #"""
INSERT INTO "waehrung" (id, code, symbol, beleg) VALUES (3, 'GBP', '£', 'abgeleitet: item_site_id 3 (UK), Kurs ca. 1,19')
"""#,
        #"""
INSERT INTO "waehrung" (id, code, symbol, beleg) VALUES (5, 'AUD', 'AU$', 'abgeleitet: item_site_id 15 (Australien), Kurs ca. 0,62')
"""#,
        #"""
INSERT INTO "waehrung" (id, code, symbol, beleg) VALUES (7, 'EUR', '€', 'abgeleitet: item_site_id 77 (Deutschland), exchange_currency 7 = eigene Waehrung')
"""#,
        #"""
INSERT INTO "system" (key_text, value_text) VALUES ('version', '33')
"""#,
        #"""
INSERT INTO "ordner" (id, name, ueberordner_id, anzeigen, ist_laufend, expanded, folder_function, folder_level, folder_activated, last_scan, update_date, load_pics, load_desc, note_text, search_type, aufraeumen_schutz) VALUES (1, 'Gelöschte Objekte', 0, 0, 0, 0, 1, 0, 0, NULL, NULL, 0, 0, NULL, 0, NULL)
"""#,
        #"""
INSERT INTO "ordner" (id, name, ueberordner_id, anzeigen, ist_laufend, expanded, folder_function, folder_level, folder_activated, last_scan, update_date, load_pics, load_desc, note_text, search_type, aufraeumen_schutz) VALUES (2, 'Ignorieren', 0, 0, 0, 0, 2, 0, 0, NULL, NULL, 0, 0, NULL, 0, NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('ordner', 'anzeigen', 'tblFolder.Z-Folder anzeigen', NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('ordner', 'ist_laufend', 'neu: Ordner 6 (00 Laufend)', NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikelgruppe', 'neupreis_e4', 'Z Preis-Zuordnung.Neu-Preis (0 -> leer)', '1/10000 EUR')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikelgruppe', 'max_gebot_e4', 'Z Preis-Zuordnung.Max-Gebot (0 -> leer)', '1/10000 EUR')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikelgruppe', 'ziel_ordner_id', 'vorbelegt mit gleichnamigem Ordner, frei aenderbar', NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('gruppenpreis_historie', 'preis_e4', 'Z Preis-Zuordnung, je Preisspalte eine Zeile; Preis 2024 (Long, Euro) x 10000', '1/10000 EUR')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'current_bid', 'tblAuction.current_bid', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'start_price', 'tblAuction.start_price', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'buyitnow_price', 'tblAuction.buyitnow_price', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'shipping_cost', 'tblAuction.shipping_cost', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'reserve_price', 'tblAuction.reserve_price', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'bestoffer_price', 'tblAuction.bestoffer_price', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'vari_upper_price', 'tblAuction.vari_upper_price', '1/10000 der Artikelwaehrung (currency_id)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'neupreis_e4', 'tblAuction.Z-Neu Preis (0 -> leer)', '1/10000 EUR (vom Nutzer gepflegt; Annahme EUR)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'max_gebot_e4', 'tblAuction.Z-Max Gebot (Single, auf 1/10000 gerundet; 0 -> leer)', '1/10000 EUR')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'notiz_preisersparnis', 'neu, von der App erzeugt; beim Umzug leer', NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('artikel', 'notiz_baywotch', 'tblAuction.note_text', NULL)
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('transaktion', 'price', 'tblTransaction.price', '1/10000 der Artikelwaehrung (currency_id des Artikels)')
"""#,
        #"""
INSERT INTO "feldinfo" (tabelle, feld, herkunft, einheit) VALUES ('bild', 'dateiname', 'wird von der App beim Start aus dem Ordner pics aufgebaut', NULL)
"""#,
    ]

    /// Legt die Datei an (Ordner wird bei Bedarf erstellt). Vorhandene Datei wird nie überschrieben.
    static func anlegen(_ pfad: String) throws {
        guard !FileManager.default.fileExists(atPath: pfad) else { throw Datenbank.Fehler("Dort liegt schon eine Datei: \(pfad)") }
        try FileManager.default.createDirectory(atPath: (pfad as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var n: OpaquePointer?
        guard sqlite3_open_v2(pfad, &n, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close(n); throw Datenbank.Fehler("Neue Datenbank kann nicht angelegt werden: \(pfad)")
        }
        func exec(_ sql: String) throws {
            var e: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(n, sql, nil, nil, &e) != SQLITE_OK { let m = e.map { String(cString: $0) } ?? "?"; sqlite3_free(e); throw Datenbank.Fehler("Neue Datenbank: \(m)") }
        }
        do {
            try exec("BEGIN")
            for s in aufbau { try exec(s) }
            for s in grunddaten { try exec(s) }
            try exec("COMMIT")
            sqlite3_close(n)
        } catch {
            sqlite3_close(n); try? FileManager.default.removeItem(atPath: pfad); throw error
        }
    }
}
