# Edge-cloud placement evaluation

This guide captures the placement experiments proposed in the 12 December 2026 *Croptimum Edge-Cloud Orchestration Methodology* (A7–A9 and B7). The [component guide](../../packages/croptimum_orchestration/lib/src/placement/README.md) describes the decision flow. Use the same validated graph, input versions, authorization, feasibility gates and quality requirements across policies where possible.

## Policies and comparisons

| Policy | What it isolates |
|---|---|
| All-local, all-remote specialists and fixed role placements | Cost and quality of fixed assignments. All-remote specialists in a phone-owned harness keep phone coordination and planning in the accounting. Report server-owned Cloud turns separately. |
| Static resource rules and greedy ready-task selection | Whether lookahead improves on simpler decision rules using the same options and inputs |
| Contextual bandit, initially LinUCB | Whether learning from logged resource and task outcomes improves per-task assignment. Train on development traces and freeze held-out evaluation. Keep hard constraints enforced by the surrounding runtime. |
| Constrained lookahead | Whether planning over the remainder improves turn completion, resource use and quality under changing conditions |

Ablate lookahead, event-driven reconsideration, virtual queues, local-first escalation, thermal input, link hysteresis and confidence calibration separately. Vary the accuracy of latency and energy estimates. Treat the guide's sample task counts, time limits, thresholds and overhead targets as design and calibration inputs. Report measured costs and violations even when the estimates predicted a feasible plan.

## Record, replay and confirm

- Collect authorized, representative queries and validated graphs. Record comparable outcomes from each feasible local and cloud implementation using the same task inputs. Preserve dependency versions, device profiles, model and pack versions, network conditions, latency, task quality, device energy, transfer bytes and cloud cost. Missing counterfactual outcomes should be explicit.
- Keep the replay policy limited to information available at that decision. Apply the selected option's logged outcome only after selection. Include preceding turns where evaluating virtual budget queues. Share golden vectors between the Dart implementation and any separate simulator. Report where replay cannot reproduce cache, scheduling or network interactions faithfully.
- Calibrate profiles, quality floors and escalation thresholds on a development set. Evaluate held-out queries under stable, limited, intermittent and offline links, including a drop after remote dispatch. Use physical Android phones across available device tiers and vary battery, charging, thermal and memory pressure. Use independent reference labels and human review of a sample of quality judgments.
- Measure median and tail turn latency, energy per turn and per successful turn, metered bytes, task and judged-turn success, useful qualified results after link loss, evidence freshness, budget violations and cloud cost. Count local SLM calls, search time per decision, monitoring overhead, placement churn and consent prompts. Use paired per-query comparisons and report uncertainty.

## Verification before measurement

Use deterministic fakes to test gates and estimates, small graphs checked against brute-force assignment, and replay vectors. Verify that only ready tasks are committed, current task identity and read versions control result acceptance, permissions stay enforced when the link changes, and a timed-out search can return a feasible decision or a clear blocked outcome. Measure planner and monitor overhead separately from natural task completion time. The methodology supplies hypotheses for these comparisons. Novelty and performance claims require evidence.
