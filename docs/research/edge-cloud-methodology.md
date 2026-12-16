# Croptimum Edge-Cloud Orchestration Methodology: Mode Resolution and Task Placement

Adopted with the changes recorded in ADR 0003 (operation names, task limit, Mobile-mode escalation, storage).

Dec 12, 2026 · @Randeepa

Croptimum decides where each turn and each task runs in two stages. The Execution Mode Resolver picks the turn's mode (Mobile, Hybrid or Cloud) before planning. Then, inside every mobile-owned turn, the Placement Policy chooses a mobile or cloud implementation for each task by searching over all remaining tasks of the validated task graph within energy, data, latency and quality limits. It re-plans whenever device or network state changes. This document gives the research methodology (Part A) and the implementation specification (Part B) for both stages.

# Part A: Research methodology

## A1. Scope and position in the architecture

This methodology covers the two placement decisions in the Croptimum architecture (Sections 3.2, 5.4 and 10.2 of the architecture spec). It does not cover how plans are generated, how the Workflow Executor tracks state, or how the KV cache is managed. It only reads signals from those components.

| Decision | Component | When | Decides | Does not decide |
| --- | --- | --- | --- | --- |
| Mode | Execution Mode Resolver | Once, before the turn starts and before planning | Mobile, Hybrid or Cloud, and therefore turn ownership | Individual task placement |
| Placement | Placement Policy (inside the Workflow Executor) | Whenever tasks become ready, and on re-plan events, in mobile-owned turns only | Which registered implementation (local or cloud) runs each task | What tasks exist (Planner), when to dispatch (Executor), cache actions (KV Cache Controller) |

&#91;embedded content: decision flow · mode once per turn, placement per event\]

The Mode Resolver decides once, before planning. In mobile-owned turns, the Placement Policy runs again whenever results land or the Resource Monitor reports a change, and commits only the tasks that are ready.

**Boundaries with other components**

- **Resource Monitor:** an observer. It supplies a `ResourceSnapshot` and change events; it never decides.
- **Planner:** proposes the validated task graph. The Placement Policy treats the graph as given and never adds or removes tasks.
- **Agent Registry:** supplies, for each task, the set of compatible implementations and their declared sites and resource requirements. Placement chooses among these only.
- **KV Cache Controller:** exposes read-only cache state (for example, whether a warm session exists for a prefix). Placement uses it to estimate local latency; it never evicts or retains cache entries.
- **Workflow Executor:** asks the Placement Policy for decisions, applies them, and reports task completions and failures back as re-plan events.

**Constraints inherited from the architecture**

1. Each turn has one coordinator. In Cloud mode the Cloud Orchestrator owns the turn and the mobile Placement Policy does not run.
2. No mid-turn ownership transfer. In a mobile-owned turn the cloud only executes delegated tasks as a worker.
3. A change to a materially different mode needs the user's fallback consent unless automatic fallback is enabled.
4. Every placement decision is logged.
5. Cached data must never be presented as live. Freshness rules therefore act as placement constraints.

In **Mobile** mode the Placement Policy still runs, but with every cloud implementation marked infeasible. In **Hybrid** mode it chooses freely among local and cloud implementations.

## A2. Design rationale

Each design choice is taken from prior work where possible. The novelty is the combination: per-task placement for **specialist agents** in a validated DAG, solved with **lookahead over the remaining graph**, using **live device state** (battery, thermal state, memory, link quality) at every decision, and degrading safely when the cloud is lost mid-turn **without transferring ownership**. No surveyed system does all four.

| Design choice | Why | Prior work it builds on |
| --- | --- | --- |
| Place per task, decided when tasks become ready | Per-query routing is too coarse for a multi-agent turn; parts of a turn differ in difficulty and data needs | HybridFlow (per-subtask DAG routing); Hera and EC²-Bench (per-step routing for agents) |
| Treat the task graph as revealed and re-evaluated online | Results, failures and Judge revisions change what remains | HexAGenT (online-revealed workflow DAG) |
| External, deterministic placement function (not the SLM) | Small edge models benefit more from external routing; the architecture forbids SLM routing | EC²-Bench findings; architecture Sections 5.4, 8.1 |
| Feasibility gates before scoring | Infeasible options must never be chosen, however cheap | TST 2026 multi-agent routing (quality and data-location filters); SWARM-LLM (WAN and budget gates) |
| Constrained objective with budgets, not only weights | Budgets come from requirements and are guaranteed; fewer parameters to tune | HybridFlow and DoT (budgeted knapsack / Lagrangian view) |
| Lookahead over all remaining tasks | Greedy per-task choices ignore downstream effects (model switches, energy left for later tasks); small graphs make exact search cheap | New for edge–cloud agent placement; receding-horizon control |
| Long-run energy and data budgets via virtual queues | Per-turn budgets alone allow drift over a day | Lyapunov drift-plus-penalty (TST 2026, Splitwise) |
| Quality estimates from offline priors plus calibrated runtime confidence | Uncalibrated classifier scores are not probabilities (architecture 8.2) | CARGO, SWARM-LLM, EC²-Bench (confidence and agreement signals) |
| Device state at every decision | Throttling, low battery and memory pressure change local cost sharply | Gap noted by TMO, HERA and the Yuan et al. survey |
| Degrade locally on connectivity loss, no ownership transfer | Required by architecture Section 3.3; mid-turn loss is largely unexplored in the literature | Yuan et al. survey (fault tolerance as an open challenge) |
| Learned comparison: contextual bandit | Light, explainable learning baseline trained from the same logs | TMO (RL routing) as the heavier reference |

## A3. Problem formulation

Placement is a constrained assignment problem over the tasks of the current turn that have not yet started. It is solved again at every decision epoch, and only the decisions for tasks that are ready now are committed.

**Sets and variables**

- G = (V, E): the validated task graph of the turn. An edge (j, i) means task i needs task j's result.
- t: a decision epoch, meaning a moment when the Executor asks for placements (tasks became ready, or a re-plan event fired).
- R\_t ⊆ V: remaining tasks at epoch t (pending or ready). Running and completed tasks are fixed.
- K\_i: implementations of task i returned by the Agent Registry (for example, local Disease Agent, cloud Disease Agent).
- x\_i ∈ K\_i: the implementation chosen for task i. A plan X assigns one implementation to every task in R\_t.
- s\_t: the resource snapshot at epoch t (battery, charging, thermal state, memory, link, metering).

**Per-option estimates**, for each task i and implementation k, computed as described in A4:

