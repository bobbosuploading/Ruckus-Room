# Content

Game content lives here as JSON, separate from code. The whole folder is copied into
the tvOS app bundle (as `Content/`), so adding a file needs no project change.

Rules:
- Write everything yourself or use content you have the rights to. No trademarked game
  names, characters, or copied question sets.
- Keep one pack per file. `id` must be unique across packs of the same type.
- Every pack has a `rating` for the TV's crowd switch (`docs/PLAN.md` 3c): `"kids"`,
  `"family"` (the default when missing) or `"afterDark"`. Family plays family packs (and the
  Kids topic when picked), After Dark adds the After Dark packs, Kids plays kids packs only.
  After Dark can be spicy, crude, or raunchy, but never about infidelity (cheating, exes, who'd
  hook up with whom in the room): groups are often married couples. No drinking rules.
- In kids packs, `difficulty` means age: 1 is 4–6, 2 is 7–9, 3 is 10–12. The Kids crowd
  matches questions and drawing words to each player's age band, so keep all three stocked.
- `ci_scripts/ci_pre_xcodebuild.sh` checks that every file here is valid JSON.

## trivia/*.json
```json
{
  "id": "starter",
  "title": "Starter Pack",
  "topic": "General Knowledge",
  "questions": [
    { "id": "q1", "prompt": "…", "answers": ["A", "B", "C", "D"], "correct": 0, "category": "Science", "difficulty": 1 }
  ]
}
```
`correct` is the index into `answers`. 2–6 answers. The host shuffles answer order.
`topic` (optional, defaults to `title`) is what players pick on the TV; packs with the same
topic are pooled, so "History 2" can join "History 1". `difficulty` (optional) is 1 easy,
2 medium, 3 hard; missing means easy. A game prefers the chosen difficulty and fills from
the nearest one when a topic runs short. `make test-core` validates every pack.
`"inMix": false` (optional, trivia and words) keeps a pack out of "Mix of everything": it's
only played when its topic is picked. The Kids packs use it so grown-up games stay grown-up.

## words/*.json (drawing game)
```json
{
  "id": "animals-1",
  "title": "Animals",
  "topic": "Animals",
  "words": [
    { "word": "jellyfish", "difficulty": 2 },
    { "word": "donut", "difficulty": 1, "alternates": ["doughnut"] }
  ]
}
```
`topic` works like trivia's (packs with the same topic are pooled; defaults to `title`).
`difficulty` 1 (easy, simple objects) to 3 (hard, scenes and ideas); missing means easy.
`alternates` (optional) are other spellings that also count as right. Guesses ignore case,
accents, spaces and punctuation, and one typo is forgiven in words of 5+ letters, so there's
no need to list those. Pick things you can draw without writing letters. `make test-core`
validates every pack (no duplicates, 30 characters max).

## prompts/*.json (Face Off, Same Brain, Who's Most Likely)
```json
{
  "id": "faceoff-family-1",
  "title": "Face Off",
  "game": "faceOff",
  "rating": "family",
  "prompts": ["The worst thing to hear from your dentist", "…"]
}
```
`game` is `faceOff` (a funny fill-in prompt two players answer), `sameBrain` ("Name a
breakfast food": everyone tries to say what most people will say) or `mostLikely` (a whole
"Who's most likely to …?" question; players vote for each other). Prompts are plain strings,
140 characters max, no duplicates in a pack. After Dark games mix in a family prompt every
third turn. Who's Most Likely prompts are about the people in the room, so keep After Dark ones
about the players themselves, never about other partners. `make test-core` validates every pack.

## bluff/*.json (Bluff Stuff)
```json
{ "id": "bluff-family-1", "title": "Bluff Stuff", "rating": "family",
  "questions": [ { "prompt": "A group of crows is called a ____.", "answer": "murder", "alternates": ["a murder"] } ] }
```
Every question must be TRUE (players are told so) and a bit obscure, with `____` where the
answer goes. `answer` reads in the blank, 40 characters max. `alternates` are other ways of
writing the truth: a player who types one is told to write a fake instead.

## places/*.json (Odd One Out)
```json
{ "id": "places-family-1", "title": "Places", "rating": "family", "places": ["Beach", "Hospital"] }
```
Places everyone can picture and ask questions about, 28 characters max. After Dark games use a
spicy place two rounds in three, and list places from both packs.

Scribble Chain uses the drawing game's word packs.

## mysteries/*.json (Milestone 5)
Schema to be designed in M5. Each scenario will define roles, clues per round, and the solution.
