# molaplan-mqtt – device broker (MPL-41)

MQTT 3.1.1 over WebSocket on Cloudflare Workers + Durable Objects (one object per device, WebSocket
hibernation, no server to run). `wss://mqtt.molaplan.com/mqtt/<device id>` (subprotocol `mqtt`).

- **Device** login: username `device` (or `device:<fw>`), password = its secret → checked with the
  `mp_device_auth` RPC (only the hash is stored). May publish `mp/<id>/state|online|resp|diag`, reads `mp/<id>/cmd`.
- **App** login: username `user`, password = the user's account access token. The broker reads
  `mp_devices?id=eq.<id>` with that token, so row-level security decides; only the owner gets in. May publish
  `mp/<id>/cmd`, reads `mp/<id>/#`. Re-checked every 10 min, forced re-login after 60 min.
- Retained `state`, `online` (LWT "0") and `diag` (device diagnostics snapshot every 30 s). JSON payloads.
- Dead sessions: a sweep every 30 s closes connections silent for more than 1,5 × their keepalive (and marks the device offline).
- Limits: device 20 burst then 1 msg / 3 s; app 5 burst then 1 / 2 s per connection, 30 commands / min per user,
  20 connects / min per IP, 10 failed logins / min (Workers rate limit bindings).
- Notifications: offline > 5 min and new faults (6 h dedupe) to the owner's private ntfy topic
  (`ntfy.molaplan.com/<notify_topic>`) and Web Push subscriptions (VAPID, `VAPID_PUBLIC` var + `VAPID_PRIVATE` secret).

Free tier: Durable Objects requests ~100k/day → a few hundred always-connected devices (keepalive 120 s,
alarm every 5 min). Change the broker URL in the firmware (NVS `broker`) and `mqttBrokerBase` in the app if
another server is used.

```
npm ci && npm run check && npm test && npm run test:e2e
npx wrangler deploy
```
