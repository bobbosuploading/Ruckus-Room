# Ruckus Room: Project Spec

App name: **Ruckus Room**. Xcode project: `RuckusRoom`. Bundle IDs: `com.yourname.ruckusroom` (tvOS) and `com.yourname.ruckusroom.controller` (iOS); replace `yourname` with your developer prefix.

Do not use "Pictionary", "Mario Party", or any Nintendo/Hasbro names or art anywhere in code, assets, or store metadata.

## 1. What we're building

A party game collection that runs on **Apple TV**. Players use their **iPhones/iPads as controllers**. The TV shows the shared screen (board, drawings, questions, results). Each phone shows that player's private controls (buttons, drawing pad, secret role, answers).

Game types, in planned order:
1. Trivia
2. Drawing & guessing
3. Fast minigames (tap races, tilt, timing, memory), in the style of classic party-board minigames
4. Board mode: dice, spaces, and a minigame between rounds
5. Murder mystery: secret roles, private clues, voting

The full agreed lineup (17 games, including prompt-and-vote party games) and its build order
are in `docs/PLAN.md` section 1a. A Family / After Dark content switch serves both family
nights and adult parties.

## 2. Priorities (in this order)

1. **Native iPhone controller with a fast, reliable connection.** Fast-paced minigames should feel instant.
2. **No shared Wi-Fi required.** iPhones should be able to join the Apple TV without being on the same network.
3. **Later:** an online mode plus a **browser controller** for Android users and people who don't want the app.

Non-goals for now: App Store release, accounts or logins, monetization, Android native app.

## 3. Architecture

### Targets / packages
```
RuckusRoom/
├── RuckusCore/            Swift Package, shared by both apps
│   ├── Protocol/       Message types, encoding, versioning
│   ├── Transport/      GameTransport protocol and implementations
│   └── Models/         Player, Room, ControllerLayout, etc.
├── RuckusRoomTV/          tvOS app: runs the game, renders the TV screen
├── RuckusRoomController/  iOS/iPadOS app: the controller
└── (later) relay/      Online relay server (TypeScript)
└── (later) web/        Browser controller
```

- Swift 6, SwiftUI for menus and controller UI, **SpriteKit** for TV game scenes.
- Minimum iOS 18 / tvOS 18 unless there's a reason to go higher.

### Host is the authority
- The **TV decides everything**: scores, timers, turn order, who answered first, randomness.
- Phones only **send input** and **render what the host tells them to show**.
- This keeps all players in sync and prevents most "it's different on my phone" bugs.

### Phones are mostly dumb terminals: the ControllerLayout system
The host sends each phone a `ControllerLayout` describing what to show. The controller app renders it generically. That way new games usually don't need controller app updates, and the future browser controller can render the same layouts.

Initial layout types:
| Layout | Use |
|---|---|
| `buttons` | 1–6 labeled/colored buttons (answers, actions) |
| `bigButton` | Single large tap target (tap races, buzz-in) |
| `textInput` | Type a guess or answer |
| `drawCanvas` | Drawing pad that streams strokes to the TV |
| `tilt` | Sends device motion; shows a simple indicator |
| `vote` | Pick a player or option from a list |
| `secretCard` | Private text/image (role, clue); tap to hide |
| `waiting` | "Look at the TV" plus optional message |

Each layout can request **haptics** (light/medium/heavy/success/fail) on events.

## 4. Transport layer (connection is swappable)

All game code talks to a `GameTransport` protocol, never directly to sockets. The game logic sends the same messages no matter how they travel.

```swift
protocol GameTransport {
    var events: AsyncStream<TransportEvent> { get }   // connected, disconnected, message
    func send(_ message: Envelope, to: PlayerID?) async // nil = broadcast (host side)
    func start() async throws
    func stop()
}
```

### 4a. LocalTransport (build first, primary for iPhones)
- **Network.framework**, with the host advertising a Bonjour service `_ruckusroom._tcp` via `NWListener`, and controllers discovering it with `NWBrowser`.
- Set **`parameters.includePeerToPeer = true`** on both sides. This allows Apple's peer-to-peer Wi-Fi, so iPhones can connect to the Apple TV **without being on the same Wi-Fi network**. They also still work normally when they are on the same network.
- **Reliable channel:** TCP with `noDelay = true`, length-prefixed framing via `NWProtocolFramer`. Used for all state, prompts, answers, and drawing strokes.
- **Fast channel (Milestone 3):** UDP `NWConnection` for high-frequency continuous input (tilt at 30–60 Hz). Latest-value-wins; drop stale packets using `seq`.
- Info.plist (both apps): `NSLocalNetworkUsageDescription`, `NSBonjourServices` = `_ruckusroom._tcp`, `_ruckusroom._udp`.

### 4b. RelayTransport (later)
- WebSocket to a small relay server (Cloudflare Workers + Durable Objects, one Durable Object per room).
- The TV creates a room and gets a 4-letter code. Phones and browsers join with the code over cellular or any Wi-Fi.
- The relay only forwards messages; game logic stays on the TV.
- Served over HTTPS on a real domain, so browser controllers can use device motion.

### 4c. WebController (later)
- Static web app, hosted with the relay, that renders the same `ControllerLayout` types.
- Join by QR code shown on the TV, which encodes the URL plus room code.
- For browser players, tilt minigames get a touch fallback (swipe/drag) if motion isn't available.

