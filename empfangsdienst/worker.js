// Empfangsdienst fuer eBay Marketplace Account Deletion (Vorlage fuer LotScout-Nutzer, MIT-Lizenz)
// GET  /?challenge_code=...  -> Bestaetigung fuer eBay (SHA-256 aus challengeCode + Token + Endpunkt)
// POST /                     -> Meldung pruefen und speichern; 204 nach Speichern oder bei schon gespeicherter Meldung,
//                               412 bei fehlender oder falscher Signatur, 400 unlesbar, 500 Speicher- oder Abruffehler
// GET  /liste?seit=JJJJ-MM-TT -> Liste fuer die Mac-App (nur mit Authorization: Bearer <Token>)
// GET  /pruefung              -> Zaehler der Signaturpruefung (nur mit Authorization: Bearer <Token>)
// Geheime Werte im Dashboard als Secret, nicht im Code: VERIFICATION_TOKEN, EBAY_CLIENT_ID, EBAY_CLIENT_SECRET.
// Die eigene Adresse des Dienstes steht als Variable ENDPOINT im Dashboard (genau so, wie sie bei eBay eingetragen ist).
//
// Fassung 3 (15.11.2026, Freigabe Nutzer): Signaturpruefung wie eBay Event Notification SDK (Node.js, lib/validator.js,
// lib/constants.js, lib/client.js): Kopf x-ebay-signature ist Base64-JSON mit kid und signature; oeffentlicher Schluessel
// von https://api.ebay.com/commerce/notification/v1/public_key/{kid} mit Anwendungs-Token; Pruefung "ssl3-sha1" (ECDSA mit
// SHA-1) ueber JSON.stringify(Meldung). Schluessel eine Stunde zwischengespeichert (Empfehlung eBay). Doppelte Meldungen
// (gleiche notificationId) werden nur einmal gespeichert.
// ENDPOINT kommt aus der Variablen env.ENDPOINT (Vorlage), nicht mehr als feste Adresse im Code
// Phase 1: nur beobachten (Ergebnis wird gespeichert, ungueltige Meldungen werden trotzdem angenommen).
// Phase 2 nach Pruefung mit echten eBay-Meldungen: false, dann 412 bei fehlender oder falscher Signatur.
const NUR_BEOBACHTEN = false;
const SCHLUESSEL_GUELTIG_MS = 3600 * 1000;

async function sha256hex(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function tabellen(env) {
  await env.DB.prepare(
    "CREATE TABLE IF NOT EXISTS meldung (empfangen TEXT NOT NULL, notification_id TEXT, " +
      "event_date TEXT, user_id TEXT, username TEXT, eias_token TEXT)"
  ).run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS ix_meldung_id ON meldung(notification_id)").run();
  // Fassung 4 (15.11.2026, Prüfbericht Codex Abend): eindeutige Notification-ID, damit gleichzeitig eintreffende Zustellungen
  // derselben Meldung nur eine Zeile ergeben (mehrere NULL sind in SQLite erlaubt). Scheitert der Index an Altbestand mit
  // doppelten IDs, bleibt der alte Weg aktiv und der Fehler steht im Log.
  // Fassung 4.1 (17.11.2026, Prüfbericht Codex): Rückgabe, ob der eindeutige Index besteht. Ohne ihn (Altbestand mit doppelten
  // IDs) bleibt der Weg der Fassung 3 aktiv: erst nachsehen, dann einfügen; zusätzlich Zähler "ohne_index".
  // Fassung 4.2 (19.11.2026, Prüfbericht Codex): Nachsehen und Einfügen in EINEM Befehl (INSERT ... SELECT ... WHERE NOT EXISTS).
  // Ein einzelner SQL-Befehl läuft in SQLite und D1 atomar; so entstehen auch ohne eindeutigen Index bei gleichzeitigen
  // identischen Meldungen keine neuen Duplikate. Mit Index bleibt zusätzlich OR IGNORE wirksam.
  let eindeutig = true;
  try {
    await env.DB.prepare("CREATE UNIQUE INDEX IF NOT EXISTS ux_meldung_id ON meldung(notification_id)").run();
  } catch (e) {
    eindeutig = false;
    console.log("Eindeutiger Index nicht angelegt: " + e);
  }
  await env.DB.prepare("CREATE TABLE IF NOT EXISTS schluessel (kid TEXT PRIMARY KEY, schluessel TEXT NOT NULL, geholt INTEGER NOT NULL)").run();
  await env.DB.prepare("CREATE TABLE IF NOT EXISTS pruefung (tag TEXT NOT NULL, ergebnis TEXT NOT NULL, anzahl INTEGER NOT NULL, PRIMARY KEY (tag, ergebnis))").run();
  return eindeutig;
}

async function zaehle(env, ergebnis) {
  try {
    await env.DB.prepare("INSERT INTO pruefung VALUES (?,?,1) ON CONFLICT(tag, ergebnis) DO UPDATE SET anzahl = anzahl + 1")
      .bind(new Date().toISOString().slice(0, 10), ergebnis).run();
  } catch (e) {
    console.log("Zaehler: " + e);
  }
}

function b64bytes(s) {
  const bin = atob(s);
  const b = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) b[i] = bin.charCodeAt(i);
  return b;
}

