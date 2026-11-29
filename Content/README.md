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
  "questions": [
    { "id": "q1", "prompt": "…", "answers": ["A", "B", "C", "D"], "correct": 0, "category": "Science" }
  ]
}
```
`correct` is the index into `answers`. 2–6 answers. The host shuffles answer order.

## words/*.json (Milestone 2)
```json
{ "id": "starter", "title": "Starter Words", "words": [ { "word": "lighthouse", "difficulty": 1 } ] }
```
`difficulty` 1 (easy) to 3 (hard).

## mysteries/*.json (Milestone 5)
Schema to be designed in M5. Each scenario will define roles, clues per round, and the solution.
