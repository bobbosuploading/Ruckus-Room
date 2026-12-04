# Narrator voices (trivia read-aloud)

The TV reads trivia with Apple's on-device voices (`AVSpeechSynthesizer`, see
`RuckusRoomTV/Audio/Narrator.swift`). It's free and works offline. Apps can't use Siri's own voice.

## Why it can sound robotic

Every Apple TV ships with small "default quality" voices. The natural-sounding ones are the
**Enhanced** and **Premium** downloads (hundreds of MB each), and apps only see them once the
owner has downloaded them in Settings. The narrator always picks the best one installed and labels
it in the Voice choice, e.g. "Ava (US, Premium)".

## Downloading a better voice on Apple TV

1. Open **Settings** on the Apple TV.
2. Go to **Accessibility > VoiceOver > Voice**.
3. Pick an English category, highlight a voice and press **Play/Pause** to preview it.
4. Select a voice marked **Enhanced** or **Premium** to download it (Ava, Zoe, Evan and Nathan
   are good picks). VoiceOver itself can stay **off**.
5. Force-quit and reopen Ruckus Room (voices are listed when the app starts), then pick the
   voice under **Voice** on trivia's setup screen.

Choosing a voice there also changes VoiceOver's voice, which only matters if VoiceOver is on.
If no better voice is installed, trivia's setup screen shows these steps as a tip.

## What the code does

- Ranks voices Premium > Enhanced > default, then the TV's accent, then a short list of the most
  natural names. Drops novelty voices, Personal Voice and the old Eloquence voices (Eddy, Flo,
  Grandpa…).
- Speaks the question and the answer list as two utterances with a short beat between them.
- Keeps rate near Apple's default and pitch near 1.0 (pitch above ~1.1 is what sounds synthetic).

## Not used

- **Paid cloud text-to-speech**: ruled out on cost.
- **Personal Voice**: it's the owner's own cloned voice, made on iPhone/iPad/Mac, and not a
  good fit for a game host.
- **Pre-recorded lines**: possible later for fixed lines ("Time's up!", "Let's play trivia!") if
  the on-device voices still aren't enough. Questions would still use the synthesizer.
