# Disease agent

Two operations, joined to the workflow by `diseaseRegistration()`. Why it is built this way: [ADR 0014](../../../../../docs/decisions/0014-optional-disease-agent.md).

| Operation | Inputs | Answers |
| --- | --- | --- |
| `disease.identify` | `photo`, `crop`, optional `question` | What a leaf photo most likely shows, with guidance |
| `disease.lookup` | `question`, `crop` | Guidance for a disease the question names |

`DiseaseTaskRunner` reads the turn's inputs, runs the existing worker and converts its result. No language model is used. Guidance is copied from the knowledge pack, word for word; only spacing changes, and the lines of a list are set apart by `; `. A classifier score is kept in the stored result for evaluation and never shown.

## What the farmer sees when something is missing

| Missing | Result |
| --- | --- |
| Knowledge pack | The agent is not registered, and the app says plant diseases are not covered yet |
| Photo model | A named disease still works; a photo gets "The photo was not checked for plant diseases" |
| Pack or model fails while running | The task fails, and the answer says the information is not available |
| Crop outside tomato, potato and capsicum | The answer says so |
| Name the guide does not list | The answer says so and guesses nothing |
| A question about treatment, control or a dose | The guidance, and up to three products of the Department of Agriculture with their doses and the book's note |
| The same, when the disease is not settled | No product, and why |

## Files it needs

None of these are in git. Tests use stand-ins.

### 1. Knowledge pack: `disease_pack.sqlite` and its `manifest.json`

- SQLite with FTS5, `PRAGMA user_version = 2`, schema `knowledge_packs/schema/disease_pack_v2.sql`.
- The manifest has `packId` = `croptimum.disease`, `schemaVersion` = 1, `packVersion`, `kbVersion`, `reviewStatus` (`reviewed` or `unreviewed`) and `files`, with `path`, `bytes` and `sha256`. The app refuses a pack that does not match it.
- It must hold a subject for each of the 15 visual labels below.
- Build it with `knowledge_packs/tools/build_disease_pack.py` from `product-agrovision` at commit `1e80edd`; see `knowledge_packs/tools/README.md`.

Built from that commit, the pack has 81 passages. It has none for tomato leaf mould, tomato mosaic virus, or bacterial spot on tomato and capsicum, although the model can name them; the answer then says there is no guidance.

### 2. Photo model: `disease_int8.tflite`

- 2,778,792 bytes, SHA-256 `9fba73feebd5c5c3b859805ee6a0ed54b5605ba16112173c11a21a8335e86204`.
- Built by `ml/disease_classifier/convert.py`. Its manifest, `ml/disease_classifier/manifest.json`, is in git and has to be shipped with it.
- Input: one RGB photo, `1 x 224 x 224 x 3`, `int8`, scale 1.0, zero point -128.
- Output: 38 `int8` scores, scale 0.34912678599357605, zero point 52, in the label order of the manifest.
- 15 of the 38 labels are used: 10 for tomato, 3 for potato and 2 for capsicum. The rest belong to other crops.

The unquantized `disease_f32.tflite` (9,089,724 bytes, SHA-256 `373aebb58f66fb3522de7461ff38ba93d01864ee08e4670ad155ca4a198191dd`) is only for comparison.

### Before a release

The licence of the model and its training photos, and the right to redistribute the guidance text, are not confirmed. No expert has reviewed the text, and the scores have not been measured on field photos.
