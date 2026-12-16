# Contract fixtures

Example JSON for the types in [croptimum_contracts](../packages/croptimum_contracts/README.md), meant to be shared with the cloud repository. The Dart tests read them; no cloud test does yet.

Each file is one line in canonical form (sorted keys, no spaces) followed by a newline that is not part of the document. Files starting with `invalid_` must be rejected. All others must decode and re-encode to the same text.

JSON Schemas and a hash list are planned and not written yet.

The `task_request` and `task_result` files were first written with Python (`json.dumps` with `sort_keys=True`, `separators=(",", ":")` and `ensure_ascii=False`), independently of the Dart encoder.
