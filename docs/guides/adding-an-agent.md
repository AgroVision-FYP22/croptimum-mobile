# Adding an agent

An agent joins the workflow through **one registration**. Today's default Planner mode also needs a topic so its model can choose the agent; the trained mode reads the registration. Everything else (the Planner's list of operations, plan validation, placement, routing, storage, the wording of the answer and the Judge's checks) is derived from it. If your agent is in `defaultRegistrations()`, it is everywhere. If it is not, it is nowhere.

Two agents are done this way and are the examples to copy: **weather** (`packages/croptimum_agents/lib/src/weather/`) and **pest** (`.../pest/`). Pest is the more useful one: the existing agent was left alone and an adapter converts its results.

## What a registration holds

| Part | What it is | Who uses it | Weather | Pest |
|---|---|---|---|---|
| `specs` | The operations, with typed inputs and an output type | Planner, plan validation | `weatherForecastSpec` | `pestIdentifySpec`, `pestLookupSpec` |
| `descriptors` | The concrete implementations (site, privacy classes, assets) | Placement | `weatherForecastDescriptor()` | one per operation |
| `estimate` | A fixed starting cost (latency, bytes, memory, quality loss) | Placement | about 1 s, 5 KB, 8 MB | identify 800 ms, 150 MB; lookup 50 ms, 2 MB |
| `runner` | A `TaskRunner` that handles every operation in `specs` | Executor, through the router | `WeatherForecastWorker` | `PestTaskRunner` over `PestAgent` |
| `codecs` | One `ValueCodec` per result type | Durable store | `weatherValueCodecs` | `PestFindingCodec` |
| `renderers` | Wording for each result type | Synthesizer | `WeatherFindingRenderer` | `PestFindingRenderer` |
| `payloadViews` | How the Judge reads each result type | Judge | `WeatherPayloadView` | `PestPayloadView` |
| `roster` | Name, description and keywords in `en`, `si`, `ta` | Menus, and the keyword fallback | yes | yes |

## Steps

1. **Define the operation.** An `OperationSpec` with named, typed input ports. Mark a port optional only if the agent works without it. Give a port a `privacyClass` (`location`, `photo`) when its value is sensitive. Operation IDs are `agent.operation` and must be unique across all agents. Give the operation a `plannerLabel` if the trained Planner may choose it: one lower-case word, unique in the app, and a short description in a farmer's words.
2. **Write the runner.** Implement `TaskRunner`. Rules that the kit checks:
   - **Never throw for a bad request.** Return a failed result with a `TaskFailureCode`. Retryable codes are for problems that may go away (`unavailable`, `timeout`, `network`, `rateLimited`).
   - **Echo the request's correlation and reads.**
   - **`outputDigest` is the canonical digest of the payload** (`canonicalDigest`). It accepts integers and text, so carry fractions as whole units or as text.
   - **Evidence freshness is computed with `FreshnessPolicy`**, never typed in by hand. A missing issue time is `unknown`.
   - **A missing value stays missing.** Never use zero for "not reported". A partial result must name its gaps.
   - Use no language model after planning.
3. **Convert, don't rewrite.** If an agent already has its own result type, keep it and convert in the runner (as `PestTaskRunner` does). Map each status to `succeeded`, `partial` (with a gap) or `failed` (with a code).
4. **Add a codec.** The durable store refuses a result type that has no codec, before anything changes. A codec's `encode` should give a form the canonical digest accepts.
5. **Add wording.** Write a `FindingRenderer` that returns fragments, and add the messages to **all three** catalogs in `lib/src/synthesis/catalog_*.dart`. A fact cites evidence and binds its numbers (`BoundValue`); a source needs a caveat line that states its age or limits; anything missing is a limitation line.
6. **Add a Judge view.** A `PayloadView` that returns the exact whole-number value of each field a claim binds, and its unit.
7. **Register it.** Write `yourRegistration(...)` and a constant list of its specs, and add both as one entry in `_agents` in `default_registrations.dart`. That is the only list. The specs are declared even when the agent's data is not installed; the registration is null until it is.
8. **Run the kit.**

## The conformance kit

```dart
runRegistrationConformance(
  yourRegistration(...),
  alongside: otherRegistrations,   // proves no operation is claimed twice
  sampleRequest: aGoodRequest,
  badRequest: aBadRequest,
  samplePayload: whatAGoodRequestReturns,
);
```

It lives in `packages/croptimum_agents/test/support/conformance.dart`. It checks that operation IDs are unique, the roster is complete in three languages, every estimate is valid, each output type has a codec that round-trips, every view reads the sample, every message exists in all languages with the same placeholders, every number the renderer binds is found by the view, a bad request fails without throwing, and a good request has the right digest and honest freshness. Run it once per operation shape (pest runs it for identify and for lookup).

## Things that catch people out

- **A partial result does not unblock a task that needs it.** Only a complete result lets a consumer run. Use partial for "useful, but something is missing".
- **Evidence IDs repeat across tasks** (`E1` is in every result). The Judge finds evidence through the claim's task.
- **Sinhala and Tamil wording is a draft** until a native speaker reviews it. Mark new text for review.
- **Pesticide and dosage text is not allowed yet.** No template may produce it, with two exceptions. Disease products follow [ADR 0017](../decisions/0017-doses-on-the-phone.md): their payload implements `VerbatimPayload`, which Judge rule `DOS-01` checks. The other is chemical fertilizer amounts copied verbatim from Department of Agriculture tables, under the four rules of [ADR 0007](../decisions/0007-offline-soil-agent.md).
- **Add the agent's operations to `plannerTopics`** (`planner_topics.dart`), or the model can never choose them. Give the topic a short description and an example, then re-run the Planner evaluation, because one new topic can change the others. This is only for the default mode.
- **A `plannerLabel` changes the trained Planner's prompt.** The current adapter was trained on lists of at most 10 lines, and the app already has 10, so check its accuracy with `kit_routing.dart` after adding one. To take over a subject no agent serves yet (`disease`, `price`, `support`, `growing`), use that word as the name: the operation replaces the line in place. Add a `topic_<name>` label in three languages to `assistant_text.dart`, or the farmer sees the bare name when the agent is unavailable.
- **The whole-plan Planner needs neither.** It reads each `OperationSpec` directly ([ADR 0012](../decisions/0012-whole-plan-planner.md)), so write a `summary` that says plainly what the operation answers, and name input and output types that say what they hold. Measure again after adding one.
- **An agent whose data is not there yet can be optional**, as the disease agent is: it is left out of `declaredOperations`, so the Planner's prompt does not change until it is installed ([ADR 0014](../decisions/0014-optional-disease-agent.md)).
- **The keyword fallback matches roster keywords** when the Planner cannot be used, so choose keywords a farmer would write. They match inside words, so `rot` would match `carrot`. Set `keywordOperations` when words alone should select only some of the operations.
