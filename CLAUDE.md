# CLAUDE.md

Guidance for Claude (and humans) working in this repo. Read `SPEC.md` for what we're building
and `docs/PLAN.md` for milestones and decisions.

## Project
Ruckus Room: party games on Apple TV (tvOS host) with iPhones as controllers (iOS app).
Shared logic lives in the `RuckusCore` Swift package. Swift 6 language mode, iOS/tvOS 17+ (lowered from the spec's 18 because the user's Mac may not run the latest Xcode; see docs/PLAN.md section 2a before using newer APIs or raising targets).

## Hard rules
- **Never use "Pictionary", "Mario Party", or any Nintendo/Hasbro names or art** in code,
  comments, assets, content, or store metadata. Describe genres generically ("drawing game",
  "party-board minigames").
- **The TV is the authority.** Scores, timers, turn order, randomness, who-was-first: all decided
  in the host. Phones only send input and render what they're told.
- **Game code talks to `GameTransport` / `HostSession`, never to sockets.**
- **Phones render `ControllerLayout`s generically.** Prefer adding a layout kind over adding
  game-specific screens to the controller app. Any new kind needs: model + Codable in
  `ControllerLayout.swift`, a round-trip test, a renderer in `ControllerLayoutView.swift`, and a
  renderer in the browser controller (`RuckusCore/Sources/RuckusCore/Web/controller.html`; see `docs/WEB_CONTROLLER.md`).
- **Protocol changes:** add fields as optionals to stay compatible. Bump
  `Envelope.protocolVersion` only for breaking changes. `hello`, `welcome`, and `kick` must never
  change shape. Every message type needs a case in `EnvelopeTests.sampleMessages`.
- **Content** (questions, words, scenarios) goes in `Content/` as JSON, never hard-coded.
- **Judge timing with `HostSession.hostTime(of:from:)`** (offset-corrected), not arrival order.

## Project file
- `project.yml` (XcodeGen) is the source of truth. Don't hand-edit `RuckusRoom.xcodeproj`.
- After adding/removing files or changing settings: `make project`, then commit `project.yml`
  **and** `RuckusRoom.xcodeproj`.
- Bundle ID prefix and team ID live in `Config/Shared.xcconfig`.

## Commands
- `make build`: compiles both apps for generic devices (no signing, no simulator).
- `make test-core`: runs RuckusCore tests on macOS.
- `make test-ios` / `make test-tvos`: simulator tests; the user's Mac can't run simulators, so don't ask them to.
- `make content-check`: validates `Content/**/*.json`.

## Environment notes
- Claude cloud sessions run Linux with no Xcode. RuckusCore (not the apps) can be built and
  tested there with Docker's Swift image, which matches Xcode 26's Swift 6.2:
  `sudo dockerd &` (if `docker info` shows no server), then
  `docker run --rm -v "$PWD":/src -w /src/RuckusCore swift:6.2-noble swift test`.
  Keep RuckusCore portable (e.g. no `ListFormatter`, which Linux Foundation lacks). The tvOS/iOS
  app code still can't be compiled there: say so when handing off, and ask the user to verify on
  their Mac with `make build` and `make test-core`.
- Peer-to-peer networking can only be tested on real devices, not simulators.

## Code style
- Swift 6 strict concurrency. UI-facing state: `@MainActor @Observable` classes.
  Network/IO: classes confined to a private serial `DispatchQueue`, marked `@unchecked Sendable`,
  with `@preconcurrency import Network`.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest.
- Keep transports dumb (bytes ↔ envelopes); put game/session logic in `Session/` or the TV app.
- Wrap Network.framework code in `#if canImport(Network)` so the rest of the package stays portable.

## Build, test, CI
The user's Mac runs macOS Sequoia 15.8 with Xcode 26.0.1 (26.x is the ceiling): editing, `make build`, and `make test-core` only.
No simulators, and it can't install on their iOS/tvOS 27.2.1 devices. Every run of the apps goes through
**TestFlight**: local archive + upload (free, preferred while App Store Connect accepts Xcode 26 builds) or
Xcode Cloud manual workflows (`docs/XCODE_CLOUD.md`). Don't use APIs newer than iOS/tvOS 26. Xcode Cloud hours share the free 25 compute hours/month
with another app: never add workflows, start conditions, or simulator destinations that increase
usage without asking, and get local checks green before suggesting a TestFlight round. Scripts in `ci_scripts/` must stay executable.
