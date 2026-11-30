# M0 connection spike: results

Fill this in after testing on real hardware. It decides whether peer-to-peer local play
stays the primary path or the relay moves earlier.

Devices: Apple TV model ______ / tvOS 27.2.1   iPhone model ______ / iOS 27.2.1
Apple TV network: **Ethernet**. Date: Nov 29, 2026 (builds 1 and 2).

| # | Scenario | Discovered? | Connected? | Path shown | Ping p50/p95/max, slow ping (ms) | Same, fast ping (ms) | Notes |
|---|---|---|---|---|---|---|---|
| 1 | iPhone and TV on same Wi-Fi | Yes | Yes | (not recorded) | ~150 avg, spikes ~200 | < 10 | TV on Ethernet, phone on home Wi-Fi |
| 2 | iPhone Wi-Fi on but not joined to any network | Yes | Yes | (not recorded; expected peer-to-peer) | ~150 | < 10 | TV on Ethernet, so this also covers scenario 5 |
| 3 | iPhone on a different Wi-Fi network | | | | | | |
| 4 | iPhone on cellular only (Wi-Fi on, not joined) | | | | | | |
| 5 | Apple TV on Ethernet, iPhone not on its network | Yes | Yes | see #2 | ~150 | < 10 | Same run as #2 |
| 6 | Lock iPhone 10 s, unlock: auto-rejoins as same player? | Yes | Yes | | | | Build 3: left the app for a couple of minutes, came back and rejoined automatically (5-minute hold) |
| 7 | 2+ phones at once, peer-to-peer | Yes | Yes | | | | Build 3: two iPhones joined as separate players; Buzz press reached the TV in under 5 ms on both |
| 8 | 5 minutes idle: connection still alive? | Yes | Yes | | | | Build 3: phone left untouched on the Buzz screen for 5 min still buzzed. A second phone away from the app for 5+ min was removed as designed, and the remaining phone became VIP |

How to read ping: the TV's overlay (Play/Pause toggles it) shows each player's
now / typical (p50) / worst 5% (p95) / max over the last 60 s, and how the phone is connected
("peer-to-peer (awdl0)" or "Wi-Fi via network (en0)"). Wait ~60 s per scenario, then note the
numbers twice: once with "Fast ping: off" (every 2 s) and once with "Fast ping: on" (10×/s).
If fast ping is much lower, the phone's Wi-Fi power saving was inflating the slow-ping numbers.

First run (build 1, Nov 29, 2026): connected fine; average ~90 ms, spikes to ~200 ms
iPhone on home Wi-Fi, Apple TV on Ethernet, so traffic went through the router (scenario 1 path). A router path like this is normally 5–20 ms, which points to iPhone Wi-Fi power saving between the 2 s pings.

**Finding (build 2):** with pings every 2 s, the iPhone's Wi-Fi power saving adds ~150 ms; with
pings 10×/s the round trip stays under 10 ms, both through the router and without the phone on any
Wi-Fi network. Fix: 10×/s ping is now the default (build 3), so phones stay awake whenever connected.

Decision:
- [x] Peer-to-peer works reliably: keep LocalTransport as primary. Rejoin and 2 phones confirmed
  on build 3 (Buzz under 5 ms). 5 min idle confirmed too. M0 complete.
- [ ] Peer-to-peer is flaky: keep same-Wi-Fi local mode, move RelayTransport (M6) up to after M1.
