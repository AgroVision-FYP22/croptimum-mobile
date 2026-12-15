# M09. `disease.identify` worker

**Packages:** `croptimum_agents`, and `apps/mobile` for the app check · **Depends on:** M06 (shared helpers), M03 ports; M05 and M08 for the app check

## Goal

A deterministic worker that identifies a likely disease from a leaf photo for a supported crop, gates the result, and attaches guidance or a distinguishing note. No language model.

## Read first

- [components.md](../../../architecture/components.md): Disease row and vision pilot paragraph
- M03 (payload and ports), M06 (shared helpers, gap codes, registration)
- README decisions D12–D20 and conflict C11

## Files

Under `packages/croptimum_agents/lib/src/disease/`:

| File | Contents |
|---|---|
| `disease_identify_worker.dart` | `DiseaseIdentifyWorker implements AgentWorker` |
| `disease_gate_config.dart` | `DiseaseGateConfig { acceptMin, marginMin, rejectBelow, calibrated }`, with `fromJson` |
| `disease_gate.dart` | Pure function computing the gate from scores and image quality |
| `disease_registration.dart` | Extend to register identify as well |

## Capabilities

```text
agent: disease          op: disease.identify      implId: disease.identify.local.v1
site: local             lane: vision              contractVersion: 1
ports: photo: artifact, crop: text                 requiredPorts: {photo, crop}
payloadType: Disease    requiredModels: [<modelId from coverage()>]
requiredPacks: [croptimum.disease]                 supportsCancel: true
```

`requiredModels` is filled at registration from `LeafImageAnalyzer.coverage()`.

## Gate (pure function, tested exhaustively)

Inputs: sorted scores `p1 ≥ p2 ≥ …` for the crop, image quality, config. Placeholder config: `acceptMin 0.70`, `marginMin 0.20`, `rejectBelow 0.40`, `calibrated false` (D16; values set properly in M22).

```text
if p1 < rejectBelow                      → out_of_scope
else if p1 ≥ acceptMin and (p1 − p2) ≥ marginMin and quality == ok → accepted
else                                     → uncertain
```

With only one label for the crop, treat `p2 = 0`.

## Pipeline

