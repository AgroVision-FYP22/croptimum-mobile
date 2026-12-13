# Workflow executor

The Executor owns the state and scheduling of Mobile and Hybrid turns. It decides when to ask for placement and when to dispatch. The [Placement Policy](../placement/README.md) decides which compatible implementation to recommend. Cloud-owned turns go through the Chat Repository and Cloud Bridge to the cloud coordinator.

## Run the validated graph

1. Attach synthesis and Judge stages in code. Use the Dependency Engine for the ready set, blocked prerequisites and remaining graph. Collect Registry options, the current resource snapshot, available execution lanes and remaining budgets for the Placement Policy.
2. Apply decisions for ready tasks only. Check that the input versions, permissions and required resources still hold. Reserve capacity and claim an attempt before dispatch. Keep tentative choices for pending tasks advisory. Independent ready tasks can overlap within admitted limits.
3. Validate results and commit accepted outputs and their dependencies to the Blackboard. Keep a consumer blocked until accepted results are committed for all of its required inputs. Dispatch with a missing optional input only if the operation explicitly supports that case. Pass the absence explicitly and require the result to reflect the available evidence. For example, a forecast-dependent soil assessment stays blocked without a forecast, while an independent pest lookup can proceed.
4. Reconsider placement when the graph, task outcomes, approved revision, connectivity or available resources change. Use one scheduling owner for state transitions and dispatch claims. Include actual outcomes and resource use in the next decision. On `REVISE`, invalidate affected work through the Dependency Engine and place the resulting tasks again within the turn's remaining budget.
5. Join the relevant branch outcomes once they settle or reach the turn's finalization cutoff. Pass available evidence and explicit gaps through synthesis and Judge. Act on `PASS`, `REVISE` or `ABSTAIN` and expose the committed result to the Chat Repository.

## Connectivity, retries and result acceptance

- On a failed delegated attempt in Hybrid, retain phone ownership. Apply timeout or backoff, try an authorized compatible local implementation where feasible, or wait within the remaining deadline. Commit a limitation if an essential result cannot be obtained. Use a qualified result only where the evidence and operation permit it.
- Carry turn, task, revision, attempt and input-version correlation. A timeout can leave a remote read-only request unresolved. If the Executor admits a compatible local fallback before that outcome is known, accept the first valid result from an eligible attempt using an atomic Blackboard commit. Eligibility requires current inputs, permitted site and evidence quality. Discard later results and replies for cancelled, superseded or obsolete attempts. Count any duplicate execution in measured cost.
- For a planned quality escalation, keep a below-threshold local finding as qualified evidence while the cloud retry is pending. Keep tasks that require this input blocked until an accepted result is committed. If no acceptable result is available, record a gap solely for synthesis and the Judge to account for the missing branch. Use a bounded retry and revision policy. A strict Mobile turn stays local.
- Record trigger, policy version, inputs to the decision, estimates, selected ready work, blocked reasons and any permitted relaxation. Append actual outcomes and costs with correlation. Keep enough information to reproduce the policy decision with fixtures.

Choose the state representation and recovery strategy with the Blackboard implementation. Test blocked required inputs, dispatch with supported optional omissions, independent release, duplicate delivery, stale asynchronous decisions, lost connectivity and Judge-driven invalidation with deterministic fakes.