// Fehler, bei denen eBay die Zustellung wiederholen soll (500), getrennt von ungueltigen Signaturen (412)
class AbrufFehler extends Error {}

let tokenSpeicher = null; // { wert, bis }
async function anwendungsToken(env) {
  if (tokenSpeicher && tokenSpeicher.bis > Date.now() + 60000) return tokenSpeicher.wert;
  if (!env.EBAY_CLIENT_ID || !env.EBAY_CLIENT_SECRET) throw new AbrufFehler("EBAY_CLIENT_ID oder EBAY_CLIENT_SECRET fehlt");
  const r = await fetch("https://api.ebay.com/identity/v1/oauth2/token", {
    method: "POST",
    headers: {
      "content-type": "application/x-www-form-urlencoded",
      authorization: "Basic " + btoa(env.EBAY_CLIENT_ID + ":" + env.EBAY_CLIENT_SECRET),
    },
    body: "grant_type=client_credentials&scope=" + encodeURIComponent("https://api.ebay.com/oauth/api_scope"),
  });
  if (!r.ok) throw new AbrufFehler("Token: HTTP " + r.status);
  const j = await r.json();
  tokenSpeicher = { wert: j.access_token, bis: Date.now() + (j.expires_in || 7200) * 1000 };
  return tokenSpeicher.wert;
}

const schluesselSpeicher = new Map(); // kid -> { pem, geholt }
async function oeffentlicherSchluessel(env, kid) {
  const m = schluesselSpeicher.get(kid);
  if (m && Date.now() - m.geholt < SCHLUESSEL_GUELTIG_MS) return m.pem;
  const d = await env.DB.prepare("SELECT schluessel, geholt FROM schluessel WHERE kid=?").bind(kid).first();
  if (d && Date.now() - d.geholt < SCHLUESSEL_GUELTIG_MS) {
    schluesselSpeicher.set(kid, { pem: d.schluessel, geholt: d.geholt });
    return d.schluessel;
  }
  const token = await anwendungsToken(env);
  const r = await fetch("https://api.ebay.com/commerce/notification/v1/public_key/" + encodeURIComponent(kid), {
    headers: { authorization: "bearer " + token, "content-type": "application/json" },
  });
  if (r.status === 404) return null; // unbekannte Schluessel-ID: Signatur ungueltig
  if (!r.ok) throw new AbrufFehler("Schluessel: HTTP " + r.status);
  const j = await r.json();
  if (!j.key) throw new AbrufFehler("Schluessel: Antwort ohne key");
  const jetzt = Date.now();
  schluesselSpeicher.set(kid, { pem: j.key, geholt: jetzt });
  await env.DB.prepare("INSERT OR REPLACE INTO schluessel VALUES (?,?,?)").bind(kid, j.key, jetzt).run();
  return j.key;
}

// ECDSA-Signatur im DER-Format (SEQUENCE aus r und s) in das Format der Web Crypto API (r || s, je n Bytes)
function derZuRoh(der, n) {
  let i = 0;
  if (der[i++] !== 0x30) throw new Error("kein DER");
  if (der[i] & 0x80) i += 1 + (der[i] & 0x7f); else i += 1;
  const teil = () => {
    if (der[i++] !== 0x02) throw new Error("kein INTEGER");
    let len = der[i++];
    let v = der.slice(i, i + len); i += len;
    while (v.length > n && v[0] === 0) v = v.slice(1);
    const out = new Uint8Array(n); out.set(v, n - v.length); return out;
  };
  const r = teil(), s = teil();
  const roh = new Uint8Array(2 * n); roh.set(r, 0); roh.set(s, n); return roh;
}

function enthaelt(a, muster) {
  outer: for (let i = 0; i + muster.length <= a.length; i++) {
    for (let k = 0; k < muster.length; k++) if (a[i + k] !== muster[k]) continue outer;
    return true;
  }
  return false;
}

