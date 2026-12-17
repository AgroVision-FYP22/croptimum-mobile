# Croptimum knowledge

Own offline pack loading, indexed retrieval and evidence references. Keep the reviewed source documents and provenance as the record of authority. Use SQLite FTS5 and metadata filters as the initial lexical baseline. Evaluate retrieval on the app's target languages before adding another retrieval method.

Add modules for pack manifests and activation, retrieval and evidence validation under `lib/src/` when the contracts become concrete. Track document and pack version, applicability, dates and uncertainty from retrieval to display. Distinguish a dated snapshot from fresh data. Test pack updates, missing coverage, ambiguous queries and retrieval from expired sources.

The Pest Agent's Android adapter reads the selected offline profile and uses class-filtered SQLite FTS5 BM25 to return at most two passages. The result includes the document ID, pack hash, passage IDs and retrieval timestamp. The current pack has 99 reviewed documents and 985 searchable passages. Coverage is measured separately from the 102 image labels.
