// Lokaler Test der Vorlage (Fassung 4.2 mit ENDPOINT als Variable) (Signaturprüfung, Doppelte, Rückfall ohne Index). Aufruf: node test_worker.mjs worker.js (Node 22 oder neuer)
import { DatabaseSync } from "node:sqlite";
import { generateKeyPairSync, createSign } from "node:crypto";

const datei = process.argv[2];
let quelle = (await import("node:fs")).readFileSync(datei, "utf8");
// Seit Fassung 4 prüft der Dienst streng (NUR_BEOBACHTEN = false); der Test folgt der Einstellung in der Datei (19.11.2026)
const streng = process.argv[3] === "streng" || quelle.includes("const NUR_BEOBACHTEN = false;");
if (streng) quelle = quelle.replace("const NUR_BEOBACHTEN = true;", "const NUR_BEOBACHTEN = false;");
(await import("node:fs")).mkdirSync("/tmp/cf", { recursive: true });
const pfad = "/tmp/cf/_w_" + (streng ? "s" : "b") + ".mjs";
(await import("node:fs")).writeFileSync(pfad, quelle);
const w = (await import(pfad)).default;

function d1() {
  const db = new DatabaseSync(":memory:");
  return {
    db,
    prepare(sql) {
      const st = { a: [], bind(...a) { this.a = a; return this; },
        async run() { const i = db.prepare(sql).run(...this.a); await new Promise(r => setTimeout(r, 1)); return { meta: { changes: Number(i.changes) } }; },
        // kleine Pause wie bei einem echten Netzaufruf, damit sich gleichzeitige Zustellungen überlappen
        async first() { const e = db.prepare(sql).get(...this.a) ?? null; await new Promise(r => setTimeout(r, 1)); return e; },
        async all() { return { results: db.prepare(sql).all(...this.a) }; } };
      return st;
    },
  };
}

const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const pem = publicKey.export({ type: "spki", format: "pem" }).toString().replace(/\n/g, ""); // eBay liefert ohne Zeilenumbrüche
let abrufe = { token: 0, key: 0 }, keyStatus = 200;
globalThis.fetch = async (u) => {
  u = String(u);
  if (u.includes("/oauth2/token")) { abrufe.token++; return new Response(JSON.stringify({ access_token: "T", expires_in: 7200 }), { status: 200 }); }
  if (u.includes("/public_key/")) {
    abrufe.key++;
    if (keyStatus !== 200) return new Response("x", { status: keyStatus });
    if (u.endsWith("/unbekannt")) return new Response("{}", { status: 404 });
    return new Response(JSON.stringify({ algorithm: "ECDSA", digest: "SHA1", key: pem }), { status: 200 });
  }
  throw new Error("unerwarteter Abruf " + u);
};

const env = { DB: d1(), VERIFICATION_TOKEN: "x", EBAY_CLIENT_ID: "id", EBAY_CLIENT_SECRET: "geheim", ENDPOINT: "https://beispiel.workers.dev/" };
const meldung = (id) => ({ metadata: { topic: "MARKETPLACE_ACCOUNT_DELETION", schemaVersion: "1.0", deprecated: false },
  notification: { notificationId: id, eventDate: "2026-11-15T10:00:00.000Z", publishDate: "2026-11-15T10:00:01.000Z", publishAttemptCount: 1,
    data: { username: "tëst_üser", userId: "u-" + id, eiasToken: "e-" + id } } });
function kopf(m, kid = "k1") {
  const s = createSign("sha1"); s.update(JSON.stringify(m));
  const sig = s.sign(privateKey).toString("base64"); // DER wie das eBay-SDK
  return Buffer.from(JSON.stringify({ alg: "ecdsa", kid, signature: sig, digest: "SHA1" })).toString("base64");
}
const post = (body, k) => new Request("https://x.workers.dev/", { method: "POST", body, headers: k ? { "x-ebay-signature": k } : {} });
const zeilen = () => env.DB.db.prepare("SELECT COUNT(*) n FROM meldung").get().n;
let fehler = 0;
const pruefe = (ok, t) => { console.log((ok ? "OK    " : "FEHLER") + " " + t); if (!ok) fehler++; };