## 5. Message protocol

Every message uses one envelope:

```json
{
  "v": 1,
  "type": "input",
  "seq": 1042,
  "t": 183455.221,
  "from": "player-uuid",
  "payload": { }
}
```
- `v`: protocol version. The host rejects incompatible versions with a friendly "update your app" message.
- `seq`: per-sender increasing counter.
- `t`: sender's monotonic clock in seconds, used for timing fairness.
- Encoding: **JSON** to start (easy to debug). Tilt over UDP can switch to a compact binary format in Milestone 3 if needed.

### Core message types
| Type | Direction | Purpose |
|---|---|---|
| `hello` | phone → TV | name, color/avatar, app version, `rejoinToken` if any |
| `welcome` | TV → phone | assigned `playerID`, `rejoinToken`, room info |
| `lobbyState` | TV → all | player list, who's host/VIP, ready states |
| `layout` | TV → one/all | the `ControllerLayout` to show now |
| `input` | phone → TV | button pressed, text, stroke points, vote, etc. |
| `motion` | phone → TV | tilt data (UDP fast channel when available) |
| `haptic` | TV → one | trigger haptic feedback |
| `ping` / `pong` | both | latency and clock offset |
| `kick` / `bye` | both | leave or remove player |

### Timing fairness (important for fast games)
- Run a ping/pong every 2 seconds per player. Track round-trip time and estimate each phone's **clock offset** from the host.
- For buzz-in and reaction games, the host judges by **offset-corrected input timestamps**, not arrival order, so a player with a slower connection isn't penalized.
- Debug overlay on the TV, toggled from the Siri Remote, shows each player's ping in ms.
- Target: under 30 ms round trip locally. Log a warning above 80 ms.

### Reconnects
- The phone stores its `rejoinToken`. If the connection drops (screen locks, app switches), it auto-reconnects and resumes as the same player with the same score.
- The host keeps a disconnected player's slot for 5 minutes before removing them (long enough for a text or quick call).
- The TV keeps its screen awake (no screen saver or sleep) while anyone is in the room.
- The controller keeps the screen awake (`isIdleTimerDisabled`) while in a game.

## 6. Join flow (iPhone app)
1. Open app. It shows nearby Apple TVs running Ruckus Room, found automatically.
2. Tap the TV, enter a name, and pick a color. Remember these for next time.
3. The TV lobby shows players appearing live. The first player to join is the "VIP" and can start the game from their phone.
4. Later, with the online mode, the app gets a "Join with code" option as well.

## 7. Host game modules

```swift
protocol PartyGame {
    static var info: GameInfo { get }          // name, min/max players, description
    func start(players: [Player], context: GameContext)
    func handle(input: Envelope, from: PlayerID)
    func tick(dt: TimeInterval)                // for timed/real-time games
    var scene: SKScene { get }                 // what the TV shows
}
```
`GameContext` gives games access to sending layouts and haptics, timers, scores, and a seeded random generator.

## 8. Milestones

**M0: Connection spike (do this first, on real hardware)**
- Minimal tvOS and iOS apps. The phone discovers the TV, connects, and shows live ping in ms.
- Test on a **real Apple TV and iPhone**, both on the same Wi-Fi and with the iPhone **not** on the TV's Wi-Fi (peer-to-peer). The simulator can't test peer-to-peer.
- Record results. If peer-to-peer doesn't work reliably, note it, keep same-Wi-Fi local mode, and move the relay earlier.

**M1: Lobby + Trivia**
- Full join flow, lobby, reconnects, ControllerLayout rendering (`buttons`, `waiting`), scores.
- Trivia: question on TV, answers on phones, faster correct answers score more, results screen.
- Question packs loaded from bundled JSON files.
- Siri Remote can navigate menus.

**M2: Drawing game**
- `drawCanvas` and `textInput` layouts. Strokes stream live to the TV, sent in small batches every ~30 ms.
- Rotating drawer, word list from JSON, guess matching that tolerates typos and capitalization.

**M3: Fast minigames**
- UDP fast channel and the `tilt` and `bigButton` layouts, with haptics.
- 3–4 minigames, for example: tap race, tilt marble maze, stop-the-timer, memory sequence.
- Timing fairness using clock offsets.

**M4: Board mode**
- Board scene, dice roll from phone, spaces with events, a random minigame after each round, stars/coins, winner screen.

**M5: Murder mystery**
- `secretCard` and `vote` layouts, scripted scenarios in JSON (roles, clues per round, solution), discussion timer, final accusation.

**M6: Online mode + browser controller**
- Relay server, room codes, QR join, web controller rendering the same layouts, touch fallback for tilt.

## 9. Testing
- **Bot players:** a debug option on the host to add fake players that send random inputs. This allows testing 6–8 players alone.
- Unit tests in `RuckusCore` for message encoding/decoding, framing, and the clock-offset math.
- The tvOS and iOS simulators on the same Mac can test the local connection, except peer-to-peer.
- Before calling a milestone done, test on real devices with at least 2 phones.

## 10. Content
- Trivia questions, drawing words, and murder mystery scenarios live in bundled JSON files under `Content/`, separate from code, so they can be added or edited easily.