| Symbol | Meaning | Unit |
| --- | --- | --- |
| L\_ik | Expected execution latency, including transfer and model load or switch time | s |
| E\_ik | Expected device energy, including radio energy for cloud calls | J |
| D\_ik | Expected bytes on a metered link | KB |
| q\_ik | Expected result quality, from 0 to 1 | score |
| P\_ik | Whether the option exposes sensitive fields to the cloud | 0 or 1 |

**Plan completion time.** Tasks can run in parallel, so total latency is not a sum. T(X) is the makespan obtained by simulating the plan as a list schedule over the DAG, with one queue per execution lane: local SLM (capacity 1), local vision (1), local deterministic workers (c\_L) and cloud (c\_C). Model-switch costs are added when consecutive tasks on the SLM lane need different models or sessions.

**Objective.** Minimise normalised completion time plus a quality-loss penalty:

```latex
\min_{X}\; \frac{T(X)}{T_{\mathrm{ref}}} \;+\; w_Q \sum_{i \in R_t} \omega_i \bigl(1 - q_{i,x_i}\bigr)
```

Here ω\_i is the task's criticality from the Registry (for example, higher for the Judge and Disease tasks) and w\_Q is the only tuned weight.

**Constraints**

```latex
\begin{aligned}
&\text{(C1) Feasibility:} && x_i \in F_i(s_t) \subseteq K_i \\
&\text{(C2) Energy budget:} && \textstyle\sum_{i \in R_t} E_{i,x_i} \le B^{E}_t \\
&\text{(C3) Data budget:} && \textstyle\sum_{i \in R_t} D_{i,x_i} \le B^{D}_t \\
&\text{(C4) Deadline:} && \tau_t + T(X) \le \Delta \\
&\text{(C5) Quality floor:} && q_{i,x_i} \ge q^{\min}_i \\
&\text{(C6) Privacy:} && P_{i,x_i} = 0 \;\text{ where the user's sharing policy forbids it}
\end{aligned}
```

F\_i(s\_t) is the set left after the feasibility gates (A6), τ\_t is the time already spent in the turn, and Δ is the turn deadline, if one is set.

**Budgets.** The per-turn budgets come from device state and from long-run virtual queues, so that overspending in earlier turns tightens later ones:

```latex
B^{E}_t = \max\!\bigl(B^{E}_{\min},\; \beta_E(b, c, \theta) - \kappa_E\, Q^{E}_n\bigr) - E^{\text{spent}}_{\text{turn}}, \qquad Q^{E}_{n+1} = \max\bigl(Q^{E}_n + E_n - \bar{E},\, 0\bigr)
```

β\_E maps battery level b, charging state c and thermal state θ to a base energy allowance. Q^E\_n is the energy-debt queue after turn n, Ē is the target average energy per turn, and κ\_E controls how quickly debt tightens the budget. The data budget B^D\_t is built the same way from the user's data-saver setting and a daily allowance.

**Search size.** Plan validation caps the graph at N\_max tasks, and most tasks have one or two implementations, so the number of plans is at most the product of |K\_i|, about 2^N\_max. With N\_max = 10 that is 1,024 plans. Exact search with pruning (A6) is cheap on a phone.

## A4. Signals and estimates

The policy uses two kinds of input. **Observed signals** are read from the Resource Monitor, the KV Cache Controller and the Evidence Manager. **Estimates** are predicted from per-device profiles plus running averages. Estimates use the mean in the objective and a conservative 90th-percentile value in the deadline and budget checks, so that ordinary variation does not break a constraint.

**Observed signals**

| Signal | Source | How it is obtained on the phone | Used for |
| --- | --- | --- | --- |
| Battery level, charging state, battery-saver flag | Resource Monitor | `battery_plus` | Energy budget β\_E; gate at critical level |
| Thermal state and headroom | Resource Monitor | Platform channel: Android `PowerManager` thermal status and headroom, iOS `ProcessInfo.thermalState` | Gate at severe; slows local rates in estimates |
| Available memory, low-memory flag | Resource Monitor | Platform channel: Android `ActivityManager.MemoryInfo`, iOS `os_proc_available_memory` | Gate: model + KV cache must fit |
| Connectivity, metered flag | Resource Monitor | `connectivity_plus`; Android `isActiveNetworkMetered` | Gate for cloud; data budget |
| Link RTT, failure rate, bandwidth | Resource Monitor (probe) | Timed request to the Cloud Gateway health endpoint; EWMA of recent transfers | Cloud latency; link-quality gate |
| Warm SLM session or prefix | KV Cache Controller (read-only) | Query by model and prefix key | Reduces local prefill estimate |
| Model and knowledge-pack availability | Agent Registry and local stores | File present and verified, model loadable | Gate for local implementations |
| Evidence age | Evidence Manager | Retrieval timestamp of cached data | Freshness gate for live-data tasks |
| User preferences | Settings | Mode preference, fallback consent, data saver, sharing policy | Mode choice; budgets; privacy constraint |

**Estimate models**

- **Local SLM latency:** input tokens ÷ prefill rate + expected output tokens ÷ decode rate + model or session switch time. Rates come from the device profile and are scaled by a thermal factor. A warm KV prefix removes the cached part of the prefill. Input tokens are counted exactly from the task request; expected output tokens come from a per-operation running average.
- **Local vision latency:** profiled time per model and input size, multiplied by the thermal factor.
- **Local deterministic tasks** (tools, FTS5 retrieval): running average per operation.
- **Cloud latency:** RTT + upload bytes ÷ upload bandwidth + server time (running average per operation, reported by the gateway) + download bytes ÷ download bandwidth.
- **Device energy, local:** profiled joules per token (prefill and decode) or per vision inference.
- **Device energy, cloud:** bytes × joules per byte for the current link type, plus a fixed radio "tail" cost per call. Cloud calls are not free on battery.
- **Metered data:** the exact payload size after compression, known before dispatch, plus the expected response size.
- **Quality:** a prior per (operation, implementation) measured offline on the dataset (A8). After a local task runs, its calibrated confidence replaces the prior for the escalation decision (A6). Raw classifier scores are calibrated with temperature scaling, because the architecture warns that a score is not a reliable probability.
- **Privacy exposure:** whether the request payload contains fields tagged sensitive (location, farm or user identifiers, history) and no redaction is applied.

**Normalisation.** Latency is divided by a reference T\_ref (the target turn time, for example 15 s). Energy and data appear only in constraints, so they need no weight. Quality is already between 0 and 1.

## A5. Mode Resolver method

The Mode Resolver runs before the Planner, so it cannot see the task graph. It decides from a cheap, deterministic **request profile** plus the resource snapshot, in three steps: check which modes are feasible, choose one according to the user's preference, and ask for consent if the choice is a material change.

### Request profile (no SLM call)