let m = meldung("n1"), r;
r = await w.fetch(post(JSON.stringify(m), kopf(m)), env);
pruefe(r.status === 204 && zeilen() === 1, `echte Signatur: Soll 204, 1 Zeile; Ist ${r.status}, ${zeilen()}`);
r = await w.fetch(post(JSON.stringify(m), kopf(m)), env);
pruefe(r.status === 204 && zeilen() === 1, `gleiche Meldung nochmal: Soll 204, weiter 1 Zeile; Ist ${r.status}, ${zeilen()}`);
pruefe(abrufe.key === 1 && abrufe.token === 1, `Schlüssel und Token nur einmal geholt: Ist Schlüssel ${abrufe.key}, Token ${abrufe.token}`);
const gefaelscht = meldung("n2"); const k2 = kopf(gefaelscht); gefaelscht.notification.data.username = "anders";
r = await w.fetch(post(JSON.stringify(gefaelscht), k2), env);
pruefe(streng ? r.status === 412 && zeilen() === 1 : r.status === 204 && zeilen() === 2, `veränderte Meldung: Soll ${streng ? "412, nicht gespeichert" : "204 (beobachten)"}; Ist ${r.status}, ${zeilen()}`);
m = meldung("n3");
r = await w.fetch(post(JSON.stringify(m)), env);
pruefe(streng ? r.status === 412 : r.status === 204, `ohne Signaturkopf: Soll ${streng ? 412 : 204}; Ist ${r.status}`);
m = meldung("n4");
r = await w.fetch(post(JSON.stringify(m), kopf(m, "unbekannt")), env);
pruefe(streng ? r.status === 412 : r.status === 204, `unbekannte Schlüssel-ID: Soll ${streng ? 412 : 204}; Ist ${r.status}`);
r = await w.fetch(post(JSON.stringify(m), "kein-base64-json"), env);
pruefe(streng ? r.status === 412 : r.status === 204, `unlesbarer Kopf: Soll ${streng ? 412 : 204}; Ist ${r.status}`);
keyStatus = 503; m = meldung("n5");
r = await w.fetch(post(JSON.stringify(m), kopf(m, "k-neu")), env);
pruefe(r.status === 500, `eBay-Schlüsseldienst nicht erreichbar: Soll 500 (eBay wiederholt); Ist ${r.status}`);
keyStatus = 200;
r = await w.fetch(post("kein json", kopf(m)), env);
pruefe(r.status === 400, `unlesbare Meldung: Soll 400; Ist ${r.status}`);
// Altbestand mit Duplikaten (Prüfbericht Codex 17.11.2026): eigene Datenbank, in der der eindeutige Index nicht angelegt werden kann
{
  const env2 = { ...env, DB: d1() };
  env2.DB.db.exec("CREATE TABLE meldung (empfangen TEXT NOT NULL, notification_id TEXT, event_date TEXT, user_id TEXT, username TEXT, eias_token TEXT)");
  env2.DB.db.exec("INSERT INTO meldung VALUES ('2026-11-01','alt1',NULL,NULL,NULL,NULL),('2026-11-01','alt1',NULL,NULL,NULL,NULL)");
  const z2 = () => env2.DB.db.prepare("SELECT COUNT(*) n FROM meldung").get().n;
  let ma = meldung("alt1");
  let ra = await w.fetch(post(JSON.stringify(ma), kopf(ma)), env2);
  pruefe(ra.status === 204 && z2() === 2, `Altbestand mit Duplikaten, bekannte Meldung: Soll 204, keine neue Zeile; Ist ${ra.status}, ${z2()}`);
  ma = meldung("neu7");
  ra = await w.fetch(post(JSON.stringify(ma), kopf(ma)), env2);
  pruefe(ra.status === 204 && z2() === 3, `Altbestand mit Duplikaten, neue Meldung: Soll 204, gespeichert; Ist ${ra.status}, ${z2()}`);
  const idx = env2.DB.db.prepare("SELECT count(*) n FROM sqlite_master WHERE name='ux_meldung_id'").get().n;
  pruefe(idx === 0, `eindeutiger Index im Altbestand nicht angelegt (Rückfallweg aktiv): ${idx}`);
  // Kombination (Prüfbericht Codex 19.11.2026): Altbestand mit Duplikaten, kein Index, drei gleichzeitige neue identische Meldungen
  const vor2 = z2(); ma = meldung("neu8");
  const rs2 = await Promise.all([w.fetch(post(JSON.stringify(ma), kopf(ma)), env2), w.fetch(post(JSON.stringify(ma), kopf(ma)), env2), w.fetch(post(JSON.stringify(ma), kopf(ma)), env2)]);
  pruefe(rs2.every(x => x.status === 204) && z2() === vor2 + 1, `ohne Index, drei gleichzeitige identische neue Meldungen: Soll 3 x 204, 1 neue Zeile; Ist ${rs2.map(x => x.status)}, ${z2() - vor2} neue Zeile(n)`);
}
// Gleichzeitige Zustellungen derselben Meldung (Prüfbericht Codex 15.11.2026 Abend)
m = meldung("n6");
const vor = zeilen();
const rs = await Promise.all([w.fetch(post(JSON.stringify(m), kopf(m)), env), w.fetch(post(JSON.stringify(m), kopf(m)), env), w.fetch(post(JSON.stringify(m), kopf(m)), env)]);
pruefe(rs.every(x => x.status === 204) && zeilen() === vor + 1, `drei gleichzeitige Zustellungen derselben Meldung: Soll 3 x 204, 1 neue Zeile; Ist ${rs.map(x => x.status)}, ${zeilen() - vor} neue Zeile(n)`);
r = await w.fetch(new Request("https://x.workers.dev/?challenge_code=abc"), env);
{ const text = await r.text(); const soll = (await import("node:crypto")).createHash("sha256").update("abc" + "x" + "https://beispiel.workers.dev/").digest("hex");
  pruefe(r.status === 200 && JSON.parse(text).challengeResponse === soll, "Prüfanfrage von eBay: 200 und Prüfwert aus Code, Token und ENDPOINT"); }
r = await w.fetch(new Request("https://x.workers.dev/?challenge_code=abc"), { ...env, ENDPOINT: undefined });
pruefe(r.status === 500, "ohne ENDPOINT: 500");
r = await w.fetch(new Request("https://x.workers.dev/pruefung", { headers: { authorization: "Bearer x" } }), env);
console.log("   Zähler: " + await r.text());
console.log(fehler === 0 ? "ERGEBNIS: alle OK" : `ERGEBNIS: ${fehler} Fehler`);
process.exit(fehler ? 1 : 0);
