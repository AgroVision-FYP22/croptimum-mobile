# M04. Disease knowledge pack build

**Location:** `knowledge_packs/` (Python) · **Depends on:** M00

## Goal

A reproducible tool that turns the cloud repo's disease ontology and knowledge chunks into a read-only SQLite pack with an FTS5 index and a manifest, excluding regulated pesticide content. The Dart reader in M05 consumes this pack.

## Read first

- [components.md](../../../architecture/components.md), "Knowledge pack and evidence lifecycle", items 1–4
- [knowledge_packs README](../../../../knowledge_packs/README.md)
- README decisions D18, D21, D22 and conflict C15
- Input files (read them before designing parsing):
  - `E:\product-agrovision\agentic-engine\src\agents\workers\disease_agent\data\ontology\diseases.yaml` (37 records; header comment explains fields)
  - `E:\product-agrovision\agentic-engine\src\agents\workers\disease_agent\data\knowledge\chunks.jsonl` (203 rows)

## Facts about the inputs

- Chunk fields: `chunk_id`, `disease_id`, `crop`, `section_type`, `parent_section_id`, `text`, `source_url`, `source_tier`, `content_hash`, `reviewed_by` (always null), `is_atomic`, `kb_version` (`2026-08-25-a`).
- Section types: `symptoms`, `cause`, `conditions`, `prevention`, `cultural_control`, `resistant_varieties`, `chemical_control` (29 each). **Exclude `chemical_control`** → 174 passages remain.
- Three source documents (one DOA HORDI page per crop); `content_hash` is per source page.
- Ontology fields used: `disease_id`, `crop`, `display_name`, `pathogen`, `pv_label`, `has_visual_class`, `doa_aliases`, `is_pest_not_disease`, `doa_knowledge_url`, `distinguishing_from` (map of other `disease_id` → text). Healthy records have ids ending `_HEALTHY`.
- Rights are unconfirmed (C15): **do not commit the input files or generated packs.**

## Files

```text
knowledge_packs/
  README.md                       # update: disease pack, how to build
  schema/disease_pack_v1.sql      # DDL, also used by M05's Dart tests
  sources/disease/sources.json    # committed metadata only (see below)
  tools/requirements.txt          # pyyaml, pinned; pytest, ruff for dev
  tools/build_disease_pack.py
  tools/tests/test_build_disease_pack.py
  tools/tests/fixtures/           # tiny hand-written ontology + chunks (synthetic text)
```

`sources/disease/sources.json` records, per source URL: `sourceId` (e.g. `doa-hordi-tomato`), `title`, `publisher` ("Department of Agriculture, Sri Lanka"), `url`, `snapshotDate` (`2026-08-25`, from `kb_version`), `reviewStatus` (`unreviewed`), `rightsStatus` (`unconfirmed`). Metadata only, no text.

## Schema (`schema/disease_pack_v1.sql`)

```sql
PRAGMA user_version = 1;
CREATE TABLE pack_info (key TEXT PRIMARY KEY, value TEXT NOT NULL);       -- packId, packVersion, kbVersion, reviewStatus, schemaVersion, createdAt
CREATE TABLE source (source_id TEXT PRIMARY KEY, title TEXT NOT NULL, publisher TEXT NOT NULL,
  url TEXT NOT NULL, version TEXT NOT NULL, sha256 TEXT NOT NULL, retrieved_at TEXT NOT NULL);
CREATE TABLE subject (subject_id TEXT PRIMARY KEY, crop TEXT NOT NULL, display_name TEXT NOT NULL,
  pathogen TEXT, visual_label TEXT UNIQUE, is_pest INTEGER NOT NULL, is_healthy INTEGER NOT NULL,
  has_visual_class INTEGER NOT NULL);
CREATE TABLE subject_alias (subject_id TEXT NOT NULL REFERENCES subject, alias_norm TEXT NOT NULL,
  PRIMARY KEY (subject_id, alias_norm));
CREATE TABLE distinction (subject_a TEXT NOT NULL REFERENCES subject, subject_b TEXT NOT NULL REFERENCES subject,
  text TEXT NOT NULL, source_id TEXT NOT NULL REFERENCES source, PRIMARY KEY (subject_a, subject_b));
CREATE TABLE passage (passage_id TEXT PRIMARY KEY, subject_id TEXT NOT NULL REFERENCES subject,
  crop TEXT NOT NULL, section TEXT NOT NULL, ordinal INTEGER NOT NULL, body TEXT NOT NULL,
  sha256 TEXT NOT NULL, source_id TEXT NOT NULL REFERENCES source);
CREATE VIRTUAL TABLE passage_fts USING fts5(title, aliases, body, content='',
  tokenize='unicode61 remove_diacritics 0');
CREATE VIRTUAL TABLE alias_fts USING fts5(alias_norm, subject_id UNINDEXED,
  tokenize='unicode61 remove_diacritics 0');
```

The session may adjust column details if the inputs require it, but must keep the table purposes and update M05's reader to match. Record changes at the end of this file.

## Build rules

