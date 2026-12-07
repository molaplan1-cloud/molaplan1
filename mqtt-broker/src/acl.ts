// Who may publish / subscribe to what (R802). Every connection is bound to ONE device: the broker routes
// wss://<host>/mqtt/<deviceId> to that device's Durable Object, so nothing can ever reach another device.
//
//   mp/<id>/cmd     owner → device (JSON command)
//   mp/<id>/resp    device → owner (command result)
//   mp/<id>/state   device → owner (retained JSON status incl. faults)
//   mp/<id>/online  broker/device → owner (retained "1" / "0", LWT)
//   mp/<id>/diag    device → owner (retained diagnostics snapshot; event log is a field or a cmd reply)
import { matches, validFilter } from "./mqtt.ts";

export type Role = "device" | "user";
export const DEVICE_ID_RE = /^[0-9a-f]{16}$/;

const DEVICE_PUB = ["state", "resp", "online", "diag"];
const USER_PUB = ["cmd"];
const DEVICE_READ = ["cmd"];
const USER_READ = ["state", "resp", "online", "diag"];
export const RETAINED = ["state", "online", "diag"];

function leaf(id: string, topic: string): string | null {
  const pre = `mp/${id}/`;
  if (!topic.startsWith(pre)) return null;
  const rest = topic.slice(pre.length);
  return /^[a-z]+$/.test(rest) ? rest : null;
}

export function canPublish(role: Role, id: string, topic: string): boolean {
  const l = leaf(id, topic);
  if (!l) return false;
  return (role === "device" ? DEVICE_PUB : USER_PUB).includes(l);
}

/** May this role receive messages on [topic]? (Applied on every delivery, so "#" never leaks commands.) */
export function canRead(role: Role, id: string, topic: string): boolean {
  const l = leaf(id, topic);
  if (!l) return false;
  return (role === "device" ? DEVICE_READ : USER_READ).includes(l);
}

/** A subscription is allowed when it stays inside mp/<id>/ and can match at least one readable topic. */
export function canSubscribe(role: Role, id: string, filter: string): boolean {
  if (!validFilter(filter)) return false;
  if (!filter.startsWith(`mp/${id}/`)) return false;
  const leaves = role === "device" ? DEVICE_READ : USER_READ;
  return leaves.some((l) => matches(filter, `mp/${id}/${l}`));
}

/** Token bucket: [burst] tokens, refilled at one per [everyMs]. Mutates and returns whether one was taken. */
export interface Bucket { tokens: number; at: number }
export function take(b: Bucket, now: number, burst: number, everyMs: number): boolean {
  b.tokens = Math.min(burst, b.tokens + (now - b.at) / everyMs);
  b.at = now;
  if (b.tokens >= 1) { b.tokens -= 1; return true; }
  return false;
}

/** New fault codes in [now] that were not in [before] (notifications only for new faults). */
export function newFaults(before: string[], now: string[]): string[] {
  return now.filter((f) => !before.includes(f));
}

export const FAULT_TEXT_FI: Record<string, string> = {
  no_wifi: "ei Wi-Fi-yhteyttä",
  no_cloud: "ei yhteyttä palveluun",
  sensor: "lämpötila-anturi ei vastaa",
  ir: "lämpöpumpun ohjaus (IR) ei ole käytössä",
  hp_comm: "lämpöpumppu ei vastaa",
  frost: "huonelämpö on alle jäätymisrajan",
  overheat: "huonelämpö on poikkeuksellisen korkea",
  clock: "kello ei ole ajassa",
};
export function faultText(code: string): string {
  return FAULT_TEXT_FI[code] ?? code;
}
