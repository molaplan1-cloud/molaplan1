// Unit tests: MQTT codec, ACL (each connection reaches only its own device, users never read commands,
// devices never read state), rate-limit bucket, fault diff, Web Push encryption round trip.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as M from "../src/mqtt.ts";
import { canPublish, canRead, canSubscribe, newFaults, take } from "../src/acl.ts";
import { encrypt, unb64url, b64url, vapidAuth } from "../src/webpush.ts";

const A = "0123456789abcdef", B = "fedcba9876543210";

test("connect round trip (3.1.1, will, credentials)", () => {
  const p = M.connect({ clientId: A, username: "device:1.0.0", password: "s3cret", keepAlive: 120, will: { topic: `mp/${A}/online`, payload: "0", retain: true } });
  const { packets, rest } = M.split(p);
  assert.equal(packets.length, 1);
  assert.equal(rest.length, 0);
  const c = M.decode(packets[0]) as M.Connect;
  assert.equal(c.type, M.T.CONNECT);
  assert.equal(c.clientId, A);
  assert.equal(c.username, "device:1.0.0");
  assert.equal(c.password, "s3cret");
  assert.equal(c.keepAlive, 120);
  assert.equal(c.will?.topic, `mp/${A}/online`);
  assert.equal(new TextDecoder().decode(c.will!.payload), "0");
  assert.equal(c.will?.retain, true);
});

test("split handles several and partial packets", () => {
  const a = M.publish(`mp/${A}/state`, "{}"), b = M.publish(`mp/${A}/state`, "x".repeat(300));
  const both = new Uint8Array(a.length + b.length); both.set(a); both.set(b, a.length);
  const s1 = M.split(both.subarray(0, a.length + 5));
  assert.equal(s1.packets.length, 1);
  assert.equal(s1.rest.length, 5);
  const s2 = M.split(both);
  assert.equal(s2.packets.length, 2);
  const p = M.decode(s2.packets[1]) as M.Publish;
  assert.equal(p.payload.length, 300);
});

test("qos1 publish, subscribe and too-large packets", () => {
  const p = M.decode(M.publishQos1(`mp/${A}/cmd`, '{"cmd":"status"}', 7)) as M.Publish;
  assert.equal(p.qos, 1);
  assert.equal(p.id, 7);
  const s = M.decode(M.subscribe(3, [`mp/${A}/#`, `mp/${A}/state`])) as M.Subscribe;
  assert.deepEqual(s.filters.map((f) => f.filter), [`mp/${A}/#`, `mp/${A}/state`]);
  const big = M.publish("t", "x".repeat(M.MAX_PACKET + 10));
  assert.throws(() => M.split(big));
});

test("topic matching", () => {
  assert.ok(M.matches("mp/+/state", `mp/${A}/state`));
  assert.ok(M.matches(`mp/${A}/#`, `mp/${A}/state`));
  assert.ok(!M.matches(`mp/${A}/state`, `mp/${A}/cmd`));
  assert.ok(!M.validFilter("mp/#/x"));
});

test("ACL: device publishes state/resp/online only on its own topics", () => {
  for (const l of ["state", "resp", "online", "diag"]) assert.ok(canPublish("device", A, `mp/${A}/${l}`));
  assert.ok(!canPublish("device", A, `mp/${A}/cmd`));
  assert.ok(!canPublish("device", A, `mp/${B}/state`));
  assert.ok(!canPublish("device", A, `mp/${A}/state/x`));
  assert.ok(!canPublish("device", A, "$SYS/x"));
});

test("ACL: a user only commands its own device and never reads commands", () => {
  assert.ok(canPublish("user", A, `mp/${A}/cmd`));
  assert.ok(!canPublish("user", A, `mp/${A}/state`));
  assert.ok(!canPublish("user", A, `mp/${B}/cmd`));
  assert.ok(canRead("user", A, `mp/${A}/state`));
  assert.ok(canRead("user", A, `mp/${A}/diag`));
  assert.ok(!canPublish("user", A, `mp/${A}/diag`));
  assert.ok(canSubscribe("user", A, `mp/${A}/diag`));
  assert.ok(!canRead("user", A, `mp/${A}/cmd`));
  assert.ok(!canRead("device", A, `mp/${A}/state`));
  assert.ok(canRead("device", A, `mp/${A}/cmd`));
});