| Field | How it is derived |
| --- | --- |
| Attachments | Image present, its size after compression |
| Live-data need | Lexicon match on the request (weather, rain, forecast, price, market) and the operations normally triggered by them |
| Context present | Crop, location and growth stage already in the turn context |
| Local coverage | Share of the likely operations that have a ready local implementation (models and knowledge packs present) |
| Fast-path eligible | Whether a deterministic fast path exists for this request type, so no SLM planning is needed |
| History requested | Whether the request refers to previous analyses |

### Step 1: feasibility of each mode

| Mode | Feasible when |
| --- | --- |
| **Cloud** | The link is up, recent probes to the Cloud Gateway succeed, RTT and failure rate are below their limits, and the user's sharing policy allows the request content to leave the device |
| **Hybrid** | The device can plan (fast path, or the SLM fits in memory with its KV cache, thermal state is below severe and battery is above critical or charging) **and** Cloud is feasible |
| **Mobile** | The device can plan **and** local coverage is above a threshold **and** each live-data need is met either by sufficiently fresh cached evidence or by the user accepting clearly flagged cached data |

### Step 2: choice

User preference is one of **Mobile**, **Hybrid**, **Cloud** or **Auto**.

- **A fixed preference that is feasible** is used as is.
- **Auto** chooses in this order:
  1. **Hybrid**, if feasible. The Placement Policy can still put every task locally or every task in the cloud, so Hybrid can match either other mode's task costs. It also keeps the workflow state on the phone, which makes connectivity loss recoverable.
  2. **Cloud**, if Hybrid is infeasible, **or** if on-device planning itself is too costly: the estimated planning energy exceeds the current energy budget, or the thermal state is serious. This saves the phone from running the SLM.
  3. **Mobile**, if it is the only feasible mode.
  4. **None feasible:** the turn is not started. The user is told why (for example "offline and the disease model is not downloaded") and can queue the request.
- **A fixed preference that is infeasible** follows the user's ordered fallback list and takes the first feasible mode.

### Step 3: consent

A change is **material** if it sends data to the cloud that the user's preference would have kept on the device (Mobile → Hybrid or Cloud), or if it lowers capability (Cloud or Hybrid → Mobile, where results may rely on cached evidence). Material changes need consent unless automatic fallback is enabled. A change between Hybrid and Cloud is not material, since both already use the cloud. The prompt states the reason in plain words.

### Output and timing

The resolver returns the mode, the reason codes, and any capability warnings (for example "weather will use data cached 9 h ago"). Mode is fixed for the turn. A new resolution happens only at the next turn, never mid-turn, in line with the single-coordinator rule.

## A6. Placement Policy method

At each decision epoch the policy (1) removes infeasible implementations with gates, (2) searches all plans for the remaining tasks and picks the best one that meets the constraints, (3) commits decisions only for tasks that are ready now, and (4) waits for the next event. This is receding-horizon control: plan the whole remainder, act on the first step, re-plan when the situation changes.

### 6.1 Decision epochs (re-plan triggers)

| Trigger | Example |
| --- | --- |
| Tasks become ready | Plan validated; a dependency completes |
| Task outcome | Task completes, fails, times out, or a cloud call is abandoned |
| Link change | Connectivity lost or restored (after hysteresis); RTT or failure rate crosses a limit |
| Device change | Thermal level rises; battery crosses 20% or 10%; charger connected or removed; low-memory flag |
| Judge REVISE | Invalidated tasks re-enter the remaining set |
| Escalation | A local result's confidence is below its threshold (6.5) |

Outside these triggers no re-planning happens, so the policy adds no overhead while tasks run.

### 6.2 Feasibility gates

An implementation is removed from F\_i(s\_t) if any gate fails:

| Applies to | Gate |
| --- | --- |
| Any | Not permitted by the turn's mode (cloud implementations in Mobile mode); not available in the Registry |
| Local | Required model or knowledge pack missing; peak memory (model + KV cache) above available memory minus a safety margin; thermal state severe or worse for SLM or vision tasks; battery critical and not charging |
| Local, live data | Required evidence is older than the operation's freshness limit, unless the operation allows a flagged cached result |
| Cloud | Link down or not yet re-enabled after hysteresis; RTT or failure rate above limit; payload contains sensitive fields the sharing policy forbids and no redaction is available |

### 6.3 Constrained lookahead search

The search enumerates plans with **branch-and-bound**:

1. Order the remaining tasks topologically, with ready tasks first.
2. Assign implementations one task at a time. After each assignment, check the running energy and data totals. They only grow, so a partial plan that already breaks C2 or C3 is pruned with all its completions.
3. Compute a lower bound for each partial plan: the critical-path time using the fastest feasible option for every unassigned task, plus the smallest quality penalty. If the bound is no better than the best complete plan found so far, prune.
4. For each complete plan, simulate the list schedule to get T(X), check C4 and C5, and score the objective.
5. Break ties by preferring fewer bytes sent, then fewer model switches, then local execution.

With at most about 1,000 plans and pruning, the search is expected to take a few milliseconds on a mid-range phone. This is checked as a metric (A9). If N\_max is ever raised, the same code can switch to a beam search over the best partial plans.

**Commit rule.** Only placements for tasks that are ready now are sent to the Executor. Placements for later tasks are kept as the current plan and reconsidered at the next epoch. To keep explanations stable, a pending task's planned placement is changed only if the new plan improves the objective by at least δ.

### 6.4 When no plan is feasible

Constraints are relaxed in a fixed order, one at a time, until a plan exists:

1. Data budget, unless data saver is on.
2. Energy budget, unless the battery is critical.
3. Deadline.
4. Quality floors of non-critical tasks.

Quality floors of critical tasks (Judge, safety-relevant disease and pest advice) and privacy constraints are never relaxed. If no plan exists even then, the affected tasks are blocked. The Executor waits for the cloud, asks the user, or lets the Judge return ABSTAIN with the limitation. Every relaxation is logged and shown to the user when it changes the answer (for example, cached weather).

### 6.5 Quality escalation (cascade)

For tasks whose local option has a medium quality prior, the plan can place them locally with a planned fallback. When the local task finishes, its calibrated confidence c\_i is compared with a threshold τ\_i:

- c\_i ≥ τ\_i: accept the local result.
- c\_i < τ\_i and a cloud option is feasible within the remaining budgets: re-run the task on the cloud implementation, at most once per task. The local result is kept on the Blackboard as additional evidence.
- In Mobile mode the escalation is a material change, so it needs the user's delegation consent. Without consent the local result is used and marked uncertain.

The expected cost of a possible escalation is included in the search (local cost plus the probability of escalation times the cloud cost). The plan therefore knows when trying locally first is worth it.

### 6.6 Connectivity loss during a mobile-owned turn