1. Command: `python build_disease_pack.py --ontology <path> --chunks <path> --sources <sources.json> --out-dir <dir> --pack-version <semver> --created-at <RFC3339>`.
2. Normalise all text to Unicode NFC. `alias_norm`: NFC, lowercase, trimmed, internal whitespace collapsed. Include `display_name` and `disease_id` (lowercased, underscores → spaces) as aliases.
3. Validate and fail with a clear message on: unknown `disease_id` in a chunk; chunk crop ≠ ontology crop; duplicate `chunk_id`; empty text; unknown `section_type`; `source_url` missing from `sources.json`; duplicate `pv_label`; a `distinguishing_from` key that isn't a known `disease_id`.
4. Exclude `chemical_control` chunks; count them in the manifest as `excludedPassages`.
5. `is_healthy` = id ends with `_HEALTHY`. `visual_label` = `pv_label` when `has_visual_class`, else NULL.
6. `passage.sha256` = SHA-256 of the NFC body. `source.sha256` = the chunk's `content_hash` without the `sha256:` prefix. `passage_id` = `chunk_id`. `ordinal` from the trailing `:N` of `chunk_id`.
7. `distinction` rows from `distinguishing_from`, using the ontology's source (`doa_knowledge_url`).
8. Insert in sorted order; then `INSERT INTO passage_fts(passage_fts) VALUES('optimize')`; then `VACUUM`. Same inputs and arguments ⇒ byte-identical file (test this).
9. Fail if FTS5 is unavailable in the Python `sqlite3` build, with a message saying so.
10. Write `manifest.json`: `{packId: "croptimum.disease", packVersion, schemaVersion: 1, kbVersion, createdAt, reviewStatus, rightsStatus, coverage: {crops, subjects, visualLabels, passages, excludedPassages}, files: [{path, bytes, sha256}]}`. Signing is deferred (C15).

## Tests (pytest, fixtures only)

- Builds a pack from the tiny fixtures; tables and counts as expected; `chemical_control` excluded and counted.
- Each validation failure in rule 3.
- Determinism: two builds produce identical bytes and manifest.
- FTS: `alias_fts` finds an alias; `passage_fts` finds a body word.
- Manifest hashes match the files.

## Manual check (not committed)

Build from the real cloud files into a folder outside git and report counts: 37 subjects, 15 visual labels, 174 passages, 29 excluded. Report any validation failures to the user rather than patching the inputs.

## Acceptance criteria

- `ruff check` clean, `pytest` passes.
- `knowledge_packs/README.md` documents the command, inputs, outputs and the rights status.
- No input text or generated pack committed.

## Commits

- `feat(knowledge_packs): add disease pack schema and build tool`
- `docs(knowledge_packs): describe disease pack inputs and build`

## Decisions and changes (14 December 2026)

Where these differ from the text above, these apply.

### Built from

`product-agrovision` at `9f157e6d64e16655fd7c74eed1c436a9f4e2514e`. Result: 37 subjects, 15 visual labels (the same set as the targets in M07's `labelToVisualLabel`), 19 distinctions, **81 passages**, 29 chemical and 93 placeholder passages excluded. No validation failures.

### Decided with the plan owner

1. **Placeholder passages are excluded and counted.** 93 of the 174 non-chemical passages only say that the source page gives nothing. A passage is one of these only when its whole text is one of the ten notes in `PLACEHOLDER_NOTES` in the builder (the scraper's wording, not DOA text). Any other passage mentioning the source page fails the build.
2. **Cultural control passages that recommend an insecticide or a biological agent stay verbatim.** No product or rate is named. For agronomist review:
   - Insecticides for vector control: `doa:hordi-crop-tomato#tomato-yellow-leaf-curl-virus-tylcv:cultural_control:0`, `doa:hordi-crop-tomato#curly-top-virus-ctv:cultural_control:0`, `doa:hordi-crop-tomato#tomato-spotted-wilt-virus-tswv:cultural_control:0` and `doa:hordi-crop-tomato#cucumber-mosaic-virus-cmv:cultural_control:0`.
   - *Trichoderma* spp. (with *Pseudomonas fluorescens* for anthracnose): `doa:hordi-crop-capsicum#anthracnose:cultural_control:0` and `doa:hordi-crop-capsicum#powdery-mildew:cultural_control:0`.
3. **Distinctions cite the ontology, not a DOA page** (replaces the source in rule 7). The cloud team wrote them, and three belong to subjects with no DOA page. `sources.json` has an entry with `kind: ontology` for this.

### Other changes

- `passage` has `row_id INTEGER PRIMARY KEY`, and `passage_id` is `TEXT NOT NULL UNIQUE`. `passage_fts.rowid` equals `passage.row_id`; without a declared key, `VACUUM` may renumber rows.
- The command also takes `--source-commit`.
- `sources.json` entries have `kind: page | ontology`.
- The manifest also has `coverage.placeholderPassages` and `inputs` (repository, commit, and each input file's name, size and SHA-256).
- `manifest.json` is beside the pack, which is named `disease_pack.sqlite`.

### For M05

- The reader must accept the extra manifest fields.
- A subject's source for a distinction has the address `urn:agrovision:disease-ontology`, the commit as `version` and the ontology file's hash as `sha256`.
- Test name normalisation against `knowledge_packs/tools/tests/fixtures/alias_norm_vectors.json`.
- 24 normalised aliases map to several subjects, for example `late blight`, `bacterial wilt`, `healthy` and `leaf spot`. The reader must filter by crop, and return `Ambiguous` if more than one subject is left. In this snapshot all 24 are shared between crops only, so the real pack has no such case within one crop; test it with hand-written rows.
- The upstream alias `phytopthora infestans` (both late blights) is misspelled, and so is `ralstonia solancearum` (`POT_BACTERIAL_WILT`). The correct spellings therefore don't resolve. Report this upstream; don't patch it here.

### For M06 and M09

Missing guidance is common, so the no-guidance path is a normal one:

- Five visual disease classes have no passages: `TOM_BACTERIAL_SPOT`, `TOM_LEAF_MOLD`, `TOM_MOSAIC_VIRUS`, `TOM_SPIDER_MITES` and `CAP_BACTERIAL_SPOT`.
- Of the subjects with passages, 21 have symptoms, 22 cultural control, 3 prevention and 2 conditions.
