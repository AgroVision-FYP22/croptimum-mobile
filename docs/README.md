# Design and research notes

**Taking over the work? Start with the [handover](handover.md).**

Start with the [project architecture](../README.md), the [repository map](../REPO_STRUCTURE.md) and the README of the package you are working in. Use those guides to understand the component boundaries and the Planner decisions discussed so far.

To connect a new agent to the workflow, follow [adding an agent](guides/adding-an-agent.md).

The [mode and placement guide](../packages/croptimum_orchestration/lib/src/placement/README.md) and [placement evaluation guide](research/edge-cloud-placement.md) incorporate the 12 December 2026 edge-cloud methodology into the component and research guides.

For local SLM cache work, start with the [adaptive loading decision](decisions/0002-adaptive-role-kv-loading.md), [Local AI implementation guide](../packages/croptimum_local_ai/README.md), and [primary cache comparison](research/evaluation.md#primary-cache-comparison).

The earlier detailed proposals in `architecture/`, `contracts/`, `decisions/` and `research/` are references for evaluating options. Their schemas, pilot parameters and example workflows are provisional. In particular, the older Planner JSON schema is an example contract; the Assistant uses the whole-plan format of [ADR 0012](decisions/0012-whole-plan-planner.md). See the [Planner guide](../packages/croptimum_orchestration/lib/src/planner/README.md). Use `decisions/` to record later decisions with context and trade-offs when the team settles them.

Working implementation plans are in [plans/](plans/), and the mode and placement research and specification they use is in [research/edge-cloud-methodology.md](research/edge-cloud-methodology.md).
