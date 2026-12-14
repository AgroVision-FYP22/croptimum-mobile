# M09. `disease.identify` worker

**Package:** `croptimum_agents` · **Depends on:** M06 (shared helpers), M03 ports; M08 only for the optional real-model test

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
- Optional `@Tags(['model'])` test with the real analyzer from M08 and the tiny pack, skipped by default.

## Acceptance criteria

- No language model; ports only.
- Registration helper registers both disease operations.
- Agents README: identify implemented with uncalibrated public-model scores; calibration planned.

## Reviewer notes

- A text hypothesis never produces a diagnosis (this operation has no text input at all).
- No pesticide content can enter a result.
- Gaps make every limitation visible.

## Commits

- `feat(agents): add disease identification gate`
- `feat(agents): add deterministic disease identify worker`
