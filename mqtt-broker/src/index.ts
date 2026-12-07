/**
 * Molaplan device broker (MPL-41, R802–R803): MQTT 3.1.1 over WebSocket on Cloudflare Workers +
 * Durable Objects (free plan). One Durable Object per sold device; a connection names its device in
 * the URL, so a connection can never reach any other device.
 *
 *   GET /health                         {"ok":true}
 *   GET /v1/vapid                       {"key": "<VAPID public key>"} for the web app's push subscription
 *   GET /mqtt/<deviceId>  (WebSocket, subprotocol "mqtt")
 *        device: username "device" (or "device:<fw>"), password = the device secret (checked with
 *                mp_device_auth in the account service; only its hash is stored there)
 *        app:    username "user", password = the signed-in user's access token; the account service's
 *                RLS decides whether that user owns the device
 *
 * Topics and rights: see acl.ts. Limits: device 20 messages burst then one per 3 s; app commands
 * 5 burst then one per 2 s per connection, 30 per minute per user (all devices), 20 connects per
 * minute per IP, 10 device logins per minute per device. Faults and offline (> 5 min) are notified to
 * the owner through ntfy (a topic only the owner can read, renewed on release) and Web Push.
 */
import { DurableObject } from "cloudflare:workers";
import { canPublish, canRead, canSubscribe, DEVICE_ID_RE, faultText, newFaults, RETAINED, take, type Bucket, type Role } from "./acl.ts";
import * as M from "./mqtt.ts";
import { b64url, sendPush, unb64url, type PushSub } from "./webpush.ts";

export interface Env {
  DEVICE: DurableObjectNamespace<Device>;
  SUPABASE_URL: string;
  SUPABASE_KEY: string;
  NTFY_URL: string;
  VAPID_PUBLIC?: string;
  VAPID_PRIVATE?: string;
  CONNECT_LIMIT?: RateLimit;
  CMD_LIMIT?: RateLimit;
  AUTH_LIMIT?: RateLimit;
}

const cors = { "access-control-allow-origin": "*" };
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json", ...cors } });

async function limited(l: RateLimit | undefined, key: string): Promise<boolean> {
  if (!l) return false;
  try { return !(await l.limit({ key })).success; } catch { return false; }
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    const parts = url.pathname.split("/").filter(Boolean);
    if (url.pathname === "/" || url.pathname === "/health") return json({ ok: true, service: "molaplan-mqtt", v: 1 });
    if (url.pathname === "/v1/vapid") return json({ key: env.VAPID_PUBLIC ?? null });
    if (parts[0] === "mqtt" && parts.length === 2) {
      const id = parts[1].toLowerCase();
      if (!DEVICE_ID_RE.test(id)) return json({ error: "bad_device" }, 400);
      if (req.headers.get("upgrade")?.toLowerCase() !== "websocket") return json({ error: "websocket_required" }, 426);
      const ip = req.headers.get("cf-connecting-ip") ?? "local";
      if (await limited(env.CONNECT_LIMIT, ip)) return json({ error: "rate_limited" }, 429);
      const fwd = new Request(req.url, req);
      fwd.headers.set("x-device", id);
      fwd.headers.set("x-ip", ip);
      return env.DEVICE.getByName(id).fetch(fwd);
    }
    return json({ error: "not_found" }, 404);
  },
};

interface Att {
  id: string;
  ip: string;
  at: number;          // socket opened
  seen: number;        // last packet
  authed: boolean;
  role?: Role;
  uid?: string;
  ka: number;          // keepalive seconds
  subs: string[];
  bucket: Bucket;
  will?: { topic: string; payload: string; retain: boolean };
  clean?: boolean;     // DISCONNECT received
  bad: number;         // ACL violations
  chk?: number;        // last ownership check (ms); survives hibernation, the token does not
}

interface Info {
  owner: string | null;
  topic: string | null;
  name: string;
  model: string;
  push: PushSub[];
  at: number;
}

interface Notes {
  faults: string[];
  faultSentAt: Record<string, number>;
  offlineSince?: number;
  offlineNotified?: boolean;
}

const USER_MAX_AGE_MS = 60 * 60_000;      // app connections re-login every hour (token lifetime)
const RECHECK_MS = 10 * 60_000;           // ownership re-check for commands
const OFFLINE_NOTIFY_MS = 5 * 60_000;
const FAULT_REPEAT_MS = 6 * 3600_000;
const SWEEP_MS = 5 * 60_000;
const KEEP_SWEEP_MS = 30_000;  // check device keepalive often enough for 1.5× keepalive
const MAX_USER_SOCKETS = 8;
const MAX_PAYLOAD = 8192;  // diag snapshot + a short event log

