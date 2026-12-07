// End-to-end: wrangler dev (local Durable Objects) + a mock account service. Checks device login,
// owner login, stranger refused, command routing, retained state, offline on close, ACL drops.
//   node --experimental-strip-types --test test/e2e.test.ts
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { spawn, type ChildProcess } from "node:child_process";
import * as M from "../src/mqtt.ts";

const DEV = "0123456789abcdef";
const SECRET = "S".repeat(43);
const OWNER = "00000000-0000-0000-0000-00000000a001";
const PORT = 8797, MOCK = 8798;
let wr: ChildProcess, mock: http.Server;

before(async () => {
  mock = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      res.setHeader("content-type", "application/json");
      if (req.url?.startsWith("/rest/v1/rpc/mp_device_auth")) {
        const j = JSON.parse(body);
        res.end(JSON.stringify(j.p_id === DEV && j.p_secret === SECRET ? { ok: true, owner: OWNER, topic: null, name: "Olohuone", model: "ilp", push: [] } : { ok: false }));
      } else if (req.url?.startsWith("/rest/v1/mp_devices")) {
        const tok = (req.headers.authorization ?? "").replace("Bearer ", "");
        if (tok === "bad") { res.statusCode = 401; return res.end("{}"); }
        res.end(JSON.stringify(tok === "owner-token" && req.url.includes(DEV) ? [{ id: DEV, owner: OWNER }] : []));
      } else { res.statusCode = 404; res.end("{}"); }
    });
  }).listen(MOCK);
  wr = spawn("npx", ["wrangler", "dev", "--port", String(PORT), "--var", `SUPABASE_URL:http://127.0.0.1:${MOCK}`, "--var", "NTFY_URL:", "--log-level", "warn"], { stdio: ["ignore", "ignore", "inherit"], detached: true });
  for (let i = 0; i < 120; i++) {
    try { if ((await fetch(`http://127.0.0.1:${PORT}/health`)).ok) return; } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error("wrangler dev did not start");
});
after(() => { try { process.kill(-wr.pid!, "SIGTERM"); } catch {} mock?.close(); });

class Client {
  ws: WebSocket;
  got: M.Packet[] = [];
  closed = false;
  private waiters: (() => void)[] = [];
  constructor(id = DEV) {
    this.ws = new WebSocket(`ws://127.0.0.1:${PORT}/mqtt/${id}`, ["mqtt"]);
    this.ws.binaryType = "arraybuffer";
    this.ws.onmessage = (e) => {
      for (const p of M.split(new Uint8Array(e.data as ArrayBuffer)).packets) this.got.push(M.decode(p));
      this.waiters.splice(0).forEach((w) => w());
    };
    this.ws.onclose = () => { this.closed = true; this.waiters.splice(0).forEach((w) => w()); };
  }
  open() { return new Promise<void>((r, j) => { this.ws.onopen = () => r(); this.ws.onerror = () => j(new Error("ws error")); }); }
  send(b: Uint8Array) { this.ws.send(b); }
  async wait(pred: (p: M.Packet) => boolean, ms = 4000): Promise<M.Packet | undefined> {
    const end = Date.now() + ms;
    for (;;) {
      const i = this.got.findIndex(pred);
      if (i >= 0) return this.got.splice(i, 1)[0];
      if (this.closed || Date.now() > end) return undefined;
      await new Promise<void>((r) => { this.waiters.push(r); setTimeout(r, 200); });
    }
  }
  async login(username: string, password: string): Promise<number> {
    await this.open();
    this.send(M.connect({ clientId: "c" + Math.random(), username, password, keepAlive: 60 }));
    const ack = await this.wait((p) => p.type === M.T.CONNACK);
    return ack ? 0 : -1;
  }
}
const pub = (p: M.Packet | undefined) => p as M.Publish | undefined;
const text = (p: M.Packet | undefined) => new TextDecoder().decode(pub(p)?.payload ?? new Uint8Array());

