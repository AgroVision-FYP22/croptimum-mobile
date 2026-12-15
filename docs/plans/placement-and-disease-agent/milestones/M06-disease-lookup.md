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

## Notes from implementation (15 December 2026)

Settled with the plan owner, for points the spec left open:

- **Port errors:** `unavailable` is `unavailable`, `timeout` is `timeout`, `corrupt` is `bad_result` and `invalid_argument` is `interrupted`. Only `invalid_argument` is reported to the diagnostic sink, since it means the worker passed a bad value. M09 uses the same mapping.
- **Diagnostic sink:** `DiagnosticSink` and `DiagnosticEntry` are in `croptimum_agent_runtime/lib/src/diagnostics/` and exported. Workers take the sink through their constructor; M09 and M11 use this one. An entry holds the component, an event code, the request ID, the error's type name and the stack trace, never the message, so it carries no user text. It may move to `croptimum_contracts` later.

Where the spec left something open:

- **Order of port calls:** `packInfo()`, then `resolve()`, then `passages()`. Cancellation and the deadline are checked before and after each call, and once more before the result is built. Cancellation wins when both hold.
- **`field` in `invalid_input`:** the port name (`topic`, `crop`, `aspect`) when a port is at fault, otherwise the issue path (`correlation.op`). A request with several problems names the first. Issue paths are `inputs.<port>`, with codes `wrong_operation`, `unknown_port`, `missing_input`, `wrong_input_type` and `invalid_value`.
- **Version string:** the capability's `implementationVersion` is `disease.lookup.local.v1`. A result adds `+<packVersion>` once the pack has answered, so a validation failure or a failed `packInfo()` carries the plain form.
- **Unreviewed pack:** `disease.unreviewed_source` is added only when passages are cited, as in M09. A result with no passages has just `disease.no_guidance`.
- **Untrusted port data:** the worker returns `bad_result` for a passage about another subject or crop, one from a section that was not requested, sections out of the requested order, a repeated passage ID, more than three passages, a blank body, or a resolved subject of another crop.
- **Pests:** a pest subject is looked up like a disease. Only a healthy class is refused.
- **Excerpts:** lengths count UTF-16 units, as the contracts do, and the `…` counts inside the 512. A cut falls at the last sentence end (`.`, `!` or `?` followed by whitespace) or line break that fits, so `2.5` is not a sentence end. A single long sentence is cut where the limit falls, never inside a surrogate pair.
- **Evidence IDs:** `e1`, `e2`… and claims `c1`, `c2`… in the order the passages arrive. `GuidancePayload.sections` lists the sections of the returned passages, in first-seen order.

## Review fixes (15 December 2026)

Where these differ from the notes above, these apply.

- **Another operation:** a request whose `correlation.op` is not `disease.lookup` fails as `unsupported` (conventions.md section 4), with `field: correlation.op`, whatever else is wrong with it. `validateRequest` still lists it as the issue `wrong_operation`. M09 follows the same rule for its own operation.
- **Cancellation first:** when a port throws, or any other exception escapes, after cancellation was requested, the result is `cancelled`. Nothing is reported to the sink, since the caller no longer wants the outcome.
- **Limits only between calls:** the deadline and cancellation are checked before and after each port call, never during one, because `DiseaseKnowledge` takes no timeout and no token. A slow call runs to its end first. That is acceptable for the local SQLite reader. The worker's doc comment says so. M09's analyzer does take a timeout, so M09 passes the remaining time to it.
- **Blank topic:** a topic that is empty after trimming whitespace is the issue `invalid_value` on `inputs.topic`, and `invalid_input` with `field: topic` when executed. A topic with surrounding whitespace is accepted as given.
- **Pack identity:** `packInfo().packId` must be `croptimum.disease`. Any other value is `bad_result`, returned before any lookup, with the plain version string, since the pack's version is not trusted either.

### For M09

- `EvidenceBuilder(PackInfo)` assigns evidence and claim IDs in order. `addPassage` and `addDistinction` return the claim. The builder cannot add the model evidence, which has `kind: model`. M09 needs to add a way to place it, or give it an ID the builder will not reach, such as `m1`, so the two cannot collide.
- A distinction is cited with the locator `distinction:<subjectA>:<subjectB>`, in the order the pack returned them.
- `DiseaseGaps` already holds all the codes M09 needs except `disease.uncalibrated_scores`, which M09 adds.
- `registerDiseaseWorkers(registry, knowledge:, diagnostics:)` is the one place M09 extends. M09 will also need the analyzer.
