# Content

Game content lives here as JSON, separate from code. The whole folder is copied into
the tvOS app bundle (as `Content/`), so adding a file needs no project change.

Rules:
- Write everything yourself or use content you have the rights to. No trademarked game
  names, characters, or copied question sets.
- Keep one pack per file. `id` must be unique across packs of the same type.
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

## words/*.json (Milestone 2)
```json
{ "id": "starter", "title": "Starter Words", "words": [ { "word": "lighthouse", "difficulty": 1 } ] }
```
`difficulty` 1 (easy) to 3 (hard).

## mysteries/*.json (Milestone 5)
Schema to be designed in M5. Each scenario will define roles, clues per round, and the solution.