test("device and owner talk; stranger and wrong secret refused; ACL drops", async () => {
  const wrong = new Client();
  await wrong.open();
  wrong.send(M.connect({ clientId: DEV, username: "device", password: "x".repeat(43) }));
  await wrong.wait(() => false, 1500);
  assert.ok(wrong.closed, "wrong device secret closes the connection");

  const dev = new Client();
  await dev.open();
  dev.send(M.connect({ clientId: DEV, username: "device:1.0.0", password: SECRET, will: { topic: `mp/${DEV}/online`, payload: "0", retain: true } }));
  assert.ok(await dev.wait((p) => p.type === M.T.CONNACK));
  assert.ok(!dev.closed);
  dev.send(M.subscribe(1, [`mp/${DEV}/cmd`, `mp/${DEV}/state`]));
  const sa = (await dev.wait((p) => p.type === M.T.SUBACK)) as any;
  assert.ok(sa);
  dev.send(M.publish(`mp/${DEV}/state`, JSON.stringify({ power: true, room: 21.5, faults: [] }), true));

  const stranger = new Client();
  await stranger.open();
  stranger.send(M.connect({ clientId: "s", username: "user", password: "stranger-token" }));
  await stranger.wait(() => false, 1500);
  assert.ok(stranger.closed, "a user who does not own the device is refused");

  const other = new Client("fedcba9876543210");
  await other.open();
  other.send(M.connect({ clientId: "o", username: "user", password: "owner-token" }));
  await other.wait(() => false, 1500);
  assert.ok(other.closed, "the owner token does not open another device");

  const app = new Client();
  await app.open();
  app.send(M.connect({ clientId: "app", username: "user", password: "owner-token" }));
  assert.ok(await app.wait((p) => p.type === M.T.CONNACK));
  app.send(M.subscribe(2, [`mp/${DEV}/#`]));
  assert.ok(await app.wait((p) => p.type === M.T.SUBACK));
  const st = await app.wait((p) => p.type === M.T.PUBLISH && (p as M.Publish).topic.endsWith("/state"));
  assert.equal(JSON.parse(text(st)).room, 21.5, "retained state delivered");
  const on = await app.wait((p) => p.type === M.T.PUBLISH && (p as M.Publish).topic.endsWith("/online"));
  assert.equal(text(on), "1");

  app.send(M.publishQos1(`mp/${DEV}/cmd`, '{"cmd":"set","temp":22}', 5));
  assert.ok(await app.wait((p) => p.type === M.T.PUBACK));
  const cmd = await dev.wait((p) => p.type === M.T.PUBLISH);
  assert.equal(JSON.parse(text(cmd)).temp, 22, "command reaches the device");

  // ACL: the app cannot fake device state; the device cannot send commands.
  app.send(M.publish(`mp/${DEV}/state`, '{"fake":1}'));
  dev.send(M.publish(`mp/${DEV}/cmd`, '{"cmd":"x"}'));
  assert.equal(await dev.wait((p) => p.type === M.T.PUBLISH, 1000), undefined);
  assert.equal(await app.wait((p) => p.type === M.T.PUBLISH && (p as M.Publish).topic.endsWith("/state"), 1000), undefined);

  // Rate limit: a burst of commands – the 6th+ get "rate_limited".
  for (let i = 0; i < 8; i++) app.send(M.publish(`mp/${DEV}/cmd`, `{"cmd":"status","n":${i}}`));
  const rl = await app.wait((p) => p.type === M.T.PUBLISH && (p as M.Publish).topic.endsWith("/resp"));
  assert.equal(JSON.parse(text(rl)).error, "rate_limited");

  // Device drops → owner sees offline.
  dev.ws.close();
  const off = await app.wait((p) => p.type === M.T.PUBLISH && (p as M.Publish).topic.endsWith("/online"), 5000);
  assert.equal(text(off), "0");
  app.ws.close();
});