export class Device extends DurableObject<Env> {
  private buf = new Map<WebSocket, Uint8Array>();
  private tokens = new Map<WebSocket, { token: string; checked: number }>();

  async fetch(req: Request): Promise<Response> {
    const id = req.headers.get("x-device") ?? "";
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    const now = Date.now();
    const att: Att = { id, ip: req.headers.get("x-ip") ?? "", at: now, seen: now, authed: false, ka: 60, subs: [], bucket: { tokens: 5, at: now }, bad: 0 };
    server.serializeAttachment(att);
    await this.schedule(now + 30_000);
    const proto = (req.headers.get("sec-websocket-protocol") ?? "").split(",").map((s) => s.trim());
    const headers: Record<string, string> = {};
    if (proto.includes("mqtt")) headers["sec-websocket-protocol"] = "mqtt";
    return new Response(null, { status: 101, webSocket: client, headers });
  }

  // ------------------------------------------------------------------ helpers
  private att(ws: WebSocket): Att { return ws.deserializeAttachment() as Att; }
  private save(ws: WebSocket, a: Att) { ws.serializeAttachment(a); }
  private sockets(role?: Role): WebSocket[] {
    return this.ctx.getWebSockets().filter((w) => { const a = this.att(w); return a.authed && (!role || a.role === role); });
  }
  private async schedule(at: number) {
    const cur = await this.ctx.storage.getAlarm();
    if (cur === null || cur > at) await this.ctx.storage.setAlarm(at);
  }
  private async info(): Promise<Info | undefined> { return this.ctx.storage.get<Info>("info"); }
  private async notes(): Promise<Notes> { return (await this.ctx.storage.get<Notes>("notes")) ?? { faults: [], faultSentAt: {} }; }

  private async supabase(path: string, init: RequestInit & { token?: string }): Promise<Response> {
    const headers: Record<string, string> = { apikey: this.env.SUPABASE_KEY, "content-type": "application/json" };
    if (init.token) headers.authorization = `Bearer ${init.token}`;
    return fetch(`${this.env.SUPABASE_URL}${path}`, { ...init, headers, signal: AbortSignal.timeout(8000) });
  }

  /** Delivers [topic] to every connection that may read it and has a matching subscription. */
  private deliver(topic: string, payload: Uint8Array, from?: WebSocket) {
    const pkt = M.publish(topic, payload, false);
    for (const w of this.ctx.getWebSockets()) {
      if (w === from) continue;
      const a = this.att(w);
      if (!a.authed || !a.role || !canRead(a.role, a.id, topic)) continue;
      if (!a.subs.some((f) => M.matches(f, topic))) continue;
      try { w.send(pkt); } catch {}
    }
  }

  private async retain(topic: string, payload: Uint8Array) {
    const leaf = topic.split("/").pop() ?? "";
    if (!RETAINED.includes(leaf)) return;
    if (payload.length === 0) await this.ctx.storage.delete(`r:${topic}`);
    else await this.ctx.storage.put(`r:${topic}`, b64url(payload));
  }

  private async setOnline(id: string, online: boolean) {
    const t = `mp/${id}/online`;
    const p = new TextEncoder().encode(online ? "1" : "0");
    await this.retain(t, p);
    this.deliver(t, p);
  }

  private reply(ws: WebSocket, a: Att, body: object) {
    try { ws.send(M.publish(`mp/${a.id}/resp`, JSON.stringify(body))); } catch {}
  }

  // ------------------------------------------------------------------ notifications
  private async notify(kind: "fault" | "offline" | "online", text: string) {
    const info = await this.info();
    if (!info?.owner) return;
    const title = `Molaplan: ${info.name || "laite"}`;
    const jobs: Promise<unknown>[] = [];
    if (info.topic && this.env.NTFY_URL) {
      jobs.push(fetch(`${this.env.NTFY_URL.replace(/\/$/, "")}/${info.topic}`, {
        method: "POST",
        headers: {
          title,
          tags: kind === "online" ? "white_check_mark" : "warning",
          priority: kind === "online" ? "3" : "4",
          click: "https://molaplan.com/app/",
        },
        body: text,
      }).catch(() => undefined));
    }
    if (this.env.VAPID_PUBLIC && this.env.VAPID_PRIVATE) {
      for (const s of info.push ?? []) {
        jobs.push(sendPush(s, { title, body: text, url: "/app/", tag: `mp-${kind}` }, this.env.VAPID_PUBLIC, this.env.VAPID_PRIVATE).catch(() => 0));
      }
    }
    await Promise.all(jobs);
  }

