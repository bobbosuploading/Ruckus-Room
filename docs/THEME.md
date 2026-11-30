# Look and feel: "Neon Party"

Chosen on 2026-11-30 from three mockups (Neon Party, Candy Pop, Game Show). Deep purple night
background, glowing hot pink / cyan / lemon accents, light confetti around the edges, heavy SF Pro
Rounded type, and an "R!" noise-burst icon.

## Using it in a new minigame

Everything lives in `RuckusCore/Sources/RuckusCore/Theme/` so the TV and phones share it.

| Need | Use |
| --- | --- |
| Colors | `RuckusTheme.current` (`ink`, `inkSecondary`, `accent`, `accent2`, `highlight`, `success`, `danger`, `card`, `answers`, `games`, `confetti`) |
| Player colors | `player.color.color` (already themed) |
| Type | `Font.ruckus(size, weight:)` |
| Big title | `RuckusTitle("Text", size: 120)` |
| Background | `ThemeBackground()` (the TV's `RoomView` and the phone's `RootView` already add it) |
| Panels and cards | `.ruckusCard(highlighted:)` |
| Colored buttons/tiles | `.ruckusTile(color, highlighted:)` |
| Labels | `RuckusPill("Text")` |
| Avatars | `PlayerAvatar(player:size:glowing:)` |
| Timers | `ThemedTimerBar`, `ThemedTimerRing` |
| Motion | `.popIn(delay:)`, `.pulse()`, `.shake(on:)`, `ConfettiBurst(trigger:)` |
| TV buttons | `.buttonStyle(.themedPill)`, `.buttonStyle(.themedCard)` (in `RoomView.swift`) |
| Phone buttons | `SquishButtonStyle`, `ThemedChoiceLabel` (in `ControllerLayoutView.swift`) |

Don't pick new colors in game code; add a token to `RuckusTheme` if something is missing.
All motion respects Reduce Motion.

## Switching looks

`RuckusTheme.current` is one line in `RuckusTheme.swift`. The other two mocked looks are kept as
presets (`.candyPop`, `.gameShow`); the icons are only drawn for Neon Party.

## Icons

- Apple TV: `App Icon & Top Shelf Image.brandassets`, three layers (back: purple rays, middle:
  pink burst, front: "R!" and confetti dots) so it tilts with parallax, plus Top Shelf and Top
  Shelf Wide.
- iPhone: `AppIcon.appiconset/AppIcon-1024.png`.
- Regenerate with `tools/art/` (see its README).
