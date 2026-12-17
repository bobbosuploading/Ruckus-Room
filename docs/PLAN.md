# Ruckus Room: Implementation Plan

Built from `SPEC.md` (Nov 29, 2026). The spec says *what*; this says *how and in what order*,
plus the decisions made while scaffolding and the risks to watch.

## 1. Summary

- **What exists now:** a generated-from-YAML Xcode project with two apps (tvOS host, iOS
  controller) and a shared Swift package, `RuckusCore`, that already contains the M0 essentials:
  message envelope and codec, length-prefixed framing, clock-offset math, the `ControllerLayout`
  model, a Network.framework transport with Bonjour and peer-to-peer enabled, an in-memory
  loopback transport, and host/controller sessions with join, VIP, rejoin tokens, auto-reconnect,
  and ping. The TV shows a lobby with a ping overlay; the phone finds TVs, joins, and shows its ping.
- **What comes next:** see the game lineup in section 1a; wave 1 (M2b) is built, the rest of wave 2 (M3) is next.
- **How you'll work:** your Mac (Sequoia 15.8, Xcode 26.x) is for editing, free compile checks
  (`make build`) and the shared-package unit tests (`make test-core`). No simulators, and it can't
  install onto iOS/tvOS 27 devices directly, so **every run of the apps goes through TestFlight**:
  archive and upload from the Mac (free), or Xcode Cloud manual workflows when that's easier.
  See section 2a.

> Verified on your Mac (Xcode 26.0.1, Nov 29, 2026): both apps compile and all 24 `RuckusCore`
> tests pass, with no code changes needed.

## 1a. Game lineup (agreed Nov 30, 2026)

