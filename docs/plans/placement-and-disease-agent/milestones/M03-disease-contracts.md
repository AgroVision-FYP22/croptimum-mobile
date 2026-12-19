# M03. Disease contracts and ports

**Package:** `croptimum_contracts` · **Depends on:** M01

## Goal

The payload types the two disease operations return, and the two port interfaces the Disease agent calls: one for the image classifier (implemented in M08) and one for disease knowledge (implemented in M05). Defining the ports here lets M05, M06, M08 and M09 proceed independently.

## Read first

- README decisions D12–D22 and section 5 (visual classes)
- [runtime.md](../../../contracts/runtime.md) section 2 (operation catalog)
- [components.md](../../../architecture/components.md): the Disease row and the vision section
- Cloud reference, for field ideas only: `E:\product-agrovision\agentic-engine\src\agents\workers\disease_agent\payloads.py`

## Files

Under `packages/croptimum_contracts/lib/src/`:

| File | Contents |
|---|---|
| `domain/crop.dart` | `enum Crop { tomato, potato, capsicum }` with wire names |
| `domain/disease/disease_gate.dart` | `enum DiseaseGate { accepted, uncertain, outOfScope }` (wire `accepted`, `uncertain`, `out_of_scope`) |
| `domain/disease/candidate.dart` | `Candidate` |
| `domain/disease/disease_payload.dart` | `DiseasePayload implements TaskPayload, HasClaims` (`payloadType` = `Disease`) |
| `domain/disease/guidance_payload.dart` | `GuidancePayload implements TaskPayload, HasClaims` (`payloadType` = `Guidance`) |
| `domain/disease/guidance_section.dart` | `enum GuidanceSection` |
| `domain/disease/lookup_aspect.dart` | `enum LookupAspect { symptoms, cause, control, prevention, all }` |
| `ports/leaf_image_analyzer.dart` | `LeafImageAnalyzer` and its value types |
| `ports/disease_knowledge.dart` | `DiseaseKnowledge` and its value types |
| `domain/disease/disease_payload_decoders.dart` | Registers `Disease` and `Guidance` in a `PayloadDecoders` |

## Payloads

```text
Candidate        subjectId (e.g. TOM_EARLY_BLIGHT), visualLabel, score: double 0..1,
                 calibrationId?
DiseasePayload   crop: Crop, candidates: Candidate[] (0..3, sorted by score desc),
                 gate: DiseaseGate, symptomIds: string[] (empty in phase 1, D20),
                 findings: Claim[] (0..6), needsInput?: photo | crop,
                 pestSuspected?: bool (omitted when false), discriminator?: Claim
GuidanceSection  symptoms, cause, conditions, prevention, cultural_control,
                 resistant_varieties          // no chemical_control (D18)
GuidancePayload  subjectId, crop: Crop, sections: GuidanceSection[],
                 passageIds: string[] (0..3), findings: Claim[] (0..3)
```

Invariants:
- `gate == outOfScope` ⇒ `findings` empty and no `discriminator`.
- `needsInput` present ⇒ `gate == outOfScope` and `candidates` empty.
- `discriminator` present ⇒ `gate == uncertain` and at least two candidates.
- `HasClaims.claims` returns `findings` plus `discriminator` when present.

## Ports

```dart
/// Image checks and classification for leaf photos. Implemented in croptimum_local_ai.
abstract interface class LeafImageAnalyzer {
  /// Model identity and the labels it can score for each crop.
  Future<VisionCoverage> coverage();

  /// Size, decode and quality checks. Never throws for a bad image; reports it.
  Future<ImageAssessment> assess(ArtifactRef photo, {required Duration timeout});

  /// Scores for [crop]'s labels only, renormalised to sum to 1, highest first.
  /// Throws PortException(invalid_argument) if [crop] isn't covered.
  Future<List<LabelScore>> classify(ArtifactRef photo, Crop crop, {required Duration timeout});
}

VisionCoverage   modelId, modelVersion, labelsByCrop: Map<Crop, List<String>>
ImageAssessment  quality: ok | degraded | rejected, reasons: ImageIssue[]
ImageIssue       corrupt, too_large, too_small, unsupported_type, blurred, too_dark, too_bright
LabelScore       visualLabel, score: double 0..1
```

