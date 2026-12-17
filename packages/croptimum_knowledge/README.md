# Croptimum knowledge

Own offline pack loading, indexed retrieval and evidence references. Keep the reviewed source documents and provenance as the record of authority. Use SQLite FTS5 and metadata filters as the initial lexical baseline. Evaluate retrieval on the app's target languages before adding another retrieval method.

Add modules for pack manifests and activation, retrieval and evidence validation under `lib/src/` when the contracts become concrete. Track document and pack version, applicability, dates and uncertainty from retrieval to display. Distinguish a dated snapshot from fresh data. Test pack updates, missing coverage, ambiguous queries and retrieval from expired sources.

## Implemented

The disease pack reader, under `lib/src/disease/`. The pack is built by [`knowledge_packs/tools/build_disease_pack.py`](../../knowledge_packs/README.md).

- `DiseasePack.open(packPath, manifestPath)` checks the pack's size and SHA-256 against the manifest, then opens it read-only and checks its schema version, its tables, and that its identity matches the manifest. It reads the whole pack to hash it, so the app should open it off the UI isolate.
- `SqliteDiseaseKnowledge` implements the `DiseaseKnowledge` port: name resolution, classifier label mapping, passages and distinctions, each with its source.

Failures are `PortException`: `unavailable` for a missing file, a query that cannot run or a closed pack; `corrupt` for a pack or manifest that is wrong.

Name resolution matches whole words. Names are normalised as the build tool does it, but Dart and Python lowercase a few non-Latin characters differently.

The Pest Agent pack reader, under `lib/src/pest/`. The Pest Agent's Android adapter reads the selected offline profile and uses class-filtered SQLite FTS5 BM25 to return at most two passages. The result includes the document ID, pack hash, passage IDs and retrieval timestamp. The current pack has 99 reviewed documents and 985 searchable passages. Coverage is measured separately from the 102 image labels.

## Planned

- Manifest signatures, and pack download, activation and rollback. An update installs each version under a new file name and never replaces an open pack file (see the M05 notes).
- Search over passage text (`passage_fts`).
- Packs for other domains.
- A check of SQLite and FTS5 on Android (M16).

## Tests

Run from this directory: `dart test`. The first run downloads the SQLite library that the `sqlite3` package's build hook uses. The tests build small synthetic packs from `knowledge_packs/schema/disease_pack_v1.sql`.
