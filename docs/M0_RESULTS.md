# M0 connection spike: results

Fill this in after testing on real hardware. It decides whether peer-to-peer local play
stays the primary path or the relay moves earlier.

Devices: Apple TV model / tvOS version: ______  iPhone model(s) / iOS version: ______
Apple TV network: Wi-Fi / Ethernet (circle one). Date: ______

| # | Scenario | Discovered? | Connected? | Ping p50 / p95 / max (ms) | Notes |
|---|---|---|---|---|---|
| 1 | iPhone and TV on same Wi-Fi | | | | |
| 2 | iPhone Wi-Fi on but not joined to any network | | | | |
| 3 | iPhone on a different Wi-Fi network | | | | |
| 4 | iPhone on cellular only (Wi-Fi on, not joined) | | | | |
| 5 | Apple TV on Ethernet, iPhone not on its network | | | | |
| 6 | Lock iPhone 10 s, unlock: auto-rejoins as same player? | | | | |
| 7 | 2+ phones at once, peer-to-peer | | | | |
| 8 | 5 minutes idle: connection still alive? | | | | |

How to read ping: the TV's overlay (Play/Pause toggles it) shows each player's latest
round trip. Watch it for ~60 seconds per scenario and note typical, worst-typical, and max.

Decision:
- [ ] Peer-to-peer works reliably: keep LocalTransport as primary.
- [ ] Peer-to-peer is flaky: keep same-Wi-Fi local mode, move RelayTransport (M6) up to after M1.