Following architecture Section 3.3 (pause, retry, local implementation where permitted, or report):

1. A cloud task that times out, or whose link is lost, is marked failed-remote. The cloud becomes infeasible until the link passes **k consecutive successful probes** (hysteresis).
2. The policy re-plans. If a compatible local implementation is feasible and the Registry or user policy permits local fallback, the task runs locally and its result is labelled with the execution site.
3. Otherwise the task waits and retries with backoff while the link is probed, up to its deadline.
4. Past the deadline the task fails. Downstream tasks stay blocked, and the Judge returns a qualified result or ABSTAIN.
5. **Duplicate protection:** if a late cloud result arrives after the local fallback has started, the task and attempt identifiers decide. The first result validated and committed wins, and the other is logged and discarded.

The cloud timeout is min(remaining deadline, k\_t × the 90th-percentile cloud latency estimate), so a slow link is detected well before the deadline.

### 6.7 Judge revisions

Invalidated tasks re-enter the remaining set and are placed again. A REVISE issue can carry a placement hint that becomes a constraint for the rerun. **Stale evidence** removes options whose evidence is too old. **Insufficient capability** raises the task's quality floor, which usually forces the cloud implementation. The bounded revision budget belongs to the Executor.

### 6.8 Cloud-owned turns

In Cloud mode the mobile Placement Policy does not run. If the link drops, the turn stays owned by the cloud and is suspended. The app fetches the result by turn identifier on reconnection. If the user wants an answer now, the app can offer a **new** mobile-owned turn. That is a separate turn, not an ownership transfer (see B8, assumption 1).

### 6.9 Explanations

Each decision records the binding constraint (for example "energy budget" or "link down"), the chosen plan's estimates, and the runner-up option with its cost difference. These feed both the decision log and short user-facing notes such as "Weather ran in the cloud for fresh forecast data".

## A7. Learned baseline: contextual bandit placement

The bandit answers one research question: does a policy that **learns** placement from logged outcomes beat a policy that **plans** with explicit estimates and constraints? It uses the same gates as the main method, so both are compared on safe decisions only.

**Formulation**

- **Decision:** one task at a time, when it becomes ready (no lookahead).
- **Arms:** the feasible implementations of the task after gating (usually local and cloud).
- **Context vector** z: the resource snapshot (battery, charging, thermal level, free memory, link type, RTT, metered), the task's operation as a one-hot code, input size, whether a KV prefix is warm, the turn's elapsed time, and the remaining energy and data budgets.
- **Reward:** the same score used to evaluate the main policy, measured after the task finishes:

```latex
r = w_Q\, q - \frac{L}{T_{\mathrm{ref}}} - \lambda_E \frac{E}{\bar{E}} - \lambda_D \frac{D}{\bar{D}}
```

**Algorithm: LinUCB.** For each arm a, keep a linear reward model with parameters θ\_a. Choose the arm with the highest optimistic estimate:

```latex
a^{*} = \arg\max_{a}\; \hat{\theta}_a^{\top} z \;+\; \alpha \sqrt{z^{\top} A_a^{-1} z}
```

A\_a is the arm's design matrix and α controls exploration. It is cheap (a small matrix update per decision) and can run on the phone.

**Training.** The bandit is first trained offline in the replay simulator (A8) on the validation split, with exploration turned off at test time. Optionally, it then keeps learning online in the app, with a small α.

**What it cannot do (by design).** It has no lookahead and no hard budget guarantee. Budget pressure enters only through the reward penalties. The comparison therefore isolates the value of planning and constraints over learning alone.

## A8. Dataset, replay simulator and parameter calibration

All tuning and most comparisons run offline, by replaying logged executions in a simulator. Only the final confirmation runs live on phones. The dataset records every task of every query on **both** the local and the cloud implementation, so the simulator never has to guess what an unchosen option would have done.

### 8.1 Dataset

| Part | Contents | Size |
| --- | --- | --- |
| Query set | Farmer request text, optional leaf image, context (crop, location, stage), request class, difficulty, human-checked reference answer | 150–300 queries |
| Execution logs | For each query, the validated task graph, and for every task and every implementation: TaskResult, latency, device energy, bytes, cloud tokens, confidence signals, Judge outcome, and a quality score against the reference | One run per implementation per device |
| Device profiles | Per phone: prefill and decode rates, joules per token, vision inference time and energy, model load and switch times, peak memory, slowdown vs thermal level | 2–3 phones (low, mid, flagship) |
| Network profiles | RTT, bandwidth and loss for good wifi, 4G, weak 3G, and a drop at a fixed point in the turn; one real rural trace if possible | 4–5 profiles |

**Sources:** PlantVillage, IP102 and field photos for images; Department of Agriculture guides and Plantwise for reference answers; at least 20 real questions from extension officers or farmers; LLM-written variations, each checked by a person.

**Quality labels:** a Gemini judge scores each result against the reference (an LLM-as-judge rubric with a fixed 1–10 scale), and a human-checked subset measures the judge's agreement. Classifier outputs are also scored directly against ground-truth labels.

**Split:** about 30% validation (tuning only) and 70% test (final results only).

### 8.2 Replay simulator

A Python simulator that runs the **same decision code** as the app (ported, with shared test vectors, B7). For a given policy and scenario (device profile, network profile, starting battery, drop events) it:

1. Loads a query's task graph and starts the turn.
2. At each epoch, builds the resource snapshot and the estimates that the app would have, from the profiles and running averages only, never from the logged outcomes.
3. Calls the policy and takes the chosen implementation's **logged** outcome: latency, energy, bytes, quality.
4. Advances the clock, drains the battery, applies events, and re-plans.
5. Records per-turn totals and the final quality.

The separation in step 2 is essential: the policy decides on predictions but is scored on real outcomes, as it would be in the app.

### 8.3 Parameters to calibrate

On the validation split, using grid search (and Optuna if the grid is too large):

- the quality weight w\_Q, and task criticalities ω\_i;
- the budget maps β\_E and β\_D, targets Ē and D̄, and queue gains κ\_E and κ\_D;
- escalation thresholds τ\_i, and confidence calibration temperatures;
- link limits, hysteresis k, timeout factor k\_t, and plan-inertia δ;
- the bandit's α and reward penalties.

**Selection rule:** among settings with no budget violations and median turn latency within target, pick the highest mean quality, preferring a setting whose neighbours score almost as well (stable optimum). Report a one-at-a-time sensitivity analysis for each parameter.

## A9. Evaluation design

The evaluation tests whether lookahead placement with live device state gives better quality per unit of latency, energy and data than simpler policies, while keeping budgets and surviving connectivity loss. Results are reported on the test split, first in the replay simulator across all scenarios, then live on phones for a subset.