async function signaturGueltig(pem, signaturB64, text) {
  const der = b64bytes(pem.replace(/-----(BEGIN|END) PUBLIC KEY-----/g, "").replace(/\s+/g, ""));
  const sig = b64bytes(signaturB64);
  const daten = new TextEncoder().encode(text);
  const kurven = [
    ["P-256", 32, [0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]],
    ["P-384", 48, [0x06, 0x05, 0x2b, 0x81, 0x04, 0x00, 0x22]],
    ["P-521", 66, [0x06, 0x05, 0x2b, 0x81, 0x04, 0x00, 0x23]],
  ];
  for (const [kurve, n, oid] of kurven) {
    if (!enthaelt(der, oid)) continue;
    const k = await crypto.subtle.importKey("spki", der, { name: "ECDSA", namedCurve: kurve }, false, ["verify"]);
    const roh = sig.length === 2 * n ? sig : derZuRoh(sig, n);
    return crypto.subtle.verify({ name: "ECDSA", hash: "SHA-1" }, k, roh, daten);
  }
  // Kein EC-Schluessel: RSA mit SHA-1 versuchen
  const k = await crypto.subtle.importKey("spki", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-1" }, false, ["verify"]);
  return crypto.subtle.verify("RSASSA-PKCS1-v1_5", k, sig, daten);
}

// Ergebnis: "ok", "fehlt" (kein Kopf), "ungueltig" (falsche Signatur, unbekannter Schluessel, unlesbarer Kopf)
async function pruefeSignatur(env, kopf, meldung) {
  if (!kopf) return "fehlt";
  let k;
  try {
    k = JSON.parse(new TextDecoder().decode(b64bytes(kopf)));
  } catch (e) {
    return "ungueltig";
  }
  if (!k || !k.kid || !k.signature) return "ungueltig";
  const pem = await oeffentlicherSchluessel(env, k.kid); // AbrufFehler wird nach oben gereicht (500)
  if (!pem) return "ungueltig";
  try {
    return (await signaturGueltig(pem, k.signature, JSON.stringify(meldung))) ? "ok" : "ungueltig";
  } catch (e) {
    console.log("Signaturpruefung: " + e);
    return "ungueltig";
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === "GET" && url.searchParams.has("challenge_code")) {
      if (!env.VERIFICATION_TOKEN) return new Response("Token fehlt", { status: 500 });
      if (!env.ENDPOINT) return new Response("ENDPOINT fehlt", { status: 500 });
      const antwort = await sha256hex(url.searchParams.get("challenge_code") + env.VERIFICATION_TOKEN + env.ENDPOINT);
      return new Response(JSON.stringify({ challengeResponse: antwort }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (request.method === "POST" && url.pathname === "/") {
      // Unlesbare Meldung: 400. Speicher- oder Abruffehler: 500, damit eBay die Zustellung wiederholt.
      let m;
      try {
        m = await request.json();
      } catch (e) {
        console.log("Meldung nicht lesbar: " + e);
        return new Response("Meldung nicht lesbar", { status: 400 });
      }
      let ergebnis, eindeutig = true;
      try {
        eindeutig = await tabellen(env);
        ergebnis = await pruefeSignatur(env, request.headers.get("x-ebay-signature"), m);
      } catch (e) {
        console.log("Pruefung nicht moeglich: " + e);
        await zaehle(env, "fehler");
        return new Response("Pruefung nicht moeglich", { status: 500 });
      }
      await zaehle(env, ergebnis);
      if (ergebnis !== "ok" && !NUR_BEOBACHTEN) {
        return new Response("Signatur " + ergebnis, { status: 412 });
      }
      try {
        const n = (m && m.notification) || {};
        const d = n.data || {};
        if (!eindeutig) await zaehle(env, "ohne_index");
        // Ein atomarer Schritt: einfügen nur, wenn es die Notification-ID noch nicht gibt (Meldungen ohne ID immer)
        const r = await env.DB.prepare(
          "INSERT OR IGNORE INTO meldung SELECT ?1,?2,?3,?4,?5,?6 " +
          "WHERE ?2 IS NULL OR NOT EXISTS (SELECT 1 FROM meldung WHERE notification_id = ?2)")
          .bind(new Date().toISOString(), n.notificationId || null, n.eventDate || null,
                d.userId || null, d.username || null, d.eiasToken || null)
          .run();
        if (n.notificationId && r && r.meta && r.meta.changes === 0) {
          await zaehle(env, "doppelt");
          return new Response(null, { status: 204 });
        }
      } catch (e) {
        console.log("Fehler beim Speichern: " + e);
        return new Response("Speichern fehlgeschlagen", { status: 500 });
      }
      try {
        if (Math.random() < 0.01) {
          await env.DB.prepare("DELETE FROM meldung WHERE empfangen < ?")
            .bind(new Date(Date.now() - 90 * 86400000).toISOString()).run();
        }
      } catch (e) {
        console.log("Fehler beim Aufräumen alter Meldungen: " + e);
      }
      return new Response(null, { status: 204 });
    }

    if (request.method === "GET" && (url.pathname === "/liste" || url.pathname === "/pruefung")) {
      const auth = request.headers.get("authorization") || "";
      if (!env.VERIFICATION_TOKEN || auth !== "Bearer " + env.VERIFICATION_TOKEN) {
        return new Response("nicht erlaubt", { status: 401 });
      }
      await tabellen(env);
      if (url.pathname === "/pruefung") {
        const r = await env.DB.prepare("SELECT tag, ergebnis, anzahl FROM pruefung ORDER BY tag DESC, ergebnis LIMIT 200").all();
        return new Response(JSON.stringify({ nurBeobachten: NUR_BEOBACHTEN, zaehler: r.results }), { headers: { "content-type": "application/json" } });
      }
      const seit = url.searchParams.get("seit") || "1970-01-01";
      const r = await env.DB.prepare(
        "SELECT empfangen, user_id, username FROM meldung WHERE empfangen >= ? ORDER BY empfangen LIMIT 50000"
      ).bind(seit).all();
      return new Response(JSON.stringify(r.results), { headers: { "content-type": "application/json" } });
    }

    return new Response("ok", { status: 200 });
  },
};