1. **validateRequest**: `photo` is an `ArtifactInput`; `crop` a valid `Crop`; no unknown ports.
2. Invalid → `failed(invalid_input, field)`.
3. `coverage()`; crop not covered → `partial` with payload `gate: out_of_scope`, no candidates, gaps `[disease.unsupported_crop]`. (Valid request, unsupported coverage: a visible gap, not an error and never `ok`.)
4. `assess(photo)`. Rejected → payload `gate: out_of_scope`, `needsInput: photo`, gaps `[disease.photo_needed]`, status `partial`.
5. `classify(photo, crop)` → scores. Keep the top 3. Map each label with `subjectForVisualLabel`; an unmapped label → `failed(bad_result)`.
6. Gate (above). Degraded quality caps at `uncertain`.
7. Build the payload:
   - Candidates: top 3 with `subjectId`, `visualLabel`, `score`; no `calibrationId`.
   - Model evidence: one `EvidenceReference` with `kind: model`, `sourceId` = `modelId`, `sourceVersion` = `modelVersion`, `locator` = `preprocessingHash`, `freshness: current`, `retrievedAt` = now.
   - **accepted, healthy top** (D17): no findings.
   - **accepted, pest top** (D17): `pestSuspected: true`, gaps `[disease.pest_suspected]`, no disease guidance.
   - **accepted, disease top**: passages for sections symptoms, conditions, prevention, cultural_control, limit 3 → findings (via M06's evidence builder). None found → gaps `[disease.guidance_missing]`, status `partial`.
   - **uncertain**: gaps `[disease.low_confidence]`; if the top two are different subjects and `distinction(top1, top2)` exists → `discriminator` claim with document evidence. Status `partial`.
   - **out_of_scope**: no findings, gaps `[disease.low_confidence]`, status `partial`.
8. If `calibrated == false`, every result also carries the gap `disease.uncalibrated_scores`, so synthesis and the Judge know scores are rankings. Add this code to `disease_gaps.dart`.
9. Unreviewed pack → gap `disease.unreviewed_source` when any document evidence is attached.
10. Cancellation and deadline checks before and after each port call; port errors mapped per conventions.md.

`implementationVersion` = `disease.identify.local.v1+<modelId>@<modelVersion>+<packVersion>`.

Status rule summary: `ok` only for an accepted, non-pest result with guidance and calibrated scores and a reviewed pack. In phase 1 that means nearly every result is `partial` with explicit gaps — this is intended, not a defect.

## Tests (fakes for both ports, fake clock)

- Gate function: table-driven over boundary values for each threshold, degraded quality, single-label crop.
- Accepted disease with guidance; accepted with no guidance; accepted healthy; accepted pest.
- Uncertain with and without a distinction; top two mapping to the same subject.
- Out of scope by low score; unsupported crop; rejected photo (each `ImageIssue`).
- Unmapped label → `bad_result`.
- Analyzer throws `unavailable`, `timeout`, `invalid_argument`; knowledge throws `corrupt`.
- Deadline expiry between assess and classify; cancellation during classify.
- Every produced `TaskResult` passes M01 contract validation (claims reference evidence).
- No test in `croptimum_agents` uses the real analyzer or pack (import rule); the app check below does.

## App check: try the disease agent with real photos

A small test in `apps/mobile`, the only place allowed to connect the real parts (AGENTS.md section 4). It wires the real `TfliteLeafImageAnalyzer` (M08), the real `SqliteDiseaseKnowledge` with the built pack (M05, M04) and both disease workers, registered in an `AgentRegistry` (M02), and runs them outside the chat. It is a developer check, not app UI: no widget calls a worker.

**Files**

| File | Contents |
|---|---|
| `apps/mobile/pubspec.yaml` | Add path dependencies on `croptimum_contracts`, `croptimum_agent_runtime`, `croptimum_agents`, `croptimum_local_ai`, `croptimum_knowledge` |
| `apps/mobile/test/disease_check/disease_check_test.dart` | The check, tagged `disease_check` and skipped unless its inputs are given |
| `apps/mobile/test/disease_check/wiring.dart` | Builds the real analyzer, knowledge and workers from the paths given; reused later by M16 |
| `apps/mobile/dart_test.yaml` | Declares the `disease_check` tag, skipped by default |

**Inputs** (via `--dart-define`; the check skips with a clear message when one is missing):
- `MODEL_DIR`: folder with the converted models, e.g. `D:\Projects\croptimum-artifacts\m07\converted`; the manifest is read from `ml/disease_classifier/manifest.json`.
- `PACK_DIR`: folder with the built pack and its manifest, default `knowledge_packs/build/disease`.
- Identify: `PHOTO` (a file or a folder of `.jpg`/`.png`) and `CROP` (`tomato`, `potato`, `capsicum`).
- Lookup: `TOPIC` and `CROP`, optional `ASPECT`.

**Output**, for each photo or topic:
- A short readable summary: gate, top 3 candidates with scores and display names, guidance claims with their source page, gaps.
- The full `TaskResult` JSON, written next to the summary in `apps/mobile/build/disease_check/` (ignored by git).

**Run** from `apps/mobile`, for example:

```powershell
flutter test test/disease_check --run-skipped --tags disease_check --dart-define=MODEL_DIR=D:\Projects\croptimum-artifacts\m07\converted --dart-define=PHOTO=D:\photos\leaf1.jpg --dart-define=CROP=tomato
```

Write the exact commands, for identify and lookup, in `apps/mobile/README.md`.

**Where it runs:** first try the host (`flutter test` on Windows), which works if the LiteRT plugin loads its bundled Windows library there (the M08 notes say whether it does). If it doesn't, make it an `integration_test` on the Android emulator instead, with photos copied to the device by a documented `adb push` command. Stop and ask before choosing the emulator route.

**Checks the test itself makes** (so it also guards the wiring): the pack and model manifests verify; every `TaskResult` passes contract validation; a PlantVillage check image from `ml/disease_classifier/file_lists/preprocess_check.txt`, if present locally, gives the class the M07 report gives.

Don't commit photos, models, packs or output.

## Acceptance criteria

- No language model; ports only.
- Registration helper registers both disease operations.
- The app check runs identify on a real photo and lookup on a real topic, with the commands in `apps/mobile/README.md`.
- Agents README: identify implemented with uncalibrated public-model scores; calibration planned.

## Reviewer notes

- A text hypothesis never produces a diagnosis (this operation has no text input at all).
- No pesticide content can enter a result.
- Gaps make every limitation visible.

## Commits

- `feat(agents): add disease identification gate`
- `feat(agents): add deterministic disease identify worker`
- `test(mobile): add disease agent check with real model and pack`

## Notes from implementation (15 December 2026)

Where the spec left something open:

- **Preprocessing hash:** `LeafImageAnalyzer.coverage()` carries only the model ID, version and labels, so the model evidence's `locator` can't come from the port. `DiseaseIdentifyWorker` takes `preprocessingHash` through its constructor, and the app passes `TfliteLeafImageAnalyzer.preprocessingHash`. No contract changed.
- **Registration:** `registerDiseaseWorkers` is now `async`, because `requiredModels` comes from `coverage()`. It takes `analyzer` and `preprocessingHash` as well as `knowledge` and `diagnostics`, and an optional `gateConfig`. If `coverage()` fails nothing is registered. The worker's `coverage().modelId` must equal the one registered, else `bad_result`.
- **Order of port calls:** `coverage()`, `packInfo()`, then (for a supported crop) `assess`, `classify`, `subjectForVisualLabel` for each of the top three, and last `passages` or `distinction`. `packInfo()` comes early so every result after validation carries the full version `disease.identify.local.v1+<modelId>@<modelVersion>+<packVersion>`; a result before that carries the plain form or the model part only. A pack other than `croptimum.disease` is `bad_result`.
- **Model evidence:** ID `m1`, so it can't collide with the `e1…` of `EvidenceBuilder`, which is unchanged. It is present only when a classification ran, so the unsupported-crop and rejected-photo results have no evidence.
- **Uncalibrated gap:** `disease.uncalibrated_scores` is on every `ok` or `partial` result while the gate config says `calibrated: false`, including the unsupported-crop and rejected-photo results. So no result is `ok` in phase 1.
- **Degraded photo:** it caps the gate at `uncertain` and shows as `disease.low_confidence`. The spec has no separate gap, so none was added.
- **Out of scope by score:** the candidates stay in the payload; only an unsupported crop or a rejected photo has none.
- **Untrusted port data** is `bad_result`, as in lookup: no scores, scores not sorted highest first, a repeated label, a label the crop does not have, an unmapped label, a subject of another crop or without a visual class, passages that fail the same checks as lookup's, and a distinction for another pair or with blank text. A distinction stored in the other order is accepted.
- **Port errors** use M06's mapping. Both workers now share it, and the passage checks, in `disease_port_rules.dart`.
- **Gate arithmetic:** `p1 - p2 >= marginMin` is plain double arithmetic, so a margin exactly on the threshold in decimal can fall just under it (`0.7 - 0.5` is `0.19999999999999996`). The gate tests use values exact in binary. Placeholders are not meant to be that precise.

App check (`apps/mobile/test/disease_check/`):

- **Extra file and input:** `summary.dart` writes the readable summary. `DATASET` is a new optional input, because the lines of `preprocess_check.txt` are relative to the PlantVillage folder.
- **Skipping:** the tag is skipped by default in `dart_test.yaml`, but `--run-skipped` overrides every `skip:`, so each test marks itself skipped with a message when an input is missing.
- **Where it runs:** on the Windows host with `flutter test`, as the spec asks first. The LiteRT plugin loads its library when `TFLITE_LIB_PATH` is set (see the README). The emulator route was not needed.
- **Lock file:** `flutter pub get` did not change `pubspec.lock`; the new dependencies are workspace packages and `crypto`, already locked.

Results on the host with the converted int8 model and pack `0.1.0`:

| Check | Result |
|---|---|
| Check images in `preprocess_check.txt` | 20 of 20 give their folder's class after crop masking |
| Early blight, late blight, healthy and spider-mite PlantVillage photos | accepted; one symptom finding for the two blights, none for healthy, `pestSuspected` for the mites |
| Gaps on every identify result | `disease.uncalibrated_scores`, plus `disease.unreviewed_source` when guidance is cited |
| `disease.lookup`, `late blight` | symptoms and cause passages, with the source page |
| `disease.lookup`, `early blight`, aspect `control` | `partial`, `disease.no_guidance` |

Not measured: an Android device or emulator, and any photo outside PlantVillage.

What the real pack holds limits identify: it has only a few passages per disease. Early blight has one symptoms and one cause passage and nothing under conditions, prevention or cultural control, so an accepted early blight gives one finding and `control` finds nothing. Across the pack there are 2 conditions, 3 prevention and 22 cultural-control passages. Chemical control is left out on purpose (D18). Writing more passages is a pack task, not an M09 one.

### For M16

- `apps/mobile/test/disease_check/wiring.dart` is the composition to move into `lib/app/`: it checks the model file against its manifest hash, builds `cropByVisualLabel` by asking the pack for each manifest label, registers both workers and seals the registry.
- The scores are rankings; do not show them to the user as percentages.

## Review fixes (15 December 2026)

Where these differ from the notes above, these apply.

- **Unmapped labels:** the app wiring now fails with a `StateError` naming every visual label the pack has no subject for, instead of leaving it out. `wiring_test.dart` covers it, and the check test asserts that all 15 visual labels map and cover the three crops.
- **Check-image reference:** with `PARITY_DIR` (the M08 parity references), the expected class is Python's int8 answer for each image, crop-masked, so the check shows that the phone pipeline matches Python. Without it the expected class is the folder name taken as the visual label, as `verify.py` does, and the check fails for a folder that is not a visual label. The output says which reference was used and how many listed images were found and missing; the check fails if `DATASET` is set and none is found. On the host both references give 20 of 20, and Python differs from the folder on none.
- **Registration:** the doc comment of `registerDiseaseWorkers` says that a refusal of identify leaves lookup registered, and that registration runs once at startup, where a failure aborts setup.
- **Lookup output:** the file name now holds the aspect (`all` when none is given).
- **Poor photos:** a degraded photo adds the gap `disease.photo_quality_low` after `disease.low_confidence`, whatever the gate. A rejected photo has no such gap, since nothing was classified.
- **Unsure pest:** an `uncertain` answer whose top candidate is a pest adds `disease.pest_suspected`. The `pestSuspected` flag stays for accepted answers. An out-of-scope answer adds neither.
- **Cancellation:** the worker's doc comment says that a cancellation during `assess` or `classify` takes effect after the call returns, because the analyzer port takes no cancellation token; the scores are then discarded.