### 9.1 Hypotheses

| ID | Hypothesis |
| --- | --- |
| H1 | At equal or better quality, lookahead placement uses less latency, energy and data than greedy per-task placement |
| H2 | Lookahead placement dominates always-mobile and always-cloud on the quality–cost trade-off across scenarios |
| H3 | Lookahead placement never exceeds the per-turn energy and data budgets, and the virtual queues keep long-run averages near their targets |
| H4 | With a mid-turn link drop, more turns finish with a valid (possibly qualified) answer than with static policies |
| H5 | The planning policy matches or beats the contextual bandit, with fewer budget violations |
| H6 | Placement overhead is under 10 ms per epoch and monitoring costs under 1% of battery per hour of use |

### 9.2 Policies compared

| Policy | Description |
| --- | --- |
| Always-mobile | Every task on its local implementation (Mobile mode) |
| Always-cloud | Every task on its cloud implementation (Hybrid with local disabled) |
| Static rules | Hand-set thresholds, e.g. cloud if battery < 20% or the image task, local if offline |
| Fixed roles | Each agent always in one place (EcoAgent / PAAC style), local fallback when offline |
| Greedy weighted cost | Gates, then the lowest weighted cost per ready task, no lookahead (tuned weights) |
| Contextual bandit | A7 |
| **Lookahead (proposed)** | A6 in full |

### 9.3 Scenarios

A grid of device profile (low, mid, flagship) × network (wifi, 4G, weak 3G, offline, drop at task k) × starting battery (90% charging, 50%, 15% with battery saver) × thermal start (cool, after 10 back-to-back turns) × request class.

### 9.4 Metrics

These extend the evaluation items listed in architecture Section 19.

| Metric | Definition |
| --- | --- |
| Turn latency | Median and 95th percentile time to final result |
| Device energy per turn | Joules, from profiles in simulation; power meter or BatteryManager on phones |
| Metered data per turn | KB sent and received on metered links |
| Cloud cost | Tokens and USD per turn |
| Answer quality | Judge-rubric score vs reference; Judge PASS rate; classifier accuracy |
| Evidence quality | Share of claims with fresh, attributed evidence |
| Task success | Share of tasks completed without failure |
| Completion under disconnection | Share of turns with a valid or qualified answer when the link drops |
| Budget violations | Turns exceeding energy or data budgets; long-run deviation from targets |
| SLM calls | Number of local SLM inferences per turn |
| Placement overhead | Search time per epoch; epochs per turn |
| Decision churn | Planned placements changed per turn |
| Consent prompts | Material-change prompts per 100 turns |

### 9.5 Ablations

Each removes one component of the proposed policy: no lookahead (greedy commit), no re-planning on events, no virtual queues, no escalation cascade, no thermal input, no link hysteresis, and uncalibrated confidence. Sensitivity to estimate error is tested by adding ±10% and ±25% noise to latency and energy estimates, since HexAGenT reports that scheduler gains depend on estimate accuracy.

### 9.6 Statistics

Each scenario is run across all test queries. Compare policies with paired tests on per-query differences (Wilcoxon signed-rank), report 95% confidence intervals, and plot quality against latency and against energy as trade-off curves, one point per policy.

# Part B: Implementation specification

## B1. Components, interfaces and data contracts

The Mode Resolver and Placement Policy are pure decision functions: given a snapshot and context, they return a decision and its explanation, with no side effects. This keeps them unit-testable and lets the replay simulator run the same logic. All I/O (monitoring, logging, dispatch) stays in the surrounding components.

| Module | Role | Lives in |
| --- | --- | --- |
| `ExecutionModeResolver` | A5 | Mobile module called by the Chat Repository before a turn |
| `PlacementPolicy` | A6 search and commit rule | Subcomponent of the Workflow Executor |
| `CostEstimator` | A4 estimate models | Used by both; reads `ProfileStore` |
| `FeasibilityGates` | A6.2 gates | Used by both |
| `BudgetManager` | Per-turn budgets and virtual queues (A3) | Persists queue state in SQLite |
| `ProfileStore` | Device profiles and running averages | SQLite |
| `DecisionLogger` | Writes decision records (B2) | SQLite; exported for analysis |
| `BanditPolicy` | A7 baseline, same interface as `PlacementPolicy` | Switchable by configuration |

### Core types (illustrative Dart)

```dart
enum ExecutionMode { mobile, hybrid, cloud }
enum ModePreference { mobile, hybrid, cloud, auto }
enum ExecutionSite { local, cloud }
enum ThermalLevel { none, light, moderate, severe, critical, emergency, shutdown }
enum LinkState { up, degraded, down, recovering }

class ResourceSnapshot {
  final DateTime takenAt;
  final double batteryLevel;          // 0..1
  final bool charging;
  final bool batterySaver;
  final ThermalLevel thermal;
  final double? thermalHeadroom;      // Android only, null if unavailable
  final int availableMemoryBytes;
  final bool lowMemory;
  final LinkState link;
  final bool metered;
  final double rttMsEwma;
  final double failureRateEwma;
  final double upKbpsEstimate;
  final double downKbpsEstimate;
  const ResourceSnapshot({/* ... */});
}

class RequestProfile {
  final bool hasImage;
  final int imageBytes;
  final Set<String> liveDataNeeds;    // e.g. {'weather.forecast'}
  final bool contextComplete;
  final double localCoverage;         // 0..1
  final bool fastPathEligible;
  final bool historyRequested;
  const RequestProfile({/* ... */});
}

class ModeDecision {
  final ExecutionMode? mode;          // null = no feasible mode
  final bool needsConsent;
  final List<String> reasonCodes;     // e.g. ['link_down', 'pref_infeasible']
  final List<String> capabilityWarnings;
  const ModeDecision({/* ... */});
}

class ImplementationOption {
  final String taskId;
  final String implementationId;
  final ExecutionSite site;
  final OptionEstimate estimate;      // mean and p90 latency, energy, bytes, quality
  final bool exposesSensitiveData;
  const ImplementationOption({/* ... */});
}

class PlacementContext {
  final String turnId;
  final ExecutionMode mode;
  final TaskGraphView graph;          // read-only view from the Dependency Engine
  final Set<String> readyTaskIds;
  final Set<String> fixedTaskIds;     // running or completed
  final Map<String, List<ImplementationOption>> options;
  final ResourceSnapshot snapshot;
  final Budgets budgets;              // remaining energy, data, deadline
  final PlacementPlan? previousPlan;  // for plan inertia
  final ReplanTrigger trigger;
  const PlacementContext({/* ... */});
}

class PlacementDecision {
  final String taskId;
  final String implementationId;
  final ExecutionSite site;
  final bool escalationPlanned;
  final double? escalationThreshold;
  const PlacementDecision({/* ... */});
}

class PlacementPlan {
  final String planId;
  final List<PlacementDecision> commitNow;    // ready tasks only
  final Map<String, PlacementDecision> tentative;
  final PlanEstimate estimate;                // makespan, energy, bytes, objective
  final List<String> relaxedConstraints;
  final String bindingConstraint;
  final List<String> blockedTaskIds;
  const PlacementPlan({/* ... */});
}
```

