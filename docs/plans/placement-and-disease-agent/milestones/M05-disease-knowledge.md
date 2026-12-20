# M05. Disease pack reader and retrieval

**Package:** `croptimum_knowledge` · **Depends on:** M03, M04

## Goal

Implement the `DiseaseKnowledge` port (M03) over the SQLite pack built in M04: open and verify the pack, resolve disease names, map classifier labels, and return passages and distinctions with provenance.

## Read first

- [knowledge README](../../../../packages/croptimum_knowledge/README.md)
- [components.md](../../../architecture/components.md), "Knowledge pack and evidence lifecycle", items 3–6
- M03 (port definition) and M04 (schema)
- README decision D22

## Step 1: verify the SQLite library (stop if it fails)

Add the `sqlite3` package. Before writing the reader, add a small test that opens an in-memory database and creates an FTS5 table. Run it with `dart test` on the development machine. If FTS5 is unavailable or the native library can't be found, **stop and report** with the error; don't switch libraries without asking. Android availability is checked in M16.

## Files

Under `packages/croptimum_knowledge/lib/src/disease/`:

| File | Contents |
|---|---|
| `disease_pack.dart` | `DiseasePack.open(String packPath, String manifestPath)`: verifies and opens read-only |
| `sqlite_disease_knowledge.dart` | `SqliteDiseaseKnowledge implements DiseaseKnowledge` |
| `text_normalizer.dart` | NFC, lowercase, trim, collapse whitespace (must match M04 rule 2) |
| `fts_query.dart` | Builds safe FTS5 MATCH strings from user text |

Dependencies: `croptimum_contracts`, `sqlite3`, and a small package for NFC if the SDK has none (check `unorm_dart`; ask before adding anything else).

## Behaviour

