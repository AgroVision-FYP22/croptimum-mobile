# M06. `disease.lookup` worker

**Package:** `croptimum_agents` · **Depends on:** M02, M03

## Goal

A deterministic worker that answers "tell me about disease X on crop Y" from the knowledge pack, returning guidance claims tied to evidence. No language model.

## Read first

- [agents README](../../../../packages/croptimum_agents/README.md)
- [components.md](../../../architecture/components.md): Disease row
- [conventions.md](../conventions.md) sections 4 and 5 (error mapping, deadlines)
- M01 (`AgentWorker`, `TaskResult`), M03 (ports, `GuidancePayload`)
- README decisions D12, D18, D19, D22

## Files

Under `packages/croptimum_agents/lib/src/disease/`:

| File | Contents |
|---|---|
| `disease_lookup_worker.dart` | `DiseaseLookupWorker implements AgentWorker` |
| `disease_gaps.dart` | Gap code constants shared with M09 |
| `evidence_builder.dart` | Turns `Passage` / `Distinction` into `EvidenceReference` + `Claim` (shared with M09) |
| `excerpt.dart` | Cuts text to ≤ 512 characters at a sentence or line boundary, adding `…` when cut |
| `disease_registration.dart` | `registerDiseaseWorkers(AgentRegistry, …)`: in M06 registers lookup only; M09 adds identify |

Dependencies: `croptimum_contracts`, `croptimum_agent_runtime`.

## Capabilities

```text
agent: disease          op: disease.lookup        implId: disease.lookup.local.v1
site: local             lane: deterministic       contractVersion: 1
ports: topic: text, crop: text, aspect: text      requiredPorts: {topic, crop}
payloadType: Guidance   requiredPacks: [croptimum.disease]   supportsCancel: true
```

## Pipeline

1. **validateRequest** (no side effects): op matches; `topic` and `crop` present as `TextInput`; `crop` is a `Crop` wire name; `aspect`, if present, is a `LookupAspect` wire name; no unknown ports. Return issues with paths like `inputs.crop`.
2. **executeTask**: if validation fails → `failed(invalid_input, field)`.
3. Check cancellation and deadline.
4. `resolve(topic, crop)`:
   - `NotFound` → `failed(invalid_input, field: topic)`, gaps `[disease.unknown_topic]`.
   - `Ambiguous` → `failed(invalid_input, field: topic)`, gaps `[disease.ambiguous_topic]`.
   - `Resolved` with `isHealthy` → `failed(invalid_input, field: topic)`, gaps `[disease.unknown_topic]`.
5. Choose sections from `aspect` (default `all`):

| aspect | sections, in order |
|---|---|
| symptoms | symptoms |
| cause | cause, conditions |
| control | cultural_control, prevention, resistant_varieties |
| prevention | prevention, cultural_control |
| all | symptoms, cause, conditions, prevention, cultural_control, resistant_varieties |

6. `passages(subjectId, crop, sections, limit: 3)`.
   - None → `partial` with an empty-findings `GuidancePayload` and gaps `[disease.no_guidance]`.
7. For each passage: an `EvidenceReference` (`id` = `e1`, `e2`…; `sourceId`; `sourceVersion` = pack `kbVersion`; `kind: document`; `locator` = `passageId`; `retrievedAt` = source `retrievedAt`; `extract` = excerpt; `freshness: dated` (D22)) and a `Claim` (`id` = `c1`…; `text` = excerpt; `evidenceIds` = [that evidence]).
8. If the pack is `unreviewed`, add gap `disease.unreviewed_source` and return `partial`; otherwise `ok`.
9. Check cancellation and deadline again before returning.

Port exceptions map as in conventions.md section 4. `producedAt` from the context clock. `implementationVersion` = `disease.lookup.local.v1+<packVersion>`.

## Gap codes (`disease_gaps.dart`)

`disease.unknown_topic`, `disease.ambiguous_topic`, `disease.no_guidance`, `disease.unreviewed_source`, `disease.unsupported_crop`, `disease.photo_needed`, `disease.low_confidence`, `disease.pest_suspected`, `disease.guidance_missing` (the last five are used by M09).

## Tests (fakes in `test/fakes/`)

- Valid lookup → passages become claims with matching evidence; `TaskResult` passes contract validation.
- Each `aspect` selects the right sections in order; invalid aspect rejected.
- Missing topic; missing crop; unsupported crop string; unknown port.
- NotFound, Ambiguous, healthy subject.
- No passages → partial with gap.
- Unreviewed pack → partial with `disease.unreviewed_source`.
- Excerpt cutting at sentence boundary, and hard cut for a single long sentence.
- Port throws `unavailable`, `corrupt`; deadline expires mid-run (fake clock); cancellation before and after the port call.
- No test uses the real `SqliteDiseaseKnowledge`: `croptimum_agents` may depend only on `croptimum_contracts` and `croptimum_agent_runtime`, even in tests. The check with the real pack is the app check in M09, in `apps/mobile`.

## Acceptance criteria

- No language model; no direct database access (only the port).
- Agents README: `disease.lookup` implemented; optional multi-passage SLM extraction still planned.

## Commits

- `feat(agents): add deterministic disease lookup worker`
- `test(agents): cover disease lookup failure paths`