### Interfaces

```dart
abstract interface class ExecutionModeResolver {
  ModeDecision resolve(
    RequestProfile profile,
    UserExecutionSettings settings,   // preference, fallback list, auto-fallback flag
    ResourceSnapshot snapshot,
  );
}

abstract interface class PlacementPolicy {
  PlacementPlan plan(PlacementContext context);

  /// Called when a local result is ready for a task placed with escalation.
  EscalationDecision onLocalResult(
    PlacementContext context,
    String taskId,
    double calibratedConfidence,
  );
}
```

**Execution model.** The Executor builds a `PlacementContext` at each trigger and calls `plan` on a background isolate if the remaining set is large. It dispatches `commitNow` and passes the plan to `DecisionLogger`. The policy never dispatches, retries or writes to the Blackboard itself.

## B2. Registry metadata, profile store and decision log

Placement needs three stores: the Registry's placement metadata per implementation, the per-device profile store, and the decision log. Field names below are proposals to settle with the Registry and Blackboard schemas (architecture Section 19, items 2 and 4).

### Registry placement metadata (per implementation)

```json
{
  "implementationId": "disease.classify.local.v1",
  "agentId": "disease",
  "operation": "classify_leaf_image",
  "site": "local",
  "lane": "vision",
  "requires": { "models": ["leaf-cnn-int8-v3"], "knowledgePacks": [] },
  "peakMemoryBytes": 180000000,
  "criticality": 0.9,
  "qualityPrior": 0.78,
  "minQuality": 0.6,
  "escalation": { "allowed": true, "toImplementation": "disease.classify.cloud.v1" },
  "freshness": null,
  "localFallbackAllowed": true,
  "sensitiveInputs": ["location"],
  "redactionAvailable": true,
  "costModel": { "kind": "vision", "profileKey": "leaf-cnn-int8-v3" }
}
```

For live-data operations, `freshness` holds the maximum evidence age and whether a flagged cached result is acceptable, for example `{ "maxAgeHours": 6, "cachedAllowedWithFlag": true }`.

### Profile store (SQLite)

| Table | Key | Fields |
| --- | --- | --- |
| `device_profile` | device model, model id | prefill tok/s, decode tok/s, J per token (prefill and decode), load ms, switch ms, peak RSS, thermal slowdown factors per level |
| `vision_profile` | device model, model id | ms and J per inference by input size, thermal factors |
| `op_stats` | implementation id | EWMA and p90 of latency, server time, output tokens, response bytes; sample count |
| `link_stats` | link type | EWMA RTT, failure rate, up and down kbps, J per byte, tail J per call |
| `budget_queues` | resource (energy, data) | queue value Q, last update, daily totals |
| `calibration` | implementation id | temperature, τ threshold |

Device profiles are seeded from the profiling harness and updated with EWMAs (α about 0.2) from real runs.

### Decision log record

```json
{
  "turnId": "t-2026-12-12-0042",
  "epoch": 3,
  "trigger": "link_down",
  "mode": "hybrid",
  "policy": "lookahead-v1",
  "snapshot": { "battery": 0.41, "charging": false, "thermal": "moderate",
                "link": "down", "rttMs": null, "metered": true, "availMemMb": 1450 },
  "budgets": { "energyJ": 38.0, "dataKb": 420, "deadlineS": 22.5 },
  "plansEvaluated": 64,
  "searchMs": 2.7,
  "commitNow": [{ "taskId": "synth-1", "implementationId": "synth.local.v1", "site": "local" }],
  "tentative": [{ "taskId": "judge-1", "implementationId": "judge.cloud.v1", "site": "cloud" }],
  "estimate": { "makespanS": 9.8, "energyJ": 21.4, "dataKb": 30, "objective": 0.91 },
  "bindingConstraint": "feasibility:cloud_link_down",
  "relaxed": [],
  "runnerUp": { "delta": 0.12, "differsOn": ["synth-1"] },
  "outcomes": []
}
```

Outcomes (actual latency, energy, bytes, confidence, Judge result) are appended when each task finishes. This record is the input to the bandit, to recalibration, and to the analysis in A9.

## B3. Algorithms

Three procedures: resolve the mode, plan placement with branch-and-bound, and run the re-plan loop inside the Executor. The pseudocode follows A5 and A6.

### Algorithm 1: ResolveMode

```text
input: profile, settings, snapshot
canPlan  := profile.fastPathEligible
            or (slmFits(snapshot) and snapshot.thermal < SEVERE
                and (snapshot.batteryLevel > CRITICAL or snapshot.charging))
cloudOK  := snapshot.link == UP and rttOK(snapshot) and failOK(snapshot)
            and sharingPolicyAllows(profile)
hybridOK := canPlan and cloudOK
mobileOK := canPlan and profile.localCoverage >= COVERAGE_MIN
            and liveNeedsSatisfiedLocally(profile, settings)

feasible := {m | mOK}
if settings.preference == AUTO:
    if hybridOK and not planningTooCostly(snapshot): mode := HYBRID
    elif cloudOK:                                    mode := CLOUD
    elif mobileOK:                                   mode := MOBILE
    else:                                            return NoMode(reasons)
elif settings.preference in feasible:
    mode := settings.preference
else:
    mode := first m in settings.fallbackOrder with m in feasible
    if mode is none: return NoMode(reasons)

needsConsent := isMaterial(settings.preference, mode) and not settings.autoFallback
return ModeDecision(mode, needsConsent, reasons, warnings)
```

### Algorithm 2: PlanPlacement (branch-and-bound)