**Opening**
- Read `manifest.json`; check `packId == "croptimum.disease"`, `schemaVersion == 1`; check the pack file's SHA-256 and size against the manifest. Any mismatch throws `PortException(corrupt)`.
- Open with read-only mode; check `PRAGMA user_version = 1` and that the FTS tables exist.
- Hash checking can be slow on large packs; it runs once at open, off the UI isolate (the app's concern).

**`resolve(topic, crop)`**
1. Normalise. Empty or longer than 256 characters → `NotFound`.
2. Exact match on `subject_alias.alias_norm` for subjects of that crop. One subject → `Resolved`; several → `Ambiguous`.
3. Otherwise query `alias_fts` with the normalised tokens joined by AND (each token double-quoted, embedded quotes doubled), restricted to the crop's subjects, ordered by `bm25`, limit 5.
4. Exactly one distinct subject among the results → `Resolved`. Two or more → `Ambiguous` with them in rank order. None → `NotFound`. (No score thresholds: BM25 is not a confidence.)
5. Never interpolate user text into SQL; use parameters for all values.

**`subjectForVisualLabel(label)`**: exact match on `subject.visual_label`.

**`passages(...)`**: `WHERE subject_id = ? AND crop = ? AND section IN (...)`, ordered by the order of the requested `sections` list, then `ordinal`, then `passage_id`; `LIMIT ?`. Join `source` for provenance. An empty `sections` list throws `PortException(invalid_argument)`.

**`distinction(a, b)`**: look up `(a, b)`, then `(b, a)`.

**`packInfo()`**: from `pack_info`.

Wrap every `SqliteException` as `PortException(unavailable)` (or `corrupt` for integrity problems) with the original message.

## Tests

Build a tiny pack in a temp directory in `setUp`, using `knowledge_packs/schema/disease_pack_v1.sql` and hand-written rows (synthetic text), plus a matching manifest.

- Opening: valid pack; wrong hash; wrong schema version; missing FTS table; missing file.
- `resolve`: exact alias; display name; case and spacing differences; FTS partial match; ambiguous alias shared by two subjects; other crop's disease not returned; empty and overlong topic; text containing quotes, `*`, `NEAR`, `-` (no SQL or FTS syntax errors).
- `subjectForVisualLabel`: mapped, unmapped.
- `passages`: section order respected; limit; no `chemical_control` reachable; source fields populated.
- `distinction`: both orders; none.

## Acceptance criteria

- `croptimum_knowledge` imports only `croptimum_contracts` from the project.
- README updated: disease pack reader implemented; signing, pack updates and other domains planned.

## Reviewer notes

- All SQL parameterised; FTS query builder escapes tokens.
- Normalisation matches the Python build exactly (test the same strings in both if practical).

## Commits

- `feat(knowledge): read and verify the disease knowledge pack`
- `feat(knowledge): resolve disease names and retrieve guidance passages`

## Notes from implementation (14 December 2026)

Settled with the plan owner:

- **Hashing:** the package depends on `crypto` for SHA-256.
- **SQLite library:** `sqlite3` 3.9.3 passed the FTS5 check on Windows. Its build hook downloads a prebuilt library from the package's GitHub releases, checked against a hash pinned in the package.
- **Lock file:** the new dependencies are in the root `pubspec.lock`.

Where the spec left something open:

- **Limit of 5:** it counts different subjects, not full-text rows. A subject has one row per alias, so cutting the rows could hide another match and give `Resolved` instead of `Ambiguous`. More than five exact matches are cut the same way.
- **Punctuation:** a word with no letter or digit is left out of the MATCH string, because a quoted `"-"` or `"*"` matches nothing and would fail the whole query.
- **Passage limit:** below 1 is `invalid_argument`, like empty `sections`. SQLite reads a negative limit as no limit.
- **Manifest:** decoded in `pack_manifest.dart`. Unknown fields are rejected at the top level and in `files`; the contents of `coverage` and `inputs` are not read. The pack file must appear in `files` exactly once, under its own name.
- **Errors:** a missing pack or manifest is `unavailable`. Messages leave out file paths and bound values, which can hold the user's name or text.

Limits:

- Names match whole words only; there is no prefix or spelling tolerance.
- Dart and Python lowercase a few non-Latin characters differently, for example a final Greek sigma.
- `passage_fts` is checked for but not searched.

Checked against the built pack (`0.1.0`): it opens, all 15 visual labels map, all 81 passages are reachable, and `blight` is ambiguous for tomato.

### For M06

- `croptimum_agents` can't import this package, so M06 tests with a fake. The fake should behave as the real reader does in the two points below.
- Every word of a topic must be in one alias, so `late blight disease` is `NotFound`.
- The passage limit is over all the requested sections together, so an early section can use all of it.

### For M09

- `distinction(a, b)` returns the text stored for `(a, b)` when there is one, so pass the top candidate first. The 19 rows cover 12 pairs, 7 of them in both directions. For the other 5, `subjectA` may be the second candidate.

## Review fixes (14 December 2026)

Where these differ from the notes above, these apply.

- **Tables:** opening checks all eight (`pack_info`, `source`, `subject`, `subject_alias`, `distinction`, `passage`, `passage_fts`, `alias_fts`). A missing one is `corrupt`.
- **Manifest against pack:** `packVersion`, `kbVersion` and `reviewStatus` are now required in the manifest and must equal the values in `pack_info`. The schema version in `pack_info` must be 1. A mismatch is `corrupt`.
- **Queries:** the package's exports give `open`, `info` and `close` on `DiseasePack`, and no way to run SQL. `pack_database.dart` is not exported, and the adapter is a part of the pack's library.
- **Name limit:** 256 Unicode code points, not UTF-16 units.
- **Bad values:** `stored_row.dart` checks each stored value and reports a bad one as `corrupt`. An `ArgumentError` or `TypeError` from anywhere else now passes through, so a bug is not reported as a corrupt pack. A SQLite library that can't be loaded is still `unavailable`.

### For pack updates (planned)

The pack is hashed and then opened by path, so a file replaced between the two, or under an open pack, is not verified. An update must install each version under a new file name and never replace an open pack file.

The reader also requires the manifest's `files` entry to carry the pack's file name, and the build tool always writes `disease_pack.sqlite`. So the versioned name has to come from the build tool: a signed manifest can't be edited on the phone.
