# ADR 0025: Let the cloud propose the plan of a phone-owned turn

Status: **Draft, not agreed. Nothing here is built.** Date: 26 December 2026.

## Context

The new placement policy chooses where the planner runs for each question. In the simulator it uses the cloud planner for 53% of questions and the phone planner for 30%. The other 17% are answered wholly by the cloud ([ADR 0026](0026-cloud-restart.md) covers the rare restarts among them).

The choice matters most when the phone has little battery or memory. With a phone-only planner, all of those questions went wholly to the cloud. Letting the policy choose changed the simulated saving from 19.6% to 31.1% in time and from 24.2% to 40.4% in cloud tokens, at about the same quality.

Today only the phone plans (`_plan` in `assistant_turn.dart`). `AGENTS.md` section 5 says: "Use one local planning inference for phone-owned free-text turns."

## Decision

1. **The cloud may propose a plan; the phone still owns the turn.** The phone checks the plan, places the tasks, runs them and ends the turn. Rules 1 to 5 of `AGENTS.md` section 2 stay as they are.
2. **One more `Planner`.** A cloud planner implements the existing `Planner` interface and returns a `PlannerProposal`. `PlanValidator` treats it exactly like a phone plan. A plan that is not valid never runs.
3. **The planner's site is chosen with the mode, before planning.** The result is stored with the turn: whole question in the cloud, hybrid with a cloud planner, hybrid with a phone planner, or all on the phone. Tasks are still placed later, one by one (rule 7). No model makes this choice.
4. **When it is allowed.** Only in a hybrid turn: the farmer is signed in, has consented and has switched the cloud on, and the phone is online. If the farmer chose phone only, the phone plans.
5. **What is sent.** The question, the language, the date, which inputs are filled, and the operations this turn allows. Location follows the location switch and is rounded to two decimals. A photo is never sent for planning; only the fact that there is one. No earlier messages are sent.
6. **What comes back.** One of: a plan that uses only the operations sent, a request for one missing input, or a decline. Token counts and the server's time come with it. The reply never holds an answer for the farmer.
7. **Emergencies.** The server also says when its safety check found an emergency. The phone then shows fixed safety text of its own, kept in the app, not text written by a model. **The app has no such text today,** so it must be written and checked by a person, in all three languages.
8. **If the cloud plan fails:**
   - *Link or server error:* the policy chooses between waiting to retry and using the phone planner. A sign-in or consent error goes straight to the phone.
   - *Plan not valid:* it is not sent again. The phone plans once.
   - *The phone cannot run its planner:* use the keyword plan, else ask the farmer to say it another way.
9. **At most one phone planning call per turn,** as today.
10. **The record.** The turn stores who planned it (cloud model, phone model or keywords), the time, the tokens and any failure code.

## Change to `AGENTS.md`, section 5

> Use one planning inference for phone-owned free-text turns, on the phone or, in a hybrid turn, in the cloud. If the cloud plan fails or is not valid, one phone planning inference may follow. Ask for a compact proposal of specialist operations and their input references. The Plan Validator checks every proposal in the same way.

The rest of that paragraph stays.

## Other choices

- **Planner only on the phone.** Simpler and keeps the old rule. In the simulator it saves clearly less, and less than a simple fixed split with a cloud planner.
- **Planner always in the cloud.** Also simple. The fixed split that does this saved 27.4% in time and 29.2% in tokens, less than letting the policy choose.
- **The cloud plans and also runs the tasks.** That would hand over the turn, which rules 1 and 2 do not allow.

## Consequences

- The question leaves the phone whenever the cloud plans, even if every task then runs on the phone. The text beside the switch must say so.
- The server needs a plan-only endpoint. Its planner is now a step inside the chat graph, and it names an agent and a question in words, not the phone's operations. The full-agent operations, which also take a question in words, make this easier.
- The server's planner also corrects its own plan after the model call, for example when a task is missing. The endpoint must keep those steps, or the measured planner quality does not apply.
- This changes [ADR 0022](0022-cloud-tasks.md), which never chooses cloud mode and always takes the cloud first. If the new policy is adopted, the proposed [ADR 0019](0019-turn-router.md) is not needed.

## Not known yet

- All savings above are **simulated**. This version was chosen after seeing the results of the phone-only planner.
- The simulator does not include cloud plans that fail the phone's check. The real rate must be measured.
- In normal conditions the simulated policy is slower than the fixed split (16.9% against 30.0% faster than all-cloud).

## Tests needed

- A cloud plan with an unknown operation, a wrong input, a cycle or a duplicate id is rejected.
- A reply for another turn is rejected.
- Phone only, signed out or no consent: nothing is sent.
- The link drops before, during and after the request.
- The cloud plan fails and the phone planner cannot run.
- A photo or an exact location never appears in the request.
