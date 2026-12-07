// Minimal MQTT 3.1 / 3.1.1 codec for the Molaplan device broker (QoS 0 and 1, no QoS 2, clean sessions).
// Pure functions, unit-tested in test/unit.test.ts.

export const T = {
  CONNECT: 1, CONNACK: 2, PUBLISH: 3, PUBACK: 4, SUBSCRIBE: 8, SUBACK: 9,
  UNSUBSCRIBE: 10, UNSUBACK: 11, PINGREQ: 12, PINGRESP: 13, DISCONNECT: 14,
} as const;

export interface Connect {
  type: 1; level: number; clientId: string; keepAlive: number; clean: boolean;
  username?: string; password?: string;
  will?: { topic: string; payload: Uint8Array; qos: number; retain: boolean };
}
export interface Publish { type: 3; topic: string; payload: Uint8Array; qos: number; retain: boolean; dup: boolean; id?: number }
export interface Subscribe { type: 8; id: number; filters: { filter: string; qos: number }[] }
export interface Unsubscribe { type: 10; id: number; filters: string[] }
export interface Simple { type: 2 | 4 | 9 | 11 | 12 | 13 | 14; id?: number; raw?: Uint8Array }
export type Packet = Connect | Publish | Subscribe | Unsubscribe | Simple;

export const MAX_PACKET = 8 * 1024;
const enc = new TextEncoder();
const dec = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });

export class MqttError extends Error {}

/** Splits a byte stream into complete packets. Returns the packets and the unused tail. */
export function split(buf: Uint8Array): { packets: Uint8Array[]; rest: Uint8Array } {
  const packets: Uint8Array[] = [];
  let off = 0;
  for (;;) {
    if (buf.length - off < 2) break;
    let mult = 1, len = 0, i = off + 1, done = false;
    for (let k = 0; k < 4 && i < buf.length; k++, i++) {
      len += (buf[i] & 127) * mult;
      mult *= 128;
      if ((buf[i] & 128) === 0) { done = true; i++; break; }
    }
    if (!done) {
      if (i - off - 1 >= 4) throw new MqttError("bad remaining length");
      break;
    }
    if (len > MAX_PACKET) throw new MqttError("packet too large");
    if (buf.length - i < len) break;
    packets.push(buf.subarray(off, i + len));
    off = i + len;
  }
  return { packets, rest: buf.subarray(off) };
}

class Reader {
  o = 0;
  b: Uint8Array;
  constructor(b: Uint8Array) { this.b = b; }
  u8() { if (this.o >= this.b.length) throw new MqttError("short packet"); return this.b[this.o++]; }
  u16() { return (this.u8() << 8) | this.u8(); }
  bytes() { const n = this.u16(); if (this.o + n > this.b.length) throw new MqttError("short packet"); const s = this.b.subarray(this.o, this.o + n); this.o += n; return s; }
  str() { try { return dec.decode(this.bytes()); } catch (e) { if (e instanceof MqttError) throw e; throw new MqttError("bad utf-8"); } }
  left() { return this.b.length - this.o; }
}

function body(p: Uint8Array): { flags: number; type: number; r: Reader } {
  let i = 1;
  while (p[i] & 128) i++;
  return { type: p[0] >> 4, flags: p[0] & 15, r: new Reader(p.subarray(i + 1)) };
}

export function decode(p: Uint8Array): Packet {
  const { type, flags, r } = body(p);
  switch (type) {
    case T.CONNECT: {
      const name = r.str();
      const level = r.u8();
      if (!((name === "MQTT" && level === 4) || (name === "MQIsdp" && level === 3))) throw new MqttError("protocol");
      const f = r.u8();
      const keepAlive = r.u16();
      const clientId = r.str();
      const c: Connect = { type: 1, level, clientId, keepAlive, clean: !!(f & 2) };
      if (f & 4) {
        const topic = r.str();
        const payload = r.bytes().slice();
        c.will = { topic, payload, qos: (f >> 3) & 3, retain: !!(f & 32) };
      }
      if (f & 128) c.username = r.str();
      if (f & 64) c.password = dec.decode(r.bytes());
      return c;
    }
    case T.PUBLISH: {
      const qos = (flags >> 1) & 3;
      if (qos > 1) throw new MqttError("qos 2 not supported");
      const topic = r.str();
      const id = qos > 0 ? r.u16() : undefined;
      const payload = r.b.slice(r.o);
      return { type: 3, topic, payload, qos, retain: !!(flags & 1), dup: !!(flags & 8), id };
    }
    case T.SUBSCRIBE: {
      const id = r.u16();
      const filters: { filter: string; qos: number }[] = [];
      while (r.left() > 0) filters.push({ filter: r.str(), qos: r.u8() & 3 });
      if (!filters.length) throw new MqttError("empty subscribe");
      return { type: 8, id, filters };
    }
    case T.UNSUBSCRIBE: {
      const id = r.u16();
      const filters: string[] = [];
      while (r.left() > 0) filters.push(r.str());
      return { type: 10, id, filters };
    }
    case T.PUBACK: case T.UNSUBACK: case T.SUBACK:
      return { type, id: r.u16() } as Simple;
    case T.PINGREQ: case T.DISCONNECT: case T.PINGRESP: case T.CONNACK:
      return { type } as Simple;
    default:
      throw new MqttError("unsupported packet " + type);
  }
}