Ruckus Room should work for **family game nights and for adult parties** (friends over, drinks,
looking for laughs). One switch on the TV picks the content: **Family** or **After Dark** (name
not final). Every content pack gets a `rating`; After Dark adds cheekier packs on top of the
family ones. After Dark can be spicy, crude, or raunchy, but **never about infidelity**
(cheating, exes, who'd hook up with whom in the room): groups are often married couples.
Drinking rules stay out of the app.

**Later (not scheduled):** a crowd setting or separate pack line for singles / dating couples /
mixed groups, where relationship prompts are allowed. It may be the same games with packs
labeled by crowd. Until then, write for married couples.

Names below are working titles. All games are original designs; describe genres generically.

| # | Game | What it is | Wave |
|---|------|------------|------|
| 1 | **Trivia** (Classic + Buzzer) | Multiple-choice questions; Buzzer is first-press-answers. | Built (M1) |
| 2 | **Draw & Guess** | One player draws a word on their phone, everyone else types guesses. | Built (M2) |
| 3 | **Face Off** | Two players answer the same funny prompt; the room votes for the best. | Built (M2b) |
| 4 | **Same Brain** | Everyone answers a prompt ("name a breakfast food"); score for matching the crowd. | Built (M2b) |
| 5 | **Who's Most Likely** | A prompt ("who'd survive longest on a desert island?"), everyone secretly votes for a player, the TV reveals the tally. | Built (M2b) |
| 6 | **Tap Frenzy** | Mash a big button for 10 s; most taps wins. | 2 (M3) |
| 7 | **Marble Run** | Tilt your phone to roll your marble through a maze on the TV. | 2 (M3) |
| 8 | **Dead Stop** | A timer counts up, then hides; stop it as close to 7.00 s as you can. | 2 (M3) |
| 9 | **Echo** | Repeat a color sequence that grows by one each round; miss and you're out. | 2 (M3) |
| 10 | **Hair Trigger** | Wait for GO, then tap first; tapping early knocks you out. | 2 (M3) |
| 11 | **Hot Potato** | Flick your phone to pass the bomb; whoever holds it when it pops loses. | 2 (M3) |
| 12 | **Head Count** | Animals stream across the TV; count only the kind asked for. | 2 (M3) |
| 13 | **Party Board** | Roll on your phone, move around a board, random minigame (6–12) after each round. | 2 (M4) |
| 14 | **Scribble Chain** | Draw a prompt, the next player guesses it, the next draws that guess; watch it drift. Reuses the drawing pad. | Built (M5) |
| 15 | **Bluff Stuff** | Everyone writes a fake answer to an obscure question, then picks the real one; score when others fall for your fake. | Built (M5) |
| 16 | **Odd One Out** | Everyone sees the same secret place except one player; find them before they work out where you are. | Built (M5) |
| 17 | **Murder Mystery** | Secret roles, private clues, discussion, final vote. | 3 (M5) |
| 18 | **Charades** | The actor's phone shows a secret word; act it out while the room guesses out loud; the actor taps who got it. Teams or free-for-all. | 3 (M5) |
| 19 | **Wolves & Villagers** (working title) | Classic hidden-role game: secret roles on phones, wolves pick a target at night, everyone discusses and votes by day. TV narrates. | 3 (M5) |
| 20 | **Farkle** | Push-your-luck dice: roll 6, keep scorers, bank or risk it. Dice on TV, keep/bank/roll on phone. | 4 (M5b) |
| 21 | **Pass the Chips** | Left/center/right chip-passing dice game; pure luck, quick laughs. (Original name; don't use the "LCR" brand.) | 4 (M5b) |
| 22 | **Pachisi** | Traditional race board game: roll, move pieces home, land on others to send them back. Generic name only. **Pulled forward for the Dec 11 trip** (kid-friendly rules, teams for big groups). | 4 (M5b) |
| 23 | **Dominoes** | Point scoring ("all fives" style: score when open ends total a multiple of 5) plus pips left in opponents' hands; target score chosen by players (100 / 150 / 200 / 250). Tiles in hand on the phone. | 4 (M5b) |
| 24 | **Bingo** | TV calls numbers, each phone is your card (auto-mark optional); patterns selectable. | 4 (M5b) |
| 25 | **Crazy Eights** | Match suit or rank, eights wild, first out wins; multi-round with points. Hand on the phone. | 4 (M5b) |

**Players: 2–12** (agreed Nov 30, 2026; `HostSession.maxPlayers` raised from 8 to 12 for build 13).
Twelve player colors: the original eight plus lime, brown, navy and maroon, each at least as far
from the others as the closest original pair. The TV gives every player their own color (the one
their phone asked for unless it's taken, then the first free one, original eight first). Phones on
build 12 or older can't read the new colors, so everyone should update before a 9+ player night.
TV screens that show every player (lobby, setup, scoreboards, Trivia, Draw & Guess and minigame
strips) switch to a compact layout above 8 players; the lobby and scoreboards use two rows/columns.
Games outside 2–12: Draw & Guess, Face Off, Same Brain, Who's Most Likely, Hot Potato, Bluff Stuff,
Pass the Chips 3–12; Scribble Chain, Odd One Out, Charades 4–12; Wolves & Villagers 6–12;
Murder Mystery 4–10; Marble Run, Party Board, Crazy Eights 2–8; Dominoes 2–4. Pachisi is 2–12: up to
four sides, so five or more players (or the Teams setting) play as teams that share a side.
Set these as each game's `minPlayers`/`maxPlayers`; the TV greys out games that don't fit the room.
With **Debug tools** on (the existing lobby toggle, which also works in TestFlight builds), every
game is selectable at any player count, including 1. Each game must still start and finish
without crashing when short-handed (e.g. no voters in Face Off just skips the vote); bots can fill seats.

**Game picker rows (added Dec 1, 2026, for build 13):** the TV lobby shows one sideways-scrolling
row per category (Apple TV home style) instead of a grid, and the leader's phone lists games under
the same headings. Rows, in order: Trivia & Words, Party Prompts, Draw & Act, Quick Minigames,
Secret Roles, Board Dice & Cards (`GameCategory`; each game sets `GameInfo.category`). Rows with no
games for the crowd are hidden. Games whose min/max don't fit the connected player count are
greyed out (TV and phone) but still selectable; Debug tools turns greying off.

**Order:** wave 1 (prompt and voting games + the content switch) comes before the minigames
because it reuses the existing `buttons`/`textInput` layouts and gives the most laughs per
build. M2b is a new milestone; M3–M6 keep their old numbers so existing references stay valid.

## 2. Tech choices

| Area | Choice | Why |
|---|---|---|
| Project generation | **XcodeGen** (`project.yml`), generated `.xcodeproj` committed | One readable YAML instead of a merge-conflict-prone `.pbxproj`. Simpler than Tuist (no account, no Swift DSL to learn). Committing the generated project means a fresh clone opens straight in Xcode, and Xcode Cloud works without extra steps if you enable it later. |
| Language | Swift 6 language mode, strict concurrency | Per spec. Network code is confined to serial queues (`@unchecked Sendable` classes); UI-facing sessions are `@MainActor @Observable`. |
| Min OS | iOS 17 / tvOS 17 (spec said 18) | Lowered because your Mac may not run the newest Xcode. Nothing in the code needs 18: `@Observable`, `ContentUnavailableView` and `MainActor.assumeIsolated` are iOS 17 APIs. See section 2a. |
| UI | SwiftUI for menus, lobby, controller | Per spec. tvOS focus engine handles Siri Remote navigation for free. |
| TV game scenes | SpriteKit (`SKScene` inside SwiftUI via `SpriteView`) | Per spec. Starts in M1 for the Trivia question/results screens; essential from M3. |
| Networking | Network.framework: `NWListener` + `NWBrowser`, Bonjour `_ruckusroom._tcp`, `includePeerToPeer = true`, TCP `noDelay` | Per spec. Peer-to-peer (AWDL) is what lets phones join without the TV's Wi-Fi. |
| Framing | Own `FrameCodec` (4-byte big-endian length + JSON) on raw TCP | Same wire format the spec describes, but pure Swift so it's unit-tested on any platform. `NWProtocolFramer` can be swapped in later without changing the wire. |
| Game controllers | **GameController.framework not needed for players.** Siri Remote input comes through SwiftUI focus and `onPlayPauseCommand` / `onMoveCommand`. | Phones are the controllers. Revisit only if you want MFi/Xbox/PlayStation pads as an extra input later. |
| Phone motion (M3) | Core Motion `CMMotionManager.deviceMotion` gravity vector | Lowest-latency tilt source; sent over the UDP fast channel. |
| Tests | **Swift Testing** (`@Test`, `#expect`) in `RuckusCore` | Modern, parameterized, runs in Xcode and with `swift test`. Covers encoding, framing, clock math, and full join/rejoin flows over the loopback transport. |
| Edit & unit test | **Your Mac**: `make build` (compile only) and `make test-core` | Free, no compute hours. No simulators on this Mac, so these are the only local checks. |
| Device builds | Xcode Cloud + `ci_scripts/`, manual TestFlight workflows | The only way to get the apps onto your iOS/tvOS 27.2.1 devices from this Mac. Kept inside the free 25 hours/month (shared with your other app); PR Checks stays off. |
| Online relay (M6) | Cloudflare Workers + Durable Objects (TypeScript) | Per spec. Separate `relay/` folder, its own CI later (GitHub Actions or Wrangler). |

## 2a. Toolchain requirements (and how to lower them)

Your Mac (macOS Sequoia 15.8, Xcode 26.0.1) can't run the newest Xcode, so the project deliberately avoids
anything newer than it needs. The current requirements fit Xcode 16 or 26, which Sequoia runs.

**What the project needs today**

| Setting | Value | Where | Needs |
|---|---|---|---|
| Deployment targets | iOS 17.0 / tvOS 17.0 | `project.yml` › `options.deploymentTarget`; `RuckusCore/Package.swift` › `platforms` | Xcode 15+ |
| Package macOS platform (for `swift test`) | macOS 14 | `Package.swift` | Mac on macOS 14 to run `make test-core` |
| Swift tools version | 6.0 | first line of `Package.swift` | **Xcode 16+** |
| Swift language mode | 6 | `project.yml` › `SWIFT_VERSION`; implied by tools 6.0 | **Xcode 16+** |
| Test framework | Swift Testing (`import Testing`) | `RuckusCore/Tests` | **Xcode 16+** |

Newest APIs used: `@Observable`, `ContentUnavailableView`, `MainActor.assumeIsolated` (all iOS 17);
`Task.sleep(for:)`, `NSLock.withLock`, `presentationDetents` (iOS 16). No iOS 18 or newer APIs.

**Lowering paths**

| Your Xcode (minimum macOS) | Works as is? | Changes needed |
|---|---|---|
| Xcode 16 or newer (macOS 14.5+) | Yes | None. |
| Xcode 15.x (macOS 13.5+; 15.3+ needs macOS 14) | No | About an hour of mechanical work: `swift-tools-version: 5.9`, `SWIFT_VERSION: "5.0"` plus `SWIFT_STRICT_CONCURRENCY: complete`, and port the 5 test files from Swift Testing to XCTest. Targets stay at 17. |
| Xcode 14.x (macOS 12.5+) | No | Bigger: deployment targets to 16; replace `@Observable` with `ObservableObject`/`@Published`, replace `ContentUnavailableView` and `assumeIsolated`; the XCTest port above. A few hours. |
| Older | Not recommended | Too far behind current devices (see the risk below). |

**Your setup: macOS Sequoia 15.8, devices on iOS/tvOS 27.2.1.**

What Sequoia can run (Apple's minimums, to the best of current knowledge):

| Xcode | Runs on Sequoia 15.8? | Notes |
|---|---|---|
| 16.x | Yes | 16.3+ needs macOS 15.2+. |
| 26.x | Yes (needs macOS 15.6+) | **Recommended: the newest 26.x release.** Swift 6.2, iOS/tvOS 26 SDKs. |
| 27.x | Very likely no | Expected to need macOS 26 (Tahoe), like each Xcode generation needs the previous year's macOS. |

If the Mac App Store only offers a version that needs Tahoe, download the latest 26.x from
developer.apple.com/download/all.

**Confirmed: you have Xcode 26.0.1** (Swift 6.2, iOS/tvOS 26 SDKs). The project needs nothing newer.
Updating to the latest 26.x is **optional**: it brings compiler and Swift Testing bug fixes,
which can help if a strange compile error shows up, but no feature this project uses requires it,
and TestFlight accepts uploads from any Xcode 26 release. Update when convenient (it's a large
download on a slow Mac), not before starting.

**What that means for the project:** with Xcode 16 or 26 everything works **as is**: no changes
from the lowering table above. `make build` and `make test-core` both run on your Mac.

**What it can't do:** install or debug on iOS/tvOS 27.2.1 devices. That needs Xcode 27, so
**running from Xcode onto your iPhone and Apple TV isn't possible** from this Mac.

**Two ways to get builds onto your devices** (an app built with the iOS 26 SDK runs fine on iOS 27):
1. **Archive on your Mac and upload to TestFlight yourself (free, recommended for now).**
   In Xcode: pick *Any iOS Device*, **Product › Archive**, then **Distribute App › TestFlight
   Internal Only**; repeat with the TV scheme and *Any tvOS Device*. Uses no Xcode Cloud hours and
   no simulator. This works as long as App Store Connect accepts uploads built with Xcode 26.
   Apple usually raises the minimum each spring (most likely to Xcode 27 around April 2027);
   after that, switch to option 2.
2. **Xcode Cloud manual TestFlight workflows** (`docs/XCODE_CLOUD.md`): builds on Apple's Macs.
   About 20–30 minutes of the free 25 hours per round (controller + TV). Use it if local archiving
   is too slow on your Mac, or once uploads from Xcode 26 are no longer accepted.

Either way:
- Placeholder tvOS app icon and Top Shelf images are in place (TestFlight requires them).
  Swap the PNGs in `RuckusRoomTV/Assets.xcassets/App Icon & Top Shelf Image.brandassets` for real art later.
- Get `make build` and `make test-core` green first, and batch changes into one TestFlight round
  per real-device session.
- Keep APIs at iOS/tvOS 26 or older so local Xcode 26 builds keep working; Xcode Cloud can be
  pinned to the same Xcode in its Environment settings if its newer compiler ever complains.

## 3. Architecture (as built)

```
 iPhone (RuckusRoomController)                 Apple TV (RuckusRoomTV)
 ┌──────────────────────────────┐              ┌───────────────────────────────────┐
 │ SwiftUI views                │              │ SwiftUI lobby / menus             │
 │  └ ControllerLayoutView      │              │ SpriteKit scenes (M1+)            │
 │ ControllerSession (@MainActor)│             │ PartyGame modules (M1+)           │
 │  · hello / rejoin token      │              │ HostSession (@MainActor)          │
 │  · pong, haptics, layout     │              │  · players, VIP, 60 s grace slots │
 │  · auto-reconnect (1–8 s)    │              │  · ping every 2 s, ClockSync      │
 │ GameTransport ───────────────┼── TCP/JSON ──┼─ GameTransport                    │
 │  LocalControllerTransport    │  (Bonjour,   │   LocalHostTransport (NWListener) │
 │  HostBrowser (NWBrowser)     │  P2P Wi-Fi)  │   LoopbackTransport (tests, bots) │
 └──────────────────────────────┘              └───────────────────────────────────┘
                     RuckusCore (Swift package, shared by both apps)
```

Code map (`RuckusCore/Sources/RuckusCore/`):

| Folder | Contents |
|---|---|
| `Protocol/` | `Envelope`, `Message`, payload structs, `MessageCodec` (version check first), `FrameCodec`/`FrameDecoder`, `ClockSync` |
| `Models/` | `Player`, `PlayerID`, `PlayerColor`, `ControllerLayout` (all 8 kinds), `HapticStyle` |
| `Transport/` | `GameTransport` protocol, `PeerID`, `TransportEvent`, Local host/controller transports, `HostBrowser`, Loopback |
| `Session/` | `HostSession`, `ControllerSession` |

### Decisions that refine the spec

1. **`send` is synchronous** (`func send(_:to:)`, not `async`). It enqueues on the transport's
   serial queue, which guarantees messages leave in the order the session sent them. With an
   `async` send, `welcome` → `lobbyState` → `layout` could be reordered.
2. **Transport-level `PeerID` vs game-level `PlayerID`.** A connection gets a fresh `PeerID`;
   `HostSession` maps it to a `PlayerID` after `hello`. Rejoins get a new `PeerID` but keep the
   `PlayerID` and score.
3. **`GameTransport.disconnect(_:)`** added so the host can kick or replace a stale connection.
4. **`TransportEvent.protocolError`** lets the host answer a too-new/too-old phone with
   `kick(updateRequired)`. Compatibility rule: `hello`, `welcome`, `kick` never change shape.
5. **Ping is host-initiated** and carries `lastRTT`, so the phone can show its own ping without a
   second ping loop. Clock offset uses the lowest-RTT sample of the last 10 (NTP-style).
6. **`ControllerLayout` wire format is flat**, discriminated by `kind`
   (`{"id":"q1","kind":"buttons","options":[…]}`), so the future web controller can render it with a
   plain `switch`. Inputs echo the `layoutID` so the host can ignore taps on stale screens.
7. **Bundle ID prefix and Team ID** live in `Config/Shared.xcconfig`, not scattered in the project.

## 3a. Browser controller (added Nov 30, 2026)

Android phones (and iPhones without TestFlight) join from the browser: the TV serves a
self-contained web page and a WebSocket on its local network (`WebHostTransport`, port 8080),
and the lobby QR code opens that page. Same envelopes, same `ControllerLayout`s, same clock
sync, so every game works in the browser without extra code. Details and testing steps:
`docs/WEB_CONTROLLER.md`.

## 3b. Kid mode (added Dec 1, 2026)

Each player can switch on **Kid mode** on their own phone: on the join screen, or mid-game
(the "…" menu in the app, the "Kid" chip in the browser). The phone sends a `playerOptions`
message after every `welcome` and on each change; the TV stores it as `Player.isKid` (shown
as "Kid mode" on the lobby tile) and refreshes that player's screen. What it does today:

- **Drawing game:** sounds-like spelling counts ("elefant", "jiraf", "kat", "lite house"),
  swapped letters and plurals count, but a different first sound doesn't ("fish" for "dish").
  The hint always shows the first letter. After 12 s, four word buttons (the answer plus the
  drawer's other choices as decoys) appear under the field; a wrong one disappears and the
  buttons lock for 5 s with a countdown on the phone, so kids can't just tap through them all.
  Typed guesses are never locked. The TV ignores taps during the lock (older phones still show
  live buttons). (`GuessMatcher.judge(forgiving:)`, `TextInput.choices`,
  `TextInput.choicesLockedFor`, `Settings.kidPickCooldown`.)
- **Trivia:** two answers instead of four; a wrong buzz-in answer costs nothing.

New games should check `player.kid` and make things easier where it fits (fewer options,
no penalties, simpler prompts).

**Kid-friendly batch (Dec 1, 2026, for the next test build):** a **Kids** trivia topic (80
easy questions) and a **Kids** drawing-word topic (62 simple words), both `inMix: false`; and
three no-reading minigames pulled forward from M3: **Tap Frenzy** (3 rounds of 10 s mashing;
kids' taps count 1.5×), **Echo** (everyone repeats a growing color sequence at once; kids get
3 lives, grown-ups 1), and **Hot Potato** (holder taps PASS, it goes to a random player, pops
at a hidden 8–22 s; survivors score, kids a bit more). Hot Potato uses a PASS button instead of
the planned flick so it works in the browser too. Their TV screens live at the end of
`RoomView.swift` so no project regeneration was needed.

## 3c. Crowd switch and age bands (added Dec 1, 2026, for build 12)

**Crowd** (`Crowd`, TV only): **Family**, **After Dark** or **Kids**, switched with the
"Crowd" button under the lobby's games or the leader's phone ("Crowd: Family"). The lobby shows
it under the status line. Remembered on the TV, except After Dark: a fresh launch never opens
on After Dark.
- Packs carry `rating` (`kids`, `family` default, `afterDark`). Family plays family packs plus
  the Kids topic when picked; After Dark adds the After Dark packs (in the mix and as a topic);
  Kids plays kids packs only. `TriviaPack/WordPack.isPlayed(for:crowd:)`.
- Kids shows only games with `GameInfo.isKidFriendly` (all of today's except Buzzer Trivia,
  which is a reading race). New games are left out of Kids until they opt in.
- First After Dark packs: `trivia/after-dark-1.json` (32 questions) and
  `words/after-dark-1.json` (67 words). Cheeky, never about infidelity.
- After Dark with a kid's age picked on a phone: the lobby shows a heads-up.
- **After Dark PIN** (added Dec 5, 2026; `AfterDarkLock`, `GrownUpCheck`): After Dark is hidden
  (the Crowd dropdown offers Family and Kids) until a grown-up sets it up from the lobby's
  **Grown-ups** button: a grown-up check (a multiplication written in words, 13–29 × 6–9,
  answered on an on-screen number pad, new question after each miss; modeled on Apple's
  parental gates), then a 4-digit PIN typed twice. After that the TV's Crowd dropdown lists
  After Dark, and picking it asks for the PIN (Cancel leaves the crowd as it was). Dec 6: the
  Crowd button became a dropdown so the PIN no longer pops up every time a cycle passes After
  Dark; setup settings with more than two values (topic, difficulty, rounds, Pachisi rules,
  voice, style) are dropdowns on the TV too. On/off switches and the leader's phone still cycle. Grown-ups also has Change PIN
  (old PIN), Forgot PIN (grown-up check again) and Turn off After Dark (PIN; hides it again).
  Five wrong PINs lock it for 1 minute, doubling to at most 30. The PIN is a salted hash in the
  TV's UserDefaults. **Phones can never switch to After Dark**, only away from it; switching to
  it takes the TV remote and the PIN. Why: a friend's kid could otherwise be the first to find
  After Dark and pick the PIN. tvOS Screen Time can't be read per feature (no API on tvOS), so
  it only applies through the app's own age rating.

**Age bands** (`AgeBand`, replaces the Kid mode switch): each phone picks "Who's playing?":
Grown-up, 10–12, 7–9 or 4–6 (join screen; mid-game in the app's "…" menu or the browser's age
chip). Sent in `PlayerOptions.ageBand` alongside `isKid` (older TVs keep working); stored as
`Player.ageBand`, with `Player.band` falling back to 7–9 for an old phone's kid mode. Privacy:
a band, never a birthday; phone → TV on the local network only, never stored on the TV or sent
anywhere else. Don't list the app in the App Store Kids category (parental gates, extra review).

| | 4–6 | 7–9 (old kid mode) | 10–12 | Grown-up |
|---|---|---|---|---|
| Trivia answers on the phone | 2 | 2 | 3 | all |
| Drawing word buttons after | 6 s | 12 s | 24 s | never |
| Drawing: forgiving spelling, first letter | yes | yes | yes | no |
| Echo lives | 4 | 3 | 2 | 1 |
| Tap Frenzy tap value | 2× | 1.5× | 1.25× | 1× |

Kids who draw are offered the easiest words in the pool. Echo flashes slower when a 4–6 year-old
is playing.

**Kids crowd tailoring:** in kids packs, difficulty means age (1: 4–6, 2: 7–9, 3: 10–12).
Trivia questions take turns between the bands in the room (`PreparedQuestion.pickTakingTurns`)
and the TV labels each one ("Ages 4–6 · Animals"); drawing gives each drawer words for their own
band (`DrawingGame.Settings.wordsByAge`). The setup screen drops the difficulty switch. Kids
content: 152 questions (59 / 55 / 38 by band) and 151 words (62 / 46 / 43).

## 3d. Trivia read aloud (added Dec 1, 2026)

- Setup screen choice "Read aloud: on/off" for both trivia games. On by default in the Kids crowd,
  off otherwise (remembered separately per crowd on the TV).
- The TV speaks the question, then "Is it A, B, C, or D?" by name (letters sound like words), and
  "It's …!" at the reveal. Apple's built-in voices via `AVSpeechSynthesizer`
  (`RuckusRoomTV/Audio/Narrator.swift`); apps can't use Siri's own voice.
- Fair timing: `TriviaGame.isReading` holds the answer clock. Phones show "Listen…" and take no
  input; answers open when the narrator finishes (`finishReading(now:)`) or a generous word-count
  estimate runs out, and speed scoring counts from then. Pausing pauses the speech.
- Voice (up to 6 installed English voices, best quality first, no novelty voices) and Style
  (Normal, Lively = a bit faster and higher, Slow and clear) are shown while read aloud is on, and
  play a preview line when changed. Lobby music is off during trivia, so nothing needs ducking.
- Later idea: recorded host lines for a more energetic announcer.

## 4. Milestones

Each milestone ends with the spec's rule: tested on real devices with at least 2 phones.

### M0: Connection spike (mostly built; needs hardware testing)
Built: everything in section 3, lobby screen, ping overlay, join flow with remembered name/color.

To do:
- [x] On the Mac: `make bootstrap`, `make build` (both apps) and `make test-core` (24 tests) pass on Xcode 26.0.1 with no code changes (Nov 29, 2026).
- [x] Bundle IDs `com.bobby.ruckusroom` (TV) and `com.bobby.ruckusroom.controller` (iPhone), team R86HM48T2Z, set in `Config/Shared.xcconfig`.
- [ ] First TestFlight round onto your iPhone and Apple TV (archive + upload from the Mac, or Xcode Cloud); confirm join + ping.
- [ ] Real devices: run the 8 scenarios in `docs/M0_RESULTS.md` (same Wi-Fi, no shared Wi-Fi, Apple TV on Ethernet, lock/unlock rejoin, 2+ phones).
- [x] Ping overlay shows now / p50 / p95 / max over 60 s and the connection path (peer-to-peer vs via network), with a 10×/s "fast ping" switch (build 2).
- [x] **Decided (Nov 29, 2026):** peer-to-peer local play stays primary. Under 10 ms round trip with steady traffic, with and without the phone on Wi-Fi, Apple TV on Ethernet. 10×/s ping is now the default to keep phones awake. Build 3 (Nov 29): rejoin after leaving the app and 2 phones confirmed, Buzz under 5 ms. Remaining M0 check: 5 min idle.

Exit: phone discovers TV, connects, shows live ping; results recorded.

### M1: Lobby + Trivia (built for build 4; needs real-device testing)
- [x] `PartyGame` protocol + `GameContext` (send layouts/haptics, scores, sounds; timing via `tick(now:)` and a pausable `GameClock`; `SeededGenerator`). These live in `RuckusCore/Games/` rather than the TV app so `make test-core` can test them; `RoomDirector` in the TV app implements `GameContext`.
- [x] Game picker on TV (Siri Remote) and "Start" button for the leader (VIP) on their phone (`buttons` layout).
- [x] Ready states, score display, results screen (leader gets Play again / Back to games).
- [x] Trivia: loads `Content/trivia/*.json`, shuffles answers, timer, faster correct answers score 500–1000 (press time via `HostSession.hostTime(of:from:)`), reveal + standings. Drawn with SwiftUI rather than SpriteKit: it's text and tiles, and SwiftUI animates them fine. SpriteKit starts with M3.
- [x] **Buzzer Trivia:** first press wins, judged by offset-corrected press time with a 150 ms collection window (never by arrival or sound); wrong answer −250 and locked out, others can buzz again.
- [x] **Pause:** Play/Pause on the remote; Menu opens the pause menu (Resume / Skip question / End game / ping). A player who drops mid-question auto-pauses with "Waiting for X… (Skip X)"; skipped players sit out until they reconnect. The ping overlay toggle moved to the lobby and pause menu.
- [x] **Leader handoff:** the leader's phone has a crown menu to make someone else leader (`setLeader` message, checked on the TV). When the leader's held spot expires, the role moves on and isn't returned.
- [x] **Bot players:** `CompositeHostTransport` merges `LocalHostTransport` with a `LoopbackHub`; "Add bot" in the lobby and setup screens.
- [x] Persist rejoin token in `UserDefaults` (so a full app relaunch also rejoins), keyed by host name.
- [x] Haptic on correct/wrong. Synthesized sounds on the TV (per-color buzz, lock-in, correct, wrong, time up, game over).
- [x] Build 4 on devices (Nov 30): most checks passed. Fixed for build 5: a locked phone wasn't noticed (TV now drops a phone after 3 s of silence), the remote couldn't move in the pause menu, the leader couldn't run things from their phone, and the sounds were too retro.
- [ ] Build 5 on devices: re-run checks 3, 4, 8, 9, 10, 14, 15 in `docs/M1_RESULTS.md`.
- [x] Topics and difficulty: History and National Parks packs (40 questions each, easy/medium/hard), topic + difficulty pickers on the TV setup screen and the leader's phone. More topics (movies, sports…) are just new files in `Content/trivia/`.

Exit: 3+ people play a full Trivia round on real devices; a phone locked mid-question rejoins with its score.

### M2: Drawing game (built for build 6; needs real-device testing)
- [x] `drawCanvas` layout: square SwiftUI `Canvas` + drag gesture on the phone, normalized points, batched every ~30 ms as `strokes` input. Palette, three pen sizes, Undo and Clear (sent as `button` inputs, so no protocol change). New optional fields: `actions` (buttons under the pad) and `strokes` (the drawing so far, so a phone back from a pause or rejoin picks up where it left off).
- [x] TV renders strokes live with a SwiftUI `Canvas` (`StrokeRenderer` in RuckusCore, shared with the phone so both show the same picture, smoothed with quad curves). SpriteKit wasn't needed.
- [x] `textInput` layout for guesses, with optional `hint` (the word's blanks) and `feedback` ("So close!"). The field stays up between guesses; a new layout id clears it.
- [x] `DrawingGame` in `RuckusCore/Games/Drawing/`: drawer picks 1 of 3 words (15 s, else the first), 80 s to draw, letters revealed at 50% and 75%, turn rotates through everyone 1–3 times. Guess matching (`GuessMatcher`) ignores case/accents/spaces/punctuation, accepts one typo for words of 5+ letters, and flags near misses as "close". Right guesses score 1000→400 by press time (offset-corrected); the drawer gets 200 per player who gets it. A dropped drawer pauses the game (Skip ends their turn); dropped guessers don't hold anyone up.
- [x] Word packs in `Content/words/` with topics and difficulty like trivia (Everyday Things, Animals, Food, Places and Nature, Actions and Ideas; 290 words). Setup screen and leader's phone pick words topic, difficulty, and rounds. Recently drawn words are avoided across launches.
- [x] `RoomDirector` now runs any `PausableGame` (pause menu, results, leader controls shared by trivia and drawing). Bots pick words, scribble, and guess (wrongly, mostly).
- [ ] Build 6 on devices: run `docs/M2_RESULTS.md`.

Exit: drawing appears on TV with no visible lag on peer-to-peer.

### M2b: Party games, wave 1
- [x] Content rating switch: done as the Family / After Dark / Kids crowd switch in the lobby (section 3c). Prompt packs for the new games need `rating` too.
- [x] Prompt packs in `Content/prompts/` (one folder for all three games; each pack names its `game`), each with family and After Dark packs (about 410 prompts). After Dark mixes in a family prompt every third turn. After Dark may be spicy or crude but never about infidelity (see section 1a). Recently played prompts are avoided across launches.
- [x] Voting uses the existing `buttons` layout (option ids start with `answer-` so bots vote), so the iPhone app and the browser controller needed no changes. A separate `vote` kind can still come with M5 if it needs something `buttons` can't do.
- [x] **Face Off** (`FaceOffGame`): players paired in a circle; with an odd count one player answers two prompts (rotates between rounds). 75 s to answer, then each pair's answers go up side by side as A/B (orange/teal, same on the phones), everyone else votes (20 s). 100 per vote, +250 for a clean sweep (2+ voters), last round doubles. A missing answer can't get votes and the other wins the pair; a pair with no answers is skipped. Setup: 1–3 rounds (default 2).
- [x] **Same Brain** (`SameBrainGame`): everyone answers (30 s), `AnswerGrouper` groups matches (case, spacing, "a/the", plurals, one typo in 5+ letters), 100 per other player who matched you, +100 for the one biggest group. Setup: 5/8/12 prompts (default 8).
- [x] **Who's Most Likely** (`MostLikelyGame`): secret vote for any player, yourself included (20 s), TV reveals bars and crowns the pick; 100 for voting with the most-voted player (ties all count), nothing for being picked. Setup: 5/10/15 prompts (default 10).
- [x] Raise the room to 12 players: shipped in build 13.
- [x] Bots answer (random words) and vote, so 6–12 player games can be tested alone.
- [ ] Not yet: Kids crowd versions (the three games are Family and After Dark only for now), read-aloud of prompts.

Exit: a full round of each game with 3+ phones, in both content modes.

### M3: Fast minigames
- [ ] UDP fast channel: host opens a UDP `NWListener` and sends its port in `welcome` (simpler than a second Bonjour service); phone sends `motion` at 30–60 Hz, latest-value-wins by `seq`. Binary encoding only if JSON shows up in profiling.
- [ ] `bigButton` + `tilt` layouts, Core Motion on the phone, haptics.
- [ ] Seven minigames (section 1a): Tap Frenzy, Marble Run, Dead Stop, Echo, Hair Trigger, Hot Potato, Head Count. Start with the first four; each is also a Party Board minigame.
- [ ] Judge reaction games with offset-corrected timestamps (already unit-tested in `ClockSyncTests`).

Exit: minigames feel instant on the target devices; reaction winner is correct with a deliberately slow phone.

### M4: Board mode
- [ ] Board scene (SpriteKit), dice roll from phone, spaces with events, coins/stars, random minigame after each round, winner screen.
- [ ] Board layouts as JSON in `Content/boards/`.

### M5: Party games, wave 3 + murder mystery
- [ ] **Charades** (`secretCard` for the actor, "Got it" picks the guesser) and **Wolves & Villagers** (`secretCard` + night-action `vote` + day `vote`, TV narrates). Both reuse the murder-mystery layouts.
- [x] **Bluff Stuff** (`BluffGame`, Trivia & Words row): weird-but-true question with a blank; everyone writes a fake (typing the real answer is refused), then picks the truth from the shuffled fakes (not their own). 200 for the truth, 100 per player your fake fools; matching fakes merge and share. Packs in `Content/bluff/` (true facts only: check them). Setup: 5/7/10 questions.
- [x] **Scribble Chain** (`ScribbleChainGame`, Draw & Act row): every player starts a chain with a word from the drawing packs; steps alternate draw (60 s, Done button) and guess (30 s), seats shift by one per step, one step per player up to 6 so nobody sees their own chain twice. Guessers find their name under a drawing on the TV (no new phone layout). 100 to guesser and artist for each right guess. Then the TV plays each chain back link by link.
- [x] **Odd One Out** (`OddOneOutGame`, Secret Roles row): secret place on every phone but one; the TV names who asks first and lists 16 possible places. "Ready to vote" when everyone's ready (or the timer), vote (not yourself), a unique top vote on the odd one out gets them one last guess. Everyone else 200 for a catch or a wrong early guess; the odd one out 300 for escaping (ties escape) or naming the place (any time, one try). Places in `Content/places/`. Setup: 2/3/5 rounds, 2–5 minutes of questions. Phones use `buttons` (no `secretCard` yet, since the iPhone app doesn't render it).
- [ ] `secretCard` + `vote` layouts, scenario JSON schema (roles, clues per round, solution), discussion timer, final accusation and reveal.

### M5b: Classic games (public domain)
- [ ] Shared pieces: dice roller on the TV (rolls decided by the host's seeded RNG), a `hand` layout (cards or domino tiles on the phone, tap to play, playable ones highlighted), a host-side card deck/shuffler, and an end-of-round score sheet with a target score the players pick.
- [ ] Farkle, Pass the Chips, Bingo, Crazy Eights, Dominoes.
- [x] Pachisi (built early for the Dec 11 trip; its own board view, not the M4 board scene). Rules are
      tuned for a 7-year-old: Roll! is the phone's big button, piece buttons say "Piece 1/2…" to match
      the numbers on the TV, the TV moves when there's only one choice, no exact roll needed to get
      home, a 6 rolls again (max 3 in a row), star and start squares are safe. Setup: 1–4 pieces each
      (default 2, about 15 minutes), Teams off/auto/2/3/4 (teammates take turns rolling; a teammate
      takes over if the roller's phone drops), come out on 1 or 6 / 6 / any roll. The TV rolls for
      skipped players. Uses only the `bigButton` and `buttons` layouts, so the iPhone app and the
      browser controller need no changes.
      After build 10 (user: "more exciting"): a KNOCKOUT moment (crash + slide-whistle sound, board
      shake, banner, the piece spins as it flies home), eight "?" surprise squares (roll again,
      zoom ahead 3, swap places with someone ahead; setup switch, on by default), a bouncy
      board-game music loop (`BoardGameMusic`, follows the Music switch) and a dice-rattle sound.
      Preview the sounds with `tools/audio/pachisi_sounds.py`.
- [ ] Rules: use traditional, public-domain games only, under generic names with our own art. Never use brand names (e.g. LCR, Parcheesi, Uno, Yahtzee). No poker or other simulated gambling (it would raise the whole app to 17+).

### M6: Remote play (after App Store launch, as the first big free update)
Decided Nov 30, 2026: launch without remote play, then ship it as a free update (a selling
point and a second launch moment; Apple likes featuring SharePlay). The local browser
controller shipped early (section 3a), so the relay serves the same page remotely.
- [ ] **SharePlay** (GroupActivities): start Ruckus Room from a FaceTime call on Apple TV;
      remote households join from their own Apple TV, iPhone or iPad. A `SharePlayTransport`
      conforming to `GameTransport`; each household's screen mirrors the host's TV view.
      Apple-only, and free to run (Apple's servers).
- [ ] **Relay** for remote Android/browser players: `relay/` Cloudflare Worker + one Durable
      Object per room, 4-letter codes, forwards envelopes only. `RelayTransport`
      (URLSessionWebSocketTask) on the TV; the existing `controller.html` connects to the relay.
- [ ] "Join with code" in the iOS app and on the web page.
- [ ] Remote players are a beat behind: per-game handicap or "remote-friendly" tag (drawing,
      voting and trivia fine; buzzer games need allowance).
- [ ] **No subscription.** Relay cost is est. ~$5 / $90 / $900 a month at 1k / 20k / 200k
      online parties (about half a cent per party; research/costs-and-features.md, Nov 29), so the
      one-time price covers it. If usage spikes, cap remote party length rather than add
      in-app purchases (keeps the Apple Arcade door open). Re-check prices before building.

## 5. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| **Peer-to-peer Wi-Fi (AWDL) on Apple TV is unreliable or unsupported for third-party Bonjour.** This is the spec's priority #2 and is unverified. | High | M0 tests it first on real hardware. Fallback per spec: same-Wi-Fi local mode, and pull the relay earlier. |
| AWDL latency spikes (radio channel hopping can add tens of ms periodically). | Medium for M3 | Record p95/max, not just average, in M0. Timestamp-based judging keeps results fair even when feel suffers. |
| Apple TV on **Ethernet** may have Wi-Fi radio idle, affecting peer-to-peer. | Medium | Scenario 5 in `M0_RESULTS.md`. |
| Simulators can't test peer-to-peer. | Medium | Real-device test is a required step of every milestone. |
| Local Network permission denied on the phone (or tvOS). | Medium | `HostBrowser.problem` shows how to fix it; `NSLocalNetworkUsageDescription` and `NSBonjourServices` are in both Info.plists. |
| 6–8 phones on one peer-to-peer host. | Medium | Test in M1 with real phones; bots cover logic but not radio load. |
| Your devices run iOS/tvOS 27.2.1; Xcode on Sequoia (max 26.x) can't install to them directly. | High for M0 | Archive locally and upload to TestFlight (free), or Xcode Cloud manual TestFlight workflows (section 2a). |
| Code was scaffolded without compiling. | Low | Small, conventional APIs; unit tests cover the logic. First Mac session: fix and `make test-core`. |
| Swift 6 strict concurrency friction with Network.framework callbacks. | Low | Queue-confined classes and `@preconcurrency import Network` already in place. |
| tvOS archive/TestFlight needs a layered **App Icon & Top Shelf Image** brand asset. | Blocks TestFlight for TV (not local runs) | Done: placeholder iOS icon and tvOS brand asset (layered icon + Top Shelf) are included. |
| Getting builds onto several friends' phones without TestFlight. | Low | Run from Xcode onto each phone (needs it nearby once; your membership allows up to 100 registered iPhones). Switch on TestFlight when that gets tedious. |
| Trademarks (spec forbids certain names/art). | Medium | Rule in `CLAUDE.md` and `Content/README.md`; all starter content is original. |

## 6. Testing strategy
- **Unit (on your Mac before each commit):** envelope round-trips for every message type, wire shape, version rejection, framing edge cases (byte-by-byte, merged, oversized), clock offset and fairness, layout round-trips for all 8 kinds, join/VIP/leave/reconnect over loopback.
- **Local, fast:** `make test-core` runs the package tests on macOS in seconds.
- **Compile check:** `make build` builds both apps for generic devices, no signing, no simulator.
- **No simulators** on your Mac. The loopback session tests in `RuckusCore` stand in for an end-to-end check of join/lobby/reconnect logic.
- **Bots (M1):** fake players to test 6–8 player games alone.
- **Real devices (via TestFlight):** the only way to run the apps; required before calling any milestone done. Batch changes so each TestFlight round counts.

## 7. Your first hour on the Mac
1. Put this folder in a new GitHub repo (or let Claude push it once the repo exists).
2. Check `xcodebuild -version` and `sw_vers`, and the iOS/tvOS versions on your devices; compare with section 2a and tell Claude.
3. `make bootstrap` (uses XcodeGen from your PATH or ~/Developer/tools/xcodegen; installs it with Homebrew only if neither exists).
4. Edit `Config/Shared.xcconfig`: `BUNDLE_ID_PREFIX` and `DEVELOPMENT_TEAM`. Run `make project` again.
5. `make build`, then `make test-core`; fix anything the compiler flags (or send Claude the errors).
6. Commit `RuckusRoom.xcodeproj` with everything else and push.
7. Archive both apps and upload to TestFlight (section 2a, option 1; placeholder TV icons are already in). App Store Connect needs an app record for each bundle ID; create them there first, or let Xcode create them during Distribute if it offers. Xcode Cloud is the alternative (`docs/XCODE_CLOUD.md`).
8. Install both TestFlight builds on your iPhone and Apple TV, then fill in `docs/M0_RESULTS.md`.

## 8. Open questions
- How many test phones you can gather for M0/M1, and whether that's few enough to install from Xcode directly or worth turning on TestFlight.
- Which Apple TV model and whether it's on Ethernet.