```dart
/// Disease ontology and reviewed guidance. Implemented in croptimum_knowledge.
abstract interface class DiseaseKnowledge {
  /// Pack identity, for evidence and logs.
  Future<PackInfo> packInfo();

  /// Matches a disease name or alias for a crop.
  Future<SubjectResolution> resolve(String topic, Crop crop);

  /// The subject a classifier label maps to, or null if unmapped.
  Future<Subject?> subjectForVisualLabel(String visualLabel);

  /// Passages for one subject, in the order of [sections], then in the pack's
  /// order within each section; at most [limit].
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  });

  /// The written difference between two subjects, or null if none exists.
  Future<Distinction?> distinction(String subjectA, String subjectB);
}

PackInfo           packId, packVersion, kbVersion, reviewStatus: reviewed | unreviewed
Subject            subjectId, crop, displayName, isPest: bool, isHealthy: bool,
                   hasVisualClass: bool
SubjectResolution  sealed: Resolved(Subject) | Ambiguous(List<Subject> 2..5) | NotFound
Source             sourceId, title, publisher, url, version, sha256, retrievedAt
Passage            passageId, subjectId, crop, section: GuidanceSection, body, source: Source
Distinction        subjectA, subjectB, text, source: Source
```

Port value types are Dart-only (no JSON needed); they never leave the process.

## Tests

- JSON round trip and golden fixtures for `Candidate`, `DiseasePayload`, `GuidancePayload`.
- Each payload invariant rejected (constructor and decoder).
- Candidate limit (4 rejected), score outside 0..1 rejected, `chemical_control` rejected as a section.
- `TaskResult` round trip carrying each payload through `diseasePayloadDecoders`.
- Claim-evidence check works through `HasClaims` for both payloads.

## Acceptance criteria

- Still no imports beyond the Dart SDK.
- Contracts README lists the disease types and ports.

## Reviewer notes

- No field for pesticide or dose information anywhere (C10).
- `score` is documented as a ranking value unless `calibrationId` is present (D16).

## Commits

- `feat(contracts): add disease and guidance payloads`
- `feat(contracts): add leaf image analyzer and disease knowledge ports`

## Notes from implementation (14 December 2026)

Settled with the plan owner, for points the spec left open:

- **Guidance sections:** `GuidancePayload.sections` lists the sections the returned passages came from, not the sections searched. M06 fills it from the passages, so it is empty when none are found.
- **Repeats:** repeated `sections` or `passageIds` are rejected. Two candidates may share a `subjectId`.
- **Gate and candidates:** `accepted` and `uncertain` need at least one candidate.
- **Image assessment:** `ok` has no `reasons`; `degraded` and `rejected` have at least one. M08 must give a reason for every photo it does not pass.

Implementation choices:

- **Optional boolean:** `JsonReader.optionalBool` is new. A decoded `"pestSuspected": false` is accepted and omitted when encoded again.
- **Symptom IDs:** `symptomIds` accepts values, up to 32; phase 1 sends none (D20).
- **Payload names:** `DiseasePayload.type` and `GuidancePayload.type` hold the `payloadType` strings.
- **Enums:** every enum has `wireName` and `fromWire`, including the port enums, which are not sent as JSON. `ReviewStatus.fromWire` reads the pack's `reviewStatus`.
- **Port values:** constructors check them and throw `ArgumentError`, so an adapter must turn a bad stored or model value into a `PortException`. Passage and distinction text have no length limit, so M06 and M09 must cut claims to 512 characters.
- **Coverage:** a crop the model cannot score is left out of `VisionCoverage.labelsByCrop`.

## Review fixes (14 December 2026)

- **Runtime contracts:** the `Candidate`, `Disease` and `Guidance` entries in [runtime.md](../../../contracts/runtime.md) now match the code.
- **Passage order:** the order of the requested `sections`, then the passage's order within its section in the pack. The port comment above replaces "section order then passage id".
- **Findings:** allowed on `accepted` and `uncertain` results; only `out_of_scope` forbids them.
- **Port values rejected:** a `VisionCoverage` crop with an empty or repeated label list, repeated `ImageAssessment` reasons, a repeated subject in `Ambiguous`, and a `Distinction` of a subject with itself. These types have no decoders, so only constructors check them.
- **Tests:** added wrong-type and unknown-gate cases for the payload decoders.

### For M05

- `passages` must return them in the order above: the requested `sections`, then `ordinal`, with `passage_id` only to break a tie.
- `Ambiguous` rejects a repeated subject, so remove duplicate `subject_id` rows from a full-text match before building it.

### For M08

- Leave a crop with no labels out of `VisionCoverage.labelsByCrop`, and give each label and each rejection reason once.