```text
input: ctx (remaining tasks R, options, snapshot, budgets, previousPlan)
for each task i in R:
    F[i] := [k in ctx.options[i] if passesGates(k, ctx)]
    if F[i] is empty: mark i blocked; remove i and its descendants from R

order := topologicalOrder(R, readyFirst = true)
best  := none
relaxed := []

loop:
    best := search(order, index = 0, partial = {}, energy = 0, bytes = 0)
    if best != none: break
    next := nextRelaxation(relaxed, ctx)      // data -> energy -> deadline -> non-critical floors
    if next == none: return Plan(blocked = R, relaxed)
    relaxed.append(next)

apply plan inertia: for pending (non-ready) tasks keep previousPlan's choice
    unless best improves the objective by >= DELTA
return Plan(commitNow = best restricted to ready tasks,
            tentative = the rest, relaxed, bindingConstraint(best), runnerUp)

function search(order, index, partial, energy, bytes):
    if energy > budgets.energy or bytes > budgets.data: return none   // prune
    if lowerBound(partial, order[index:]) >= objective(best): return none
    if index == len(order):
        T := simulateListSchedule(partial)                 // lanes, switch costs
        if elapsed + T.p90 > budgets.deadline: return none
        if any quality floor broken: return none
        return partial with objective(T, quality)
    i := order[index]
    for k in F[i] sorted by heuristic (cheapest first):
        candidate := search(order, index + 1, partial + {i: k},
                            energy + E[i][k], bytes + D[i][k])
        best := better(best, candidate)
    return best
```

`lowerBound` uses the critical path with the fastest feasible option for every unassigned task, plus the minimum possible quality penalty. Options with planned escalation use expected cost: local cost + P(escalate) × cloud cost.

### Algorithm 3: Re-plan loop (inside the Workflow Executor)

```text
on trigger t for turn u:
    if u.mode == CLOUD: return                       // cloud-owned, not placed here
    ctx := buildContext(u, monitor.snapshot(), budgetManager.forTurn(u), t)
    plan := placementPolicy.plan(ctx)
    log(plan, ctx)
    for d in plan.commitNow: dispatch(d)
    for b in plan.blocked: executor.handleBlocked(b) // wait, ask user, or Judge ABSTAIN

on local result r with escalation planned:
    e := placementPolicy.onLocalResult(ctx, r.taskId, calibrate(r.confidence))
    if e == ESCALATE and (u.mode == HYBRID or consent(u, "delegate")):
        commit r as evidence; dispatch cloud implementation (attempt + 1)
    else: commit r (marked uncertain if below threshold)

on cloud failure f for task i:
    monitor.reportFailure(); markFailedRemote(i)
    trigger("task_outcome")                          // re-plan: local fallback or wait
```

## B4. Resource-monitoring policy for placement

The Resource Monitor stays an observer (architecture 10.1). It samples only what placement needs, mostly through OS events, and turns raw changes into a small set of re-plan triggers. Idle cost should stay well under 1% battery per hour (H6).

| Signal | Collection | Rate | Event raised to the Executor |
| --- | --- | --- | --- |
| Battery level, charging, saver | `battery_plus` stream + read at each epoch | OS events | Crossing 20% or 10%; charger connected or removed; saver toggled |
| Thermal level | Platform channel listener (Android thermal status listener, iOS thermal-state notification) | OS events; headroom polled every 5 s only while a local SLM or vision task runs | Level rises to moderate or above; level falls by two steps |
| Memory | Platform channel read | At each epoch and before each local model load | Low-memory flag set |
| Connectivity, metered | `connectivity_plus` stream | OS events | Interface change (triggers an immediate probe) |
| Link probe | Small timed request to the gateway health endpoint | Every 15 s while a hybrid turn is active and the link is degraded or recovering; every 60 s otherwise during active use; none when the app is idle | Link down after 2 failures; up after k = 3 consecutive successes; RTT or failure rate crossing limits |
| Transfer stats | Measured on every real cloud call | Per call | Updates EWMAs, no event |

**Link state machine.** UP → DEGRADED when the RTT or failure-rate EWMA crosses its limit. UP or DEGRADED → DOWN after 2 consecutive failures or an interface loss. DOWN → RECOVERING on the first successful probe. RECOVERING → UP after k consecutive successes. The cloud is feasible only in UP, and in DEGRADED for tasks whose deadline still fits the 90th-percentile estimate.

**Debounce.** Events of the same type within 2 s are merged into one trigger, so a flapping signal cannot cause a burst of re-plans.

## B5. Failure and fallback behaviour

Each case lists what placement does. Retries, idempotency and state transitions stay with the Workflow Executor (architecture 16.2).

| Situation | Placement response | User sees |
| --- | --- | --- |
| No feasible mode at turn start | Turn not started | Reason, and an option to queue the request |
| Preferred mode infeasible, auto-fallback off | Fallback mode proposed | Consent prompt with reason |
| Cloud task times out or the link drops | Cloud marked infeasible; re-plan; local implementation if permitted, else wait and retry until the deadline | Progress note: "Continuing on device" or "Waiting for connection" |
| Late cloud result after local fallback started | First validated, committed result wins; other discarded and logged | Nothing |
| Local model does not fit in memory | Local option gated out; cloud if feasible, else task blocked | Note if blocked |
| Thermal level reaches severe mid-turn | Local SLM and vision gated out for the remaining tasks; running task allowed to finish | Note if responses slow down |
| Battery crosses critical while not charging | Local options gated out; energy budget at minimum | Note suggesting charging |
| Live-data task, stale cache, cloud unavailable | Allowed only if the operation permits flagged cached data; otherwise blocked | "Weather from 9 h ago" or a limitation |
| Local confidence below threshold in Mobile mode | Escalation needs delegation consent; otherwise result kept and marked uncertain | Consent prompt, or an uncertainty note |
| No plan feasible after all relaxations | Tasks blocked; Executor waits, asks or lets the Judge ABSTAIN | Limitation or request for more information |
| Judge REVISE with placement hint | Hint becomes a constraint for the rerun | Nothing extra |
| Placement search overruns its time limit (e.g. 50 ms) | Fall back to greedy weighted cost for this epoch; log it | Nothing |

## B6. Configuration defaults to calibrate

These are starting values only. Every value marked "tune" is set by the calibration procedure in A8.3 and reported with its sensitivity. They live in one versioned configuration file shared by the app and the simulator.

