# Browser controller

Lets anyone join from a phone's web browser: Android phones, and iPhones that don't have the
app. No internet needed; everything runs on the local Wi-Fi.

## How it works

- `WebHostTransport` (RuckusCore, Network.framework) runs a tiny HTTP server on the Apple TV,
  port **8080** (any free port if 8080 is taken). `GET /` serves `controller.html`;
  `GET /ws` upgrades to a WebSocket.
- Each WebSocket text message is one JSON `Envelope`, exactly what the app sends over TCP.
  `CompositeHostTransport` merges browsers with app phones and bots, so `HostSession` and
  the games can't tell them apart. Browsers send `appVersion` `"web-1"`.
- The page (`RuckusCore/Sources/RuckusCore/Web/controller.html`) renders every
  `ControllerLayout` kind generically in the Neon Party look: buttons, big buzzer, text
  guesses, drawing pad, vote, secret card, tilt (where the browser allows motion), scoreboard,
  leader hand-off, age band ("Who's playing?" on the join screen and an age chip that steps through the bands; sends `playerOptions` with `ageBand` and `isKid`),
  kid word buttons under text guesses (`TextInput.choices`), Leave. Choices can sit in a grid (`Buttons.columns`), as Echo pads (`style: "pads"`), with letter or piece badges (`Option.badge`), and the big button can be a die (`BigButton.shape`), so phones match the TV. A big button with `pressID` is hold-to-act (Pachisi: hold the die, let go to roll); shake-to-roll (`shakeToTap`) is iPhone-app only.
- **Timing stays fair.** The page answers the TV's 10×/s pings with its own clock
  (`performance.timeOrigin + performance.now()`), and stamps taps with the touch event's own
  time, so `hostTime(of:from:)` corrects browser buzzes just like app buzzes.
- The lobby QR code points at `http://<TV IP>:8080/`. iPhone visitors first see a big "Play with
  the app" screen with the TestFlight link (`ControllerInvite.link`) and a "Play in the browser
  instead" fallback (remembered as `rr.web`), so they don't join twice. If the TV has no LAN
  address, the lobby falls back to the app QR code.
- Duplicates: a join whose name matches a *disconnected* player (ignoring case) takes over that
  slot, score and all (`HostSession.stalePlayer(named:)`), and the old page's token is retired:
  if it comes back, it's told it's playing on another device. The leader can remove anyone from
  the Leader sheet (`removePlayer`), and the TV remote can from the lobby's "Remove player" menu.
- Rejoin: the page keeps its rejoin token in `localStorage`, reconnects with backoff, and
  reconnects at once when the tab comes back to the foreground. A silent looping video keeps
  the screen awake (no Wake Lock on plain http).

## Limits

- Browsers must be on the **same Wi-Fi** as the Apple TV (no peer-to-peer like the app).
  Guest networks with "client isolation" block it.
- Slightly more touch-to-TV delay and jitter than the app (browser input pipeline, Android
  Wi-Fi power saving). Fine for everything; for buzzer games the TV notes that the app is
  a bit quicker (`GameInfo.isFastReaction`).
- If the phone locks or the tab is switched away, the TV drops it after ~3 s and holds the
  spot for 5 minutes; coming back rejoins with the same score.
- Tilt needs motion sensors, which many browsers only share over https. The page says so and
  suggests the app.
- No haptics on iPhone Safari (Android vibrates).

## Adding a layout kind

Add a renderer under `renderers` in `controller.html` (the `pageRendersEveryLayoutKind` test
fails until you do). Preview without the TV:

```sh
node tools/web/mock-host.mjs     # prints http://<your Mac's IP>:8080/
```

Open that on any phone on the same Wi-Fi. The mock TV shows a menu of every layout kind and
logs inputs with the touch-to-TV latency.
