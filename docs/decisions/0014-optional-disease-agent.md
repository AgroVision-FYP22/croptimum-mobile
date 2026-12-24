# ADR 0014: the disease agent is optional and changes no prompt while absent

Status: implemented and connected in the app, off until its files are installed. Date: 24 December 2026.

## Context

The disease workers were written for the older `AgentRegistry` and never joined the workflow. Their model and knowledge pack are not in the repository. The Planner's prompt was measured without this agent, and any change to it needs a new measurement.

The other agents are always declared, installed or not, so that the prompt never changes between two phones. Doing that here would change the measured prompt now, for an agent nobody can run yet.

## Decision

1. **Absent means undeclared.** `defaultRegistrations(disease: ...)` adds the agent, always last. `declaredOperations` does not list it. `declaredOperationsFor(registrations)` does once it is registered. A test pins the digests of the three Planner prompts from before this change.
2. **Two operations, one Planner label.** `disease.lookup` takes the `disease` line that the trained list already has, word for word, so that prompt is the same with the agent too. `disease.identify` has no label.
3. **The pack is required, the photo model is not.** The pack says which disease a label means. Without the model the agent still answers named diseases and says that the photo was not checked.
4. **The existing workers stay.** `DiseaseTaskRunner` wraps them, so the photo gate and the checks on the pack are unchanged.
5. **A disease name is read by fixed rules from the question.** The pack finds a name from any of its words, so the reader accepts a match only when the words name a disease, and otherwise says that no name was found. It would rather miss a name than invent one.
6. **Keywords select only the lookup.** An agent may now limit what its keywords select (`AgentRegistration.keywordOperations`). Otherwise naming a disease would ask the farmer for a photo.
7. **A result that names a disease is bound to the gate.** The Judge view has `accepted` only when the photo supports one answer.

## Consequences

- The default whole-plan prompt gains two lines when the agent is present. **Its accuracy must be measured again before the agent is switched on for farmers.**
- With the trained list (not the default mode), choosing `disease` runs the lookup, even with a photo attached.
- In the keyword fallback, a photo selects both `pest.identify` and `disease.identify`, and both may name something.
- The crop comes from the soil pack's crop names, so without that pack no crop is read and the disease agent asks for one.
- `registerDiseaseWorkers` stays until the developer check in `apps/mobile/test/disease_check` no longer uses it.

What files are needed: [disease agent guide](../../packages/croptimum_agents/lib/src/disease/README.md).