  private async onState(payload: Uint8Array) {
    let faults: string[] = [];
    try {
      const j = JSON.parse(new TextDecoder().decode(payload));
      const f = Array.isArray(j?.faults) ? j.faults : [];
      faults = f.map((x: unknown) => (typeof x === "string" ? x : String((x as { code?: unknown })?.code ?? ""))).filter((x: string) => /^[a-z_]{1,24}$/.test(x)).slice(0, 12);
    } catch { return; }
    const n = await this.notes();
    const now = Date.now();
    const fresh = newFaults(n.faults, faults).filter((f) => f !== "no_cloud" && now - (n.faultSentAt[f] ?? 0) > FAULT_REPEAT_MS);
    n.faults = faults;
    for (const f of fresh) n.faultSentAt[f] = now;
    await this.ctx.storage.put("notes", n);
    if (fresh.length) await this.notify("fault", `Vika: ${fresh.map(faultText).join(", ")}.`);
  }

  // ------------------------------------------------------------------ MQTT
  private chain = new Map<WebSocket, Promise<void>>();

  // One socket's packets are handled strictly in order (awaits inside must not interleave them).
  async webSocketMessage(ws: WebSocket, msg: ArrayBuffer | string) {
    const prev = this.chain.get(ws) ?? Promise.resolve();
    const next = prev.then(() => this.onMessage(ws, msg)).catch(() => { try { ws.close(1011, "error"); } catch {} });
    this.chain.set(ws, next);
    await next;
  }

  private async onMessage(ws: WebSocket, msg: ArrayBuffer | string) {
    if (typeof msg === "string") return ws.close(1003, "binary frames only");
    const prev = this.buf.get(ws);
    const data = new Uint8Array(msg);
    const all = prev && prev.length ? (() => { const b = new Uint8Array(prev.length + data.length); b.set(prev); b.set(data, prev.length); return b; })() : data;
    let packets: Uint8Array[];
    try {
      const s = M.split(all);
      packets = s.packets;
      if (s.rest.length > M.MAX_PACKET) throw new M.MqttError("too large");
      this.buf.set(ws, s.rest.slice());
    } catch { return ws.close(1002, "protocol error"); }
    for (const p of packets) {
      let pkt: M.Packet;
      try { pkt = M.decode(p); } catch { return ws.close(1002, "protocol error"); }
      const ok = await this.handle(ws, pkt);
      if (!ok) return;
    }
  }

  private async handle(ws: WebSocket, pkt: M.Packet): Promise<boolean> {
    const a = this.att(ws);
    const now = Date.now();
    a.seen = now;
    if (pkt.type === M.T.CONNECT) {
      if (a.authed) { ws.close(1002, "second connect"); return false; }
      return this.login(ws, a, pkt as M.Connect);
    }
    if (!a.authed) { ws.close(1008, "connect first"); return false; }
    switch (pkt.type) {
      case M.T.PINGREQ:
        this.save(ws, a);
        ws.send(M.pingresp());
        return true;
      case M.T.DISCONNECT:
        a.clean = true;
        this.save(ws, a);
        ws.close(1000, "bye");
        await this.closed(ws);
        return false;
      case M.T.SUBSCRIBE: {
        const s = pkt as M.Subscribe;
        const codes: number[] = [];
        const granted: string[] = [];
        for (const f of s.filters) {
          if (canSubscribe(a.role!, a.id, f.filter) && a.subs.length < 8) {
            if (!a.subs.includes(f.filter)) a.subs.push(f.filter);
            granted.push(f.filter);
            codes.push(0);
          } else codes.push(0x80);
        }
        this.save(ws, a);
        ws.send(M.suback(s.id, codes));
        // Retained messages for the new subscriptions.
        const ret = await this.ctx.storage.list<string>({ prefix: `r:mp/${a.id}/` });
        for (const [k, v] of ret) {
          const topic = k.slice(2);
          if (canRead(a.role!, a.id, topic) && granted.some((f) => M.matches(f, topic))) ws.send(M.publish(topic, unb64url(v), true));
        }
        return true;
      }
      case M.T.UNSUBSCRIBE: {
        const u = pkt as M.Unsubscribe;
        a.subs = a.subs.filter((f) => !u.filters.includes(f));
        this.save(ws, a);
        ws.send(M.unsuback(u.id));
        return true;
      }
      case M.T.PUBLISH:
        return this.onPublish(ws, a, pkt as M.Publish, now);
      default:
        this.save(ws, a);
        return true;
    }
  }

