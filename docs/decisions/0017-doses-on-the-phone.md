# ADR 0017: the phone holds the cloud's disease knowledge, with doses

Status: implemented. Date: 24 December 2026. Replaces D18 and C10 of ADR 0003.

## Context

The phone's disease pack was built from an older cloud commit and left out all pesticide advice. The same question therefore got different answers on the phone and in the cloud.

## Decision

1. **The pack is built from the cloud's `main`**, commit `1e80edd`, which the 300-query cloud run is based on. It now holds 44 diseases, including 7 for paddy.
2. **Spray tables are stored as rows, not text.** `export_cloud_treatments.py` runs the cloud's own code to choose them: fungicides, or insecticides for the insect that spreads a virus. The `chemical_control` passages stay out, because they are the same rows as text.
3. **The phone follows these rules:**
   - Products appear only when the question asks about treatment, control or spraying, and one disease is settled.
   - Every value is copied from the row. Nothing is computed or converted.
   - A row that names a banned or severely restricted pesticide is dropped.
   - The book's note is shown whole, because it holds limits on use. Fewer products are shown when it is long, and the answer says how many the book lists.
   - Products against an insect are said to act on the insect, not on the virus.
   - Without a listed product, the answer says so and does not advise against treating.
4. **No language model rewords an answer that holds doses.** `SlmFinalizer` returns the checked template text.
5. **Judge rule `DOS-01`** refuses an answer in which a product line or the note was changed, or which names a banned pesticide. The ruleset is now `judge-2`.
6. **`check_cloud_match.py` compares the pack with the cloud** and fails when a source file or the list of banned pesticides differs.

## Consequences

- A pack with schema version 1 no longer opens. Rebuild it and install it with the app.
- An answer shows at most three products, in the order of the book. The cloud chooses its wording with a language model, so the two answers are not word for word the same.
- Stored but not used yet: paddy, and the new fields on symptoms, how to confirm a disease, and farm practices.
- The cloud also adds Crop Guide search results to its answers. Those are not part of the disease knowledge and are not on the phone.
- The rows come from the Department of Agriculture's 2019 book. **An agronomist must review the answers, and the right to ship the text must be settled, before release.**