function remLen(n: number): number[] {
  const out: number[] = [];
  do { let d = n % 128; n = Math.floor(n / 128); if (n > 0) d |= 128; out.push(d); } while (n > 0);
  return out;
}
function frame(first: number, parts: Uint8Array[]): Uint8Array {
  const len = parts.reduce((a, b) => a + b.length, 0);
  const h = [first, ...remLen(len)];
  const out = new Uint8Array(h.length + len);
  out.set(h, 0);
  let o = h.length;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}
const u16 = (n: number) => new Uint8Array([(n >> 8) & 255, n & 255]);
function str(s: string): Uint8Array { const b = enc.encode(s); const o = new Uint8Array(b.length + 2); o.set(u16(b.length)); o.set(b, 2); return o; }

export const connack = (code: number, sessionPresent = false) => new Uint8Array([0x20, 2, sessionPresent ? 1 : 0, code]);
export const puback = (id: number) => new Uint8Array([0x40, 2, (id >> 8) & 255, id & 255]);
export const unsuback = (id: number) => new Uint8Array([0xb0, 2, (id >> 8) & 255, id & 255]);
export const pingresp = () => new Uint8Array([0xd0, 0]);
export const suback = (id: number, codes: number[]) => frame(0x90, [u16(id), new Uint8Array(codes)]);
export function publish(topic: string, payload: Uint8Array | string, retain = false): Uint8Array {
  const p = typeof payload === "string" ? enc.encode(payload) : payload;
  return frame(0x30 | (retain ? 1 : 0), [str(topic), p]);
}
// Client-side encoders (tests and the e2e harness).
export function connect(o: { clientId: string; username?: string; password?: string; keepAlive?: number; will?: { topic: string; payload: string; retain?: boolean } }): Uint8Array {
  let f = 2;
  const parts: Uint8Array[] = [str("MQTT"), new Uint8Array([4])];
  if (o.will) f |= 4 | (o.will.retain ? 32 : 0);
  if (o.username !== undefined) f |= 128;
  if (o.password !== undefined) f |= 64;
  parts.push(new Uint8Array([f]), u16(o.keepAlive ?? 60), str(o.clientId));
  if (o.will) parts.push(str(o.will.topic), str(o.will.payload));
  if (o.username !== undefined) parts.push(str(o.username));
  if (o.password !== undefined) parts.push(str(o.password));
  return frame(0x10, parts);
}
export function subscribe(id: number, filters: string[]): Uint8Array {
  return frame(0x82, [u16(id), ...filters.flatMap((f) => [str(f), new Uint8Array([0])])]);
}
export function publishQos1(topic: string, payload: string, id: number): Uint8Array {
  return frame(0x32, [str(topic), u16(id), enc.encode(payload)]);
}

/** MQTT topic filter match (+ and #). */
export function matches(filter: string, topic: string): boolean {
  const f = filter.split("/"), t = topic.split("/");
  for (let i = 0; i < f.length; i++) {
    if (f[i] === "#") return i === f.length - 1;
    if (i >= t.length) return false;
    if (f[i] !== "+" && f[i] !== t[i]) return false;
  }
  return f.length === t.length;
}

export function validFilter(f: string): boolean {
  if (!f || f.length > 256) return false;
  const p = f.split("/");
  return p.every((s, i) => (s === "#" ? i === p.length - 1 : s === "+" || !/[+#]/.test(s)));
}