  private async login(ws: WebSocket, a: Att, c: M.Connect): Promise<boolean> {
    const user = (c.username ?? "").trim();
    const fail = (code: number, why: string) => { try { ws.send(M.connack(code)); } catch {} ws.close(1008, why); return false; };
    if (!c.password) return fail(4, "no password");
    a.ka = Math.min(Math.max(c.keepAlive || 60, 10), 600);
    if (user === "device" || user.startsWith("device:")) {
      if (await limited(this.env.AUTH_LIMIT, `dev:${a.id}`)) return fail(3, "rate limited");
      let r: { ok?: boolean; owner?: string | null; topic?: string | null; name?: string; model?: string; push?: PushSub[] };
      try {
        const res = await this.supabase("/rest/v1/rpc/mp_device_auth", { method: "POST", body: JSON.stringify({ p_id: a.id, p_secret: c.password, p_fw: user.slice(7) || null }) });
        if (!res.ok) return fail(3, "account service unavailable");
        r = await res.json();
      } catch { return fail(3, "account service unavailable"); }
      if (!r.ok) return fail(4, "bad credentials");
      const info: Info = { owner: r.owner ?? null, topic: r.topic ?? null, name: r.name ?? "", model: r.model ?? "", push: r.push ?? [], at: Date.now() };
      await this.ctx.storage.put("info", info);
      // Take over from an older device connection (same device, new session).
      for (const w of this.sockets("device")) { const o = this.att(w); o.clean = true; this.save(w, o); w.close(4002, "replaced"); }
      // Users who no longer own the device are dropped.
      for (const w of this.sockets("user")) if (this.att(w).uid !== info.owner) w.close(4003, "not owner");
      a.role = "device";
      a.bucket = { tokens: 20, at: Date.now() };
      if (c.will && canPublish("device", a.id, c.will.topic)) a.will = { topic: c.will.topic, payload: b64url(c.will.payload), retain: c.will.retain };
    } else if (user === "user") {
      if (await limited(this.env.AUTH_LIMIT, `ip:${a.ip}`)) return fail(3, "rate limited");
      if (this.sockets("user").length >= MAX_USER_SOCKETS) return fail(3, "too many connections");
      const uid = await this.ownerFor(c.password);
      if (uid === undefined) return fail(3, "account service unavailable");
      if (!uid) return fail(5, "not authorized");
      a.role = "user";
      a.uid = uid;
      a.bucket = { tokens: 5, at: Date.now() };
      a.chk = Date.now();
      this.tokens.set(ws, { token: c.password, checked: Date.now() });
    } else {
      return fail(4, "unknown user");
    }
    a.authed = true;
    this.save(ws, a);
    ws.send(M.connack(0));
    if (a.role === "device") {
      await this.setOnline(a.id, true);
      const n = await this.notes();
      const wasNotified = n.offlineNotified;
      n.offlineSince = undefined;
      n.offlineNotified = false;
      await this.ctx.storage.put("notes", n);
      if (wasNotified) await this.notify("online", "Laite on taas yhteydessä.");
    }
    await this.schedule(Date.now() + SWEEP_MS);
    return true;
  }

  /** The owner's user id when [token] belongs to the device's owner, "" when not, undefined when unknown. */
  private async ownerFor(token: string): Promise<string | undefined> {
    try {
      const id = (await this.ctx.storage.get<Info>("info"))?.owner;
      const devId = this.ctx.id.name ?? "";
      const res = await this.supabase(`/rest/v1/mp_devices?id=eq.${encodeURIComponent(devId)}&select=id,owner`, { method: "GET", token });
      if (res.status === 401 || res.status === 403) return "";
      if (!res.ok) return undefined;
      const rows = (await res.json()) as { owner?: string }[];
      const owner = rows.length === 1 ? rows[0].owner ?? "" : "";
      if (owner && id !== owner) {
        const info = await this.info();
        if (info) { info.owner = owner; await this.ctx.storage.put("info", info); }
      }
      return owner;
    } catch { return undefined; }
  }