test("ACL: subscriptions stay inside the device", () => {
  assert.ok(canSubscribe("user", A, `mp/${A}/#`));
  assert.ok(canSubscribe("user", A, `mp/${A}/state`));
  assert.ok(!canSubscribe("user", A, "#"));
  assert.ok(!canSubscribe("user", A, "mp/+/state"));
  assert.ok(!canSubscribe("user", A, `mp/${B}/state`));
  assert.ok(!canSubscribe("user", A, `mp/${A}/cmd`));
  assert.ok(canSubscribe("device", A, `mp/${A}/cmd`));
  assert.ok(!canSubscribe("device", A, `mp/${A}/state`));
});

test("token bucket: burst then one per interval", () => {
  const b = { tokens: 5, at: 0 };
  let ok = 0;
  for (let i = 0; i < 10; i++) if (take(b, 0, 5, 2000)) ok++;
  assert.equal(ok, 5);
  assert.ok(!take(b, 1000, 5, 2000));
  assert.ok(take(b, 2100, 5, 2000));
});

test("only new faults notify", () => {
  assert.deepEqual(newFaults(["sensor"], ["sensor", "frost"]), ["frost"]);
  assert.deepEqual(newFaults(["sensor"], []), []);
});

// RFC 8291 receiver side, to check our encryption.
async function decrypt(body: Uint8Array, uaPriv: CryptoKey, uaPub: Uint8Array, auth: Uint8Array): Promise<string> {
  const salt = body.subarray(0, 16);
  const idlen = body[20];
  const asPub = body.subarray(21, 21 + idlen);
  const ct = body.subarray(21 + idlen);
  const as = await crypto.subtle.importKey("raw", asPub, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: as }, uaPriv, 256));
  const enc = new TextEncoder();
  const hk = async (s: Uint8Array, ikm: Uint8Array, info: Uint8Array, n: number) =>
    new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt: s, info }, await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]), n * 8));
  const info = new Uint8Array([...enc.encode("WebPush: info\0"), ...uaPub, ...asPub]);
  const ikm = await hk(auth, shared, info, 32);
  const cek = await hk(salt, ikm, enc.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hk(salt, ikm, enc.encode("Content-Encoding: nonce\0"), 12);
  const k = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["decrypt"]);
  const pt = new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce }, k, ct));
  assert.equal(pt[pt.length - 1], 2);
  return new TextDecoder().decode(pt.subarray(0, pt.length - 1));
}

test("web push: payload encrypts per RFC 8291 and VAPID header is well formed", async () => {
  const ua = (await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"])) as CryptoKeyPair;
  const uaPub = new Uint8Array(await crypto.subtle.exportKey("raw", ua.publicKey));
  const auth = crypto.getRandomValues(new Uint8Array(16));
  const body = await encrypt(new TextEncoder().encode('{"title":"Vika"}'), b64url(uaPub), b64url(auth));
  assert.equal(await decrypt(body, ua.privateKey, uaPub, auth), '{"title":"Vika"}');
  const v = (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"])) as CryptoKeyPair;
  const vPub = new Uint8Array(await crypto.subtle.exportKey("raw", v.publicKey));
  const jwk = await crypto.subtle.exportKey("jwk", v.privateKey);
  const h = await vapidAuth("https://push.example.test/abc", b64url(vPub), jwk.d!, "https://molaplan.com");
  const m = /^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=(.+)$/.exec(h)!;
  assert.ok(m);
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, v.publicKey, unb64url(m[3]), new TextEncoder().encode(`${m[1]}.${m[2]}`));
  assert.ok(ok);
  assert.equal(JSON.parse(new TextDecoder().decode(unb64url(m[2]))).aud, "https://push.example.test");
});
