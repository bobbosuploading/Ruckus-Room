# M0 connection spike: results

Fill this in after testing on real hardware. It decides whether peer-to-peer local play
stays the primary path or the relay moves earlier.

Devices: Apple TV model / tvOS version: ______  iPhone model(s) / iOS version: ______
Apple TV network: Wi-Fi / Ethernet (circle one). Date: ______

| # | Scenario | Discovered? | Connected? | Path shown | Ping p50/p95/max, slow ping (ms) | Same, fast ping (ms) | Notes |
|---|---|---|---|---|---|---|---|
| 1 | iPhone and TV on same Wi-Fi | | | | | | |
| 2 | iPhone Wi-Fi on but not joined to any network | | | | | | |
| 3 | iPhone on a different Wi-Fi network | | | | | | |
| 4 | iPhone on cellular only (Wi-Fi on, not joined) | | | | | | |
| 5 | Apple TV on Ethernet, iPhone not on its network | | | | | | |
| 6 | Lock iPhone 10 s, unlock: auto-rejoins as same player? | | | | | | |
| 7 | 2+ phones at once, peer-to-peer | | | | | | |
| 8 | 5 minutes idle: connection still alive? | | | | | | |

How to read ping: the TV's overlay (Play/Pause toggles it) shows each player's
now / typical (p50) / worst 5% (p95) / max over the last 60 s, and how the phone is connected
("peer-to-peer (awdl0)" or "Wi-Fi via network (en0)"). Wait ~60 s per scenario, then note the
numbers twice: once with "Fast ping: off" (every 2 s) and once with "Fast ping: on" (10×/s).
If fast ping is much lower, the phone's Wi-Fi power saving was inflating the slow-ping numbers.

First run (build 1, Nov 29, 2026): connected fine; average ~90 ms, spikes to ~200 ms
iPhone on home Wi-Fi, Apple TV on Ethernet, so traffic went through the router (scenario 1 path). A router path like this is normally 5–20 ms, which points to iPhone Wi-Fi power saving between the 2 s pings.

Decision:
- [ ] Peer-to-peer works reliably: keep LocalTransport as primary.
- [ ] Peer-to-peer is flaky: keep same-Wi-Fi local mode, move RelayTransport (M6) up to after M1.