  private async onPublish(ws: WebSocket, a: Att, p: M.Publish, now: number): Promise<boolean> {
    if (p.qos === 1 && p.id !== undefined) ws.send(M.puback(p.id));
    if (!canPublish(a.role!, a.id, p.topic) || p.payload.length > MAX_PAYLOAD) {
      a.bad++;
      this.save(ws, a);
      if (a.bad > 20) { ws.close(1008, "acl"); return false; }
      return true;
    }
    if (a.role === "device") {
      if (!take(a.bucket, now, 20, 3000)) { this.save(ws, a); return true; }
      this.save(ws, a);
      if (p.retain || p.topic.endsWith("/state") || p.topic.endsWith("/online")) await this.retain(p.topic, p.payload);
      this.deliver(p.topic, p.payload, ws);
      if (p.topic.endsWith("/state")) await this.onState(p.payload);
      return true;
    }
    // User command.
    const t = this.tokens.get(ws);
    if (!t) {
      // Woke from hibernation (the Durable Object sleeps between messages, the in-memory token is gone).
      // The login itself is remembered in the socket attachment: a command within the re-check window is
      // accepted as is (no dropped link, t413u); only an older login has to sign in again.
      if (now - (a.chk ?? a.at) > RECHECK_MS) { ws.close(4001, "login again"); return false; }
    } else if (now - t.checked > RECHECK_MS) {
      const uid = await this.ownerFor(t.token);
      if (uid !== undefined && uid !== a.uid) { ws.close(4003, "not owner"); return false; }
      t.checked = now;
      a.chk = now;
      this.save(ws, a);
    }
    if (!take(a.bucket, now, 5, 2000) || (await limited(this.env.CMD_LIMIT, `u:${a.uid}`))) {
      this.save(ws, a);
      this.reply(ws, a, { ok: false, error: "rate_limited" });
      return true;
    }
    this.save(ws, a);
    if (!this.sockets("device").length) {
      this.reply(ws, a, { ok: false, error: "device_offline" });
      return true;
    }
    this.deliver(p.topic, p.payload, ws);
    return true;
  }

  private async closed(ws: WebSocket) {
    this.buf.delete(ws);
    this.tokens.delete(ws);
    this.chain.delete(ws);
    const a = this.att(ws);
    if (!a.authed || a.role !== "device") return;
    a.authed = false;
    try { this.save(ws, a); } catch {}
    if (this.sockets("device").length) return;  // replaced by a newer connection
    if (a.will && !a.clean) {
      const pl = unb64url(a.will.payload);
      if (a.will.retain) await this.retain(a.will.topic, pl);
      this.deliver(a.will.topic, pl);
    }
    await this.setOnline(a.id, false);
    const n = await this.notes();
    n.offlineSince = Date.now();
    n.offlineNotified = false;
    await this.ctx.storage.put("notes", n);
    await this.schedule(Date.now() + OFFLINE_NOTIFY_MS);
  }

  async webSocketClose(ws: WebSocket) { await this.closed(ws); }
  async webSocketError(ws: WebSocket) { await this.closed(ws); }

  async alarm() {
    const now = Date.now();
    let next = Infinity;
    for (const w of this.ctx.getWebSockets()) {
      const a = this.att(w);
      if (!a.authed) {
        if (now - a.at > 30_000) w.close(1008, "connect timeout");
        else next = Math.min(next, a.at + 30_000);
        continue;
      }
      if (a.role === "device") {
        // MQTT 3.1.1: 1.5 × keepalive (ka is seconds, compared in ms). Sweep at least every 30 s so a
        // dead client is noticed near that deadline, not up to SWEEP_MS (5 min) later.
        const due = a.seen + a.ka * 1500;
        if (now > due) { w.close(4000, "keepalive"); await this.closed(w); continue; }
        next = Math.min(next, due, now + KEEP_SWEEP_MS);
      }
      if (a.role === "user" && now - a.at > USER_MAX_AGE_MS) { w.close(4001, "login again"); continue; }
      next = Math.min(next, now + SWEEP_MS);
    }
    const n = await this.notes();
    if (n.offlineSince && !n.offlineNotified && !this.sockets("device").length) {
      if (now - n.offlineSince >= OFFLINE_NOTIFY_MS) {
        n.offlineNotified = true;
        await this.ctx.storage.put("notes", n);
        await this.notify("offline", "Laite ei ole ollut yhteydessä 5 minuuttiin. Tarkista virta ja Wi-Fi.");
      } else next = Math.min(next, n.offlineSince + OFFLINE_NOTIFY_MS);
    }
    if (next !== Infinity) await this.ctx.storage.setAlarm(next);
  }
}