| Parameter | Meaning | Starting value | How it is set |
| --- | --- | --- | --- |
| N\_max | Maximum tasks per validated plan | 10 | Fixed by plan validation |
| T\_ref | Reference turn time for normalisation | 15 s | Requirement |
| Δ | Turn deadline (when set) | 30 s | Requirement |
| w\_Q | Quality weight in the objective | 1.0 | Tune |
| ω\_i | Task criticality | Judge 1.0, Disease and Pest 0.9, Weather and Soil 0.6, History 0.3 | Tune; set in Registry |
| β\_E | Base energy allowance per turn | Charging: unlimited; > 50%: 60 J; 20–50%: 35 J; 10–20%: 15 J; < 10%: 5 J | Tune from device energy profiles |
| Ē, κ\_E | Target energy per turn, queue gain | 30 J, 0.5 | Tune |
| β\_D | Base data allowance per turn on metered links | 800 KB; data saver: 200 KB | Requirement and user setting |
| D̄, κ\_D | Target data per turn, queue gain | 400 KB, 0.5 | Tune |
| Battery critical | Level gating local work when not charging | 10% | Fixed |
| Thermal gate | Level that removes local SLM and vision work | Severe | Fixed |
| Memory margin | Safety margin above model + KV peak | 20% of peak | Fixed |
| RTT limit, failure limit | Link limits for cloud feasibility | 1,500 ms, 30% | Tune |
| k | Consecutive probe successes to re-enable the cloud | 3 | Tune |
| k\_t | Cloud timeout factor on the p90 estimate | 2.0 | Tune |
| τ\_i | Escalation confidence threshold | 0.7 after calibration | Tune per operation |
| δ | Plan inertia for pending tasks | 0.05 of objective | Tune |
| Search limit | Time budget before greedy fallback | 50 ms | Fixed |
| COVERAGE\_MIN | Local coverage needed for Mobile mode | 0.8 | Tune |
| EWMA α | Smoothing for running averages | 0.2 | Fixed |
| Bandit α | LinUCB exploration | 0.5 offline, 0.1 online | Tune |

## B7. Testing and verification

Because both decision functions are pure, most testing runs without a phone. Five layers, from fastest to slowest:

1. **Unit tests per gate and estimate.** Each gate is tested with snapshots on both sides of its limit. Each estimate model is tested against hand-computed values (for example, prefill and decode time for a known token count and thermal level).
2. **Golden decision tests.** About 50 fixed scenarios (task graph + snapshot + budgets), each with the expected plan written by hand and reviewed. Examples: link down mid-turn, battery at 12% not charging, severe thermal, data saver on, stale weather cache, Mobile mode with low confidence.
3. **Property tests** over randomly generated graphs and snapshots. Checks: a gated option is never chosen; committed tasks are always ready; budgets are never exceeded unless a relaxation is logged; critical quality floors and privacy are never relaxed; the result is the same for the same input (deterministic); the branch-and-bound plan equals brute-force enumeration on small graphs.
4. **Simulator parity.** Shared test vectors (JSON inputs and expected plans) run in both the Dart policy and the Python simulator, so that tuned parameters mean the same thing in both. Any mismatch fails the build.
5. **On-device checks.** Search time per epoch on the low-end phone (target under 10 ms, H6); monitoring battery cost over one hour of scripted use; end-to-end runs with scripted network shaping and airplane-mode drops to verify the B5 behaviours.

**Logging check.** Every epoch in every test must produce one complete decision record (B2). Missing fields fail the test, because the evaluation depends on these logs.

## B8. Assumptions and open decisions

These points are not settled by the architecture spec and were assumed here. Each should be confirmed by the team or decided in the next design phase.

1. **Cloud-owned turn on link loss.** Assumed: the turn stays cloud-owned and suspended; the result is fetched by turn identifier on reconnection, and the user may start a new mobile-owned turn instead. The architecture does not specify this case.
2. **Plan size cap.** Assumed N\_max = 10 tasks, enforced by plan validation (the "resource constraints" check in architecture 5.1). A higher cap needs beam search instead of exact search.
3. **Implementations per task.** Assumed at most 2–3 per task (local, cloud, and occasionally a split local-preprocess plus cloud implementation registered as its own option). "Permitted hybrid arrangements" (architecture 5.4) are modelled as separate Registry implementations.
4. **Planning placement.** Assumed: the Planner always runs on the phone in mobile-owned turns, and its cost enters only the Mode Resolver (via "planning too costly"). If a cloud planning service is later allowed in Hybrid mode, planning becomes a placeable task.
5. **User preference set.** Assumed four options: Mobile, Hybrid, Cloud and Auto, with an ordered fallback list and an auto-fallback switch.
6. **Materiality rule.** Assumed: Mobile → Hybrid or Cloud and Hybrid or Cloud → Mobile are material; Hybrid ↔ Cloud is not.
7. **Delegation consent within a Mobile-mode turn.** Assumed: delegating one task to the cloud for escalation is allowed with consent, because it does not transfer ownership.
8. **Energy measurement.** Assumed: software estimates from profiles in the app, with an external USB power meter used for ground truth in the headline evaluation.
9. **Judge placement hints.** Assumed: REVISE issues can carry "stale evidence" and "insufficient capability" hints. This needs adding to the Judge output schema.
10. **KV-cache signal.** Assumed: the KV Cache Controller can answer "is a warm session available for this model and prefix?" cheaply. This depends on the chosen inference runtime (architecture 10.3).

## Sources

- Croptimum Finalized System Architecture (team document, consolidated design baseline): Sections 3, 5.4, 8, 10, 13, 16 and 19.
- [HybridFlow: Resource-Adaptive Subtask Routing for Efficient Edge-Cloud LLM Inference](https://arxiv.org/abs/2512.22137)
- [Hera: step-level device–cloud routing for agents](https://arxiv.org/abs/2605.24598)
- [EC²-Bench: Empowering Edge Agents](https://arxiv.org/abs/2610.17816)
- [HexAGenT: workflow- and heterogeneity-aware agentic LLM serving](https://arxiv.org/abs/2605.16637)
- [Online LLM Inference Routing for Multi-Agent Systems under Long-Term Budget and Layered Privacy Constraints (Tsinghua Sci. & Tech., 2026)](https://www.sciopen.com/local/article_pdf/10.26599/TST.2026.9010098.pdf)
- [Splitwise: Lyapunov-assisted DRL for edge–cloud split inference](https://arxiv.org/abs/2512.23310)
- [SWARM-LLM](https://arxiv.org/abs/2606.14711)
- [CARGO: Routing Without Training via Reliability Gating](https://arxiv.org/abs/2607.20481)
- [TMO: Device-Cloud Collaborative LLM Inference (IEEE/ACM ToN 2026)](https://arxiv.org/abs/2502.11007)
- [HERA: Hybrid Edge-cloud Resource Allocation](https://arxiv.org/abs/2504.00434)
- [EcoAgent](https://arxiv.org/abs/2505.05440) and [PAAC](https://arxiv.org/abs/2605.08646) (fixed-role baselines)
- [Large Language Models over Networks (Yuan et al.)](https://arxiv.org/abs/2605.08626)
- [Division-of-Thoughts](https://arxiv.org/abs/2502.04392)
- Companion docs: [Edge-Cloud Router Comparison](https://claude.ai/artifact/Fgj74A4JpR8UvQ9S4rvBLg) and [Multi-Agent Edge-Cloud Papers: Summaries](https://claude.ai/artifact/E3mkFCUsM8NjWqXBmXnres)
