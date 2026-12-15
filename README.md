# Croptimum - Mobile System Architecture

Start with the [repository map](REPO_STRUCTURE.md) for the Flutter app,
runtime packages and component design guides. See [development setup](CONTRIBUTING.md#3-development-setup)
to run the starter app and tests. The detailed [design notes](docs/README.md)
include earlier proposals for discussion.

**Architecture specification**\
**Status:** Consolidated design baseline\
**Scope:** Flutter mobile application, on-device execution, cloud
execution, and hybrid orchestration

------------------------------------------------------------------------

## 1. Purpose and architectural goals

Croptimum is an agricultural decision-support system built around a
multi-agent architecture. It coordinates specialist agents that analyse
crop, disease, pest, soil, and weather information, then combines their
findings into useful, evidence-grounded guidance.

The architecture must support three execution modes:

-   **Mobile:** tasks execute on the device using locally available
    models, tools, and knowledge.
-   **Cloud:** tasks execute through the cloud backend.
-   **Hybrid:** the mobile orchestrator coordinates the workflow while
    selected tasks execute in the cloud.

The design is guided by the following goals:

1.  **Minimize unnecessary SLM inference.** Use an SLM when language
    understanding, task decomposition, or synthesis genuinely benefits
    from it. Avoid using an SLM for routine orchestration.
2.  **Deterministic execution after planning.** Validate, resolve,
    schedule, dispatch, track, retry, and persist tasks using ordinary
    application logic.
3.  **Shared workflow information.** Retain the Blackboard architecture
    so agents can access relevant task inputs, results, and evidence
    through a shared information space.
4.  **Adaptive execution placement.** Select mobile, cloud, or hybrid
    execution according to task requirements, available resources,
    network conditions, and user preferences.
5.  **Dependency-aware execution.** Execute independent tasks
    concurrently and release dependent tasks when their inputs become
    available.
6.  **Resource-aware operation.** Monitor device and network conditions
    and manage local model execution and KV-cache resources accordingly.
7.  **Evidence-grounded recommendations.** Preserve source information,
    freshness, provenance, and uncertainty so that final advice can be
    checked.
8.  **A practical component boundary.** Keep logically distinct
    responsibilities testable without turning every responsibility into
    a separately deployed service.

This document records the current architectural decisions. Detailed
interfaces, schemas, thresholds, and algorithms are to be specified in
the subsequent design phase.

------------------------------------------------------------------------

## 2. High-level architecture

Croptimum has a Flutter client, a mobile orchestration runtime, local
execution capabilities, and a cloud execution backend. The mobile
orchestrator owns the workflow for a mobile-owned turn. In hybrid mode,
it can delegate individual tasks to the cloud without transferring
ownership of the overall turn.

### 2.1 System context

``` mermaid
flowchart TB
    U[User] <--> APP[Flutter Mobile Application]

    APP -->|Resolve before planning| MODE[Execution Mode Resolver]
    MODE -->|Selected mode| APP
    APP -->|Mobile or Hybrid turn| ORCH[Mobile Orchestrator]
    APP -->|Cloud turn| GW[Cloud Gateway]

    ORCH <--> BB[Blackboard / Workflow State]
    ORCH <--> REG[Agent Registry]
    ORCH <--> RM[Resource Monitor]
    ORCH --> LOCAL[Local Agent Workers and Runtime]
    ORCH -->|Authorized Hybrid delegation| GW

    LOCAL --> KNOW[Local Knowledge and Evidence Store]
    LOCAL --> TOOLS[Local Tool Host]
    LOCAL --> SLM[Local SLM Host]
    LOCAL --> VISION[Local Vision Runtime]

    GW <-->|Whole Cloud turns| CORCH[Cloud Orchestrator]
    GW <-->|Delegated tasks via planned API| CAG[Cloud Specialist Agents]
    CORCH <--> CAG
    CAG <--> CKNOW[Cloud Knowledge and Evidence Services]

    ORCH <--> SYNC[Synchronization Manager]
    SYNC <--> GW
```

### 2.2 Architectural layers

  -----------------------------------------------------------------------
  Layer                               Main responsibilities
  ----------------------------------- -----------------------------------
  User interface                      Chat, image capture/upload,
                                      results, preferences, and
                                      interaction

  Mobile orchestration                Planning, workflow execution,
                                      dependency management, dispatch,
                                      and turn lifecycle

  Shared workflow information         Blackboard entries, task state,
                                      agent outputs, evidence references,
                                      and execution events

  Local execution                     Local agents, tools, vision model,
                                      SLM, and offline knowledge

  Resource and optimization           Resource monitoring, placement
                                      policy, and KV-cache management

  Cloud execution                     Cloud gateway, cloud orchestration,
                                      cloud agents, and cloud knowledge
                                      retrieval

  Synchronization                     Reconciliation and synchronization
                                      of relevant local and cloud state
  -----------------------------------------------------------------------

------------------------------------------------------------------------

## 3. Execution modes and turn ownership

### 3.1 Supported execution modes

  -----------------------------------------------------------------------
  Mode                    Workflow coordinator    Task execution
  ----------------------- ----------------------- -----------------------
  Mobile                  Mobile Orchestrator     On-device agents and
                                                  tools

  Cloud                   Cloud Orchestrator      Cloud agents and
                                                  services

  Hybrid                  Mobile Orchestrator     A combination of local
                                                  and delegated cloud
                                                  tasks
  -----------------------------------------------------------------------

The selected mode describes where and how the workflow is executed. It
is distinct from **turn ownership**, which identifies the coordinator
responsible for the lifecycle of a particular user request.

### 3.2 Execution Mode Resolver

The Execution Mode Resolver selects the initial mode before planning.
It uses a lightweight request profile and current observations. It considers:

-   User execution preference.
-   Network availability and quality.
-   Device memory and computational capacity.
-   Battery level and charging state.
-   Thermal state.
-   Availability of required local models, tools, and knowledge packs.
-   Task requirements and whether required information is available
    locally.

If the preferred mode is not feasible, the application should follow the
user's fallback preference. Where automatic fallback has not been
enabled, the application should ask the user before changing to a
materially different execution mode.

The selected mode fixes turn ownership. See [execution mode and placement](packages/croptimum_orchestration/lib/src/placement/README.md)
for the feasibility and fallback rules.

### 3.3 Turn ownership

Each turn has one authoritative coordinator.

-   A mobile-owned turn remains coordinated by the Mobile Orchestrator.
-   In hybrid mode, the cloud executes delegated tasks as a worker. It
    does not become the owner of the mobile workflow.
-   A cloud-owned turn is coordinated by the Cloud Orchestrator.

For the initial implementation, avoid transferring ownership in the
middle of an active turn. If connectivity fails during a mobile-owned
hybrid turn, the mobile orchestrator should pause, retry, use a
compatible local implementation where permitted, or report that the task
cannot currently continue. A formal mid-turn ownership handoff would
require versioning, reconciliation, and duplicate-execution protection,
so it is not part of the initial design.

``` mermaid
flowchart TD
    A[New user request] --> B[Execution Mode Resolver]
    B --> C{Selected mode}
    C -->|Mobile| D[Mobile Orchestrator owns turn]
    C -->|Hybrid| M[Mobile Orchestrator owns turn]
    C -->|Cloud| GW[Cloud Gateway]
    GW --> E[Cloud Orchestrator owns turn]

    D --> L[Local-only task placement]
    L --> G[Local worker]
    M --> F{Hybrid task placement}
    F -->|Local| G[Local worker]
    F -->|Authorized delegation| H[Cloud worker via Cloud Gateway]
    G --> I[Return result to mobile workflow]
    H --> I
    I --> J[Mobile Orchestrator continues workflow]

    E --> K[Cloud workflow execution]
```

------------------------------------------------------------------------

## 4. Mobile application

### 4.1 Flutter Application

The Flutter application is the user-facing layer. It provides:

-   Conversational interaction.
-   Image capture and selection.
-   Crop, location, and other contextual inputs.
-   Execution-mode preferences and fallback consent.
-   Display of agent findings, evidence, uncertainty, and final
    recommendations.
-   Access to previous analyses and workflow history.

The UI should communicate when a result is incomplete, when cloud
connectivity is required, or when advice is based on cached/offline
information.

### 4.2 Chat Repository

The Chat Repository separates UI state management from orchestration and
persistence. It:

-   Accepts user requests from the UI.
-   Creates or retrieves conversation and turn identifiers.
-   Sends requests to the Execution Mode Resolver and Mobile
    Orchestrator.
-   Streams progress and final results back to the UI.
-   Reads conversation history and persisted analysis results.
-   Hides implementation details of local and cloud execution from UI
    widgets.

It should not contain planning, agent selection, or workflow scheduling
logic.

------------------------------------------------------------------------

## 5. Mobile Orchestrator

The Mobile Orchestrator is the central coordinator for mobile-owned
turns. It is a logical component containing several separately testable
responsibilities. These responsibilities do not need to run as separate
processes or services.

### 5.1 Planner

The Planner converts the user's request into a structured execution
plan.

**Planning is the intentional SLM-assisted stage.** For a free-text
request in a phone-owned Mobile or Hybrid turn, use one local SLM call
to propose:

-   The specialist operations required to answer the request.
-   Required inputs or references.
-   Dependencies expressed as references between task inputs and outputs.

Use a compact structured response for the specialist graph. The runtime
adds synthesis and judging when appropriate. The final notation depends
on plan coverage, token count and latency on the target device. See the
[Planner design guide](packages/croptimum_orchestration/lib/src/planner/README.md).

The Planner does not execute agents, call tools, choose physical
execution locations, or manage retries. It proposes *what work should be
performed*. The deterministic workflow runtime decides *how that work is
executed*.

For a structured app action with a known operation, construct the plan
directly with zero planning SLM calls. A free-text request with a missing
input can yield a clarification in its planning response.

**Plan validation is mandatory.** The generated plan is untrusted input
until checked for:

-   Known agent identifiers and supported operations.
-   Valid task identifiers and dependency references.
-   Required inputs and input types.
-   Duplicate task identifiers.
-   Dependency cycles.
-   Unsupported or disallowed operations.
-   Valid task graph structure and resource constraints.

Reject invalid plans before dispatch. A known operation with a missing
user input can prompt for clarification. The initial [validation guide](packages/croptimum_orchestration/lib/src/plan_validation/README.md)
uses no automatic SLM retry.

The exact Planner output schema will be defined separately.

### 5.2 Workflow Executor

The Workflow Executor runs the validated plan. It is responsible for:

-   Creating and tracking task execution records.
-   Coordinating the task lifecycle.
-   Asking the Dependency Engine which tasks are ready.
-   Asking the Placement Policy for feasible implementations and applying
    its decisions to ready tasks.
-   Dispatching tasks to resolved workers.
-   Managing concurrency and execution limits.
-   Handling timeouts, cancellation, retries, and failures.
-   Triggering synthesis and final validation when their prerequisites
    are met.
-   Completing or suspending the overall turn.

It uses deterministic application logic for these operations. It does
not call an SLM to decide which ready task to dispatch or how to process
an ordinary task result.

### 5.3 Dependency Engine

The Dependency Engine maintains and evaluates the task dependency graph.

It is responsible for:

-   Tracking prerequisite relationships.
-   Identifying tasks whose dependencies have been satisfied.
-   Detecting invalid dependency structures, including cycles.
-   Tracking which Blackboard entries or input versions a task consumed.
-   Determining which downstream tasks become stale when an upstream
    result changes.
-   Identifying the tasks that need to be rerun after invalidation.

Each accepted result can release consumers whose inputs are now ready.
When a required result cannot be obtained, keep its consumers blocked.
Synthesis can report available findings and explicit gaps for the Judge
when the relevant branches have settled.

``` mermaid
flowchart TD
    D[Validated task graph] --> E[Dependency Engine]
    E --> R{Are prerequisites satisfied?}
    R -->|No| W[Wait for required results]
    W --> E
    R -->|Yes| Q[Task is ready]
    Q --> X[Workflow Executor dispatches task]
    X --> O[Task result committed to Blackboard]
    O --> E
```

### 5.4 Placement Policy

The Placement Policy is a deterministic decision function inside the
Workflow Executor. It chooses among registered implementations under
the turn's fixed mode. Mobile permits local implementations. Hybrid
also permits authorized cloud delegation. Cloud-owned turns use the
cloud coordinator's scheduling.

The proposed method evaluates the remaining task graph against resource,
connectivity, latency, evidence, quality and privacy limits. It returns
recommendations for ready tasks and tentative choices for work that
depends on future results. The Executor applies the ready choices and
requests a new decision when relevant conditions change. See the
[placement guide](packages/croptimum_orchestration/lib/src/placement/README.md).

### 5.5 Deterministic task dispatcher

The Agent Registry supplies compatible implementations for the planned
operation. The dispatcher invokes the implementation selected through
placement after the Executor claims the task.

The dispatcher does not use an SLM for routine agent lookup, tool
selection, or method invocation.

------------------------------------------------------------------------

## 6. Blackboard architecture

Croptimum retains the Blackboard pattern as its shared workflow
information architecture.

### 6.1 Purpose

The Blackboard is a shared information space through which the
orchestrator and agents exchange workflow inputs, intermediate results,
evidence, and status information. Agents do not need direct, tightly
coupled communication with every other agent.

A worker receives a task request containing the references and context
it needs. It returns a structured result. The orchestrator validates and
commits that result to the Blackboard. This keeps workflow-state
mutation controlled while preserving the shared-information model.

### 6.2 Suggested Blackboard content

The Blackboard may contain logically distinct entry categories:

  -----------------------------------------------------------------------
  Entry category                      Example content
  ----------------------------------- -----------------------------------
  Turn context                        Turn ID, user request reference,
                                      crop, location, execution mode

  Task definitions                    Task ID, agent, operation, inputs,
                                      dependencies

  Task state                          Pending, ready, running, completed,
                                      failed, cancelled

  Agent outputs                       Disease candidates, soil
                                      assessment, weather analysis, pest
                                      findings

  Evidence references                 Document IDs, source references,
                                      timestamps, freshness

  Artifact references                 Image paths, image IDs, model
                                      output references

  Validation data                     Confidence, uncertainty, warnings,
                                      validation outcomes

  Synthesis data                      Combined findings and proposed
                                      recommendations

  Execution metadata                  Start/end times, retries, execution
                                      site, resource observations
  -----------------------------------------------------------------------

Large images and binary artifacts should normally be stored outside the
Blackboard, with references stored in Blackboard entries.

### 6.3 Physical implementation

For mobile execution, use:

-   **In-memory Blackboard:** primary runtime representation for
    low-latency reads and writes.
-   **SQLite persistence:** durable storage for recovery, history, and
    important workflow state.
-   **Event notifications:** notify interested workflow components when
    relevant entries change, instead of repeatedly polling the entire
    store.

The in-memory representation and SQLite persistence are implementation
choices for the Blackboard, not separate architectural patterns.

### 6.4 Access and consistency

The orchestrator controls task-state transitions and commits accepted
results. Agents should not have unrestricted access to mutate arbitrary
workflow state.

Each result should identify its task, turn, schema version, execution
site, and relevant input/evidence versions. This supports validation,
traceability, and invalidation when upstream data changes.

``` mermaid
flowchart TB
    ORCH[Mobile Orchestrator] -->|Create task / provide references| W1[Agent Worker A]
    ORCH -->|Create task / provide references| W2[Agent Worker B]
    W1 -->|Structured TaskResult| ORCH
    W2 -->|Structured TaskResult| ORCH

    ORCH <--> BB[Blackboard API]
    BB <--> MEM[In-memory state]
    MEM -->|Persist important state| DB[(SQLite)]
    BB --> EV[Entry-change notifications]
    EV --> ORCH
```

------------------------------------------------------------------------

## 7. Agent Registry and specialist workers

### 7.1 Agent Registry

The Agent Registry maintains the available agent implementations and
their declared capabilities.

A registry entry should describe, at minimum:

-   Agent identifier.
-   Supported task/operation types.
-   Input and output schema versions.
-   Required capabilities, tools, or model runtimes.
-   Supported execution sites (mobile, cloud, or both).
-   Resource requirements or constraints where known.
-   Implementation identifier and availability.

The registry supports capability validation and implementation
resolution. It is not an LLM-based router.

A logical agent may have more than one implementation. For example, a
lightweight local Disease Agent and a more capable cloud Disease Agent
can support the same logical operation while having different resource
requirements and model capabilities.

### 7.2 Specialist workers

The initial specialist set includes:

  -----------------------------------------------------------------------
  Agent                               Main responsibility
  ----------------------------------- -----------------------------------
  Disease Agent                       Assess likely crop diseases using
                                      available image/model outputs and
                                      verified disease knowledge

  Pest Agent                          Identify or assess pests and
                                      relevant pest risks

  Soil Agent                          Assess soil-related conditions
                                      using supplied or retrieved soil
                                      information

  Weather Agent                       Retrieve and analyse current
                                      weather and forecast information

  History Agent / history capability  Retrieve previous analyses and
                                      relevant user-approved history
  -----------------------------------------------------------------------

Synthesis and final validation are workflow roles and may be implemented
as workers or internal services depending on the eventual
implementation. They should not be given unrestricted control over the
workflow.

### 7.3 AgentWorker interface

A worker receives a typed request and execution context and returns a
typed result. The result is the return value of execution; a separate
`return_result()` method is unnecessary.

Illustrative interface:

``` dart
abstract interface class AgentWorker {
  AgentCapabilities get capabilities;

  Future<ValidationResult> validateRequest(
    TaskRequest request,
  );

  Future<TaskResult> executeTask(
    TaskRequest request,
    ExecutionContext context,
  );
}
```

The final contract, error model, cancellation mechanism, progress
reporting, and schema versioning will be specified separately.

### 7.4 Deterministic tool execution

Routine tool selection and invocation should be implemented through
predefined agent pipelines, not an SLM tool-calling loop.

For example, a Weather Agent task can follow this sequence:

1.  Validate the requested operation and location.
2.  Map the operation to the appropriate weather API method.
3.  Construct and execute the request.
4.  Validate the response.
5.  Normalize the data into the agent's output schema.
6.  Return a structured TaskResult.

The same principle applies to database queries, local retrieval, image
preprocessing, classifier invocation, and other predefined operations.
An SLM may be used inside a worker only when a particular task genuinely
requires language reasoning.

------------------------------------------------------------------------

## 8. Local inference and execution runtimes

### 8.1 Local SLM Host

The Local SLM Host manages on-device SLM inference. It provides a
controlled interface for the operations that benefit from local language
reasoning, such as:

-   Task decomposition when the selected execution path requires local
    planning.
-   Interpreting ambiguous natural-language information.
-   Producing explanations or synthesizing evidence when appropriate.

The SLM should not be used for routine agent routing, dependency checks,
tool selection, task scheduling, result-schema validation, or ordinary
state transitions.

For each free-text Mobile or Hybrid query, use one local planning SLM
call to propose the specialist tasks and their input references. A
structured app action with a known operation uses zero planning SLM
calls.

### 8.2 Local Vision Runtime

The Local Vision Runtime performs on-device image-related inference that
can be supported within device resource limits.

The current direction is to use a lightweight image classifier and image
preprocessing rather than reproducing the full cloud multimodal RAG
pipeline on the phone.

Potential responsibilities include:

-   Image validation and quality checks.
-   Image resizing and normalization.
-   Lightweight crop/disease or pest classification where supported.
-   Returning candidate labels, scores, and uncertainty-related
    metadata.

The model choice and its calibration must be validated experimentally. A
classifier score should not automatically be interpreted as a reliable
probability or definitive diagnosis.

### 8.3 Local knowledge retrieval

For offline and resource-constrained mobile operation, begin with
curated text knowledge and SQLite FTS5 lexical retrieval. This avoids
requiring a large embedding model and vector index on the device.

Mobile text retrieval can use structured metadata such as crop,
candidate disease, region, and symptoms to narrow the search. Semantic
embedding retrieval can be considered later if evaluation demonstrates a
meaningful benefit.

A fully equivalent local multimodal image-vector RAG system is not part
of the current baseline.

------------------------------------------------------------------------

## 9. Tool Host

The Tool Host provides controlled access to operations that agents need,
such as:

-   Weather API access.
-   Local database and history access.
-   Knowledge retrieval.
-   Image processing and model invocation.
-   Other approved external or local tools.

Tools should have typed input/output contracts and explicit permissions.
Agents should call only the tools exposed to their execution context.
Tool invocation should be deterministic for predefined operations.

The Tool Host is a logical boundary; it does not need to be a separate
process.

------------------------------------------------------------------------

## 10. Resource Monitor and resource-aware optimization

### 10.1 Resource Monitor

The Resource Monitor gathers resource and environment information
relevant to mobile execution, including:

-   Available memory and memory pressure.
-   Battery level and charging state.
-   Thermal condition.
-   CPU/load indicators where available.
-   Free storage.
-   Network connectivity, latency, and bandwidth estimates.

It reports observations and changes. It does not itself choose execution
placement or manage the KV cache.

Monitoring should be event-driven or sampled at sensible intervals to
avoid introducing unnecessary overhead.

### 10.2 Placement Policy

The Placement Policy consumes resource observations together with task
requirements and worker capabilities. It chooses a feasible execution
site for each task.

For example, a large model-dependent task may be delegated to the cloud
when device memory is constrained, while a small local classifier may
remain on-device. A cloud-only task may need to wait for network
connectivity.

Placement decisions should be logged so that execution behaviour can be
evaluated.

### 10.3 KV Cache Controller

Precompute versioned, user-free KV checkpoints for the fixed prefixes
of local SLM roles. The controller restores the relevant checkpoint
when a role executes if restore is compatible and worthwhile. It can
keep frequently needed prefixes in RAM when capacity permits and
release inactive copies when headroom drops. The original checkpoint
file stays available on disk.

One shared model stays loaded for active turns and while the chat is
open. The controller manages the KV state separately. It reserves room
for active work before retaining inactive prefixes based on upcoming
local roles and the cost of restoring or recomputing their prompts.

The Resource Monitor supplies observations. The Workflow Executor
owns admission and reservations. The KV Cache Controller selects cache
actions, and the Local SLM Host applies them. Measure runtime support
and memory reclamation on Android. See the
[KV implementation policy](docs/architecture/policies.md#kv-cache-controller).

``` mermaid
flowchart LR
    RM[Resource Monitor] --> PP[Placement Policy]
    TASK[Task requirements] --> PP
    REG[Agent capabilities] --> PP
    PP --> LOC[Select local or cloud worker]

    RM --> KV[KV Cache Controller]
    SLM[Local SLM Host] <--> KV
    KV --> CACHE[(Local KV cache resources)]
```

------------------------------------------------------------------------

## 11. Local Knowledge and Evidence Store

The Local Knowledge and Evidence Store provides curated information for
offline or low-connectivity operation.

It may contain:

-   Crop and disease reference documents.
-   Pest reference information.
-   Soil guidance.
-   Approved agricultural recommendations.
-   Region-specific material where available.
-   Source metadata, version, publication date, and freshness
    information.
-   Search indexes such as SQLite FTS5.

The original documents and their provenance remain the source of truth.
An index is only a retrieval mechanism.

The store should expose evidence references and metadata to agents. It
should not silently present stale cached information as current weather,
market prices, or other live data.

------------------------------------------------------------------------

## 12. Evidence Manager

The Evidence Manager organizes and validates evidence used by agents and
synthesis.

Responsibilities include:

-   Maintaining source identifiers and provenance.
-   Tracking retrieval timestamps and freshness.
-   Associating evidence with the tasks and outputs that used it.
-   Detecting missing or stale evidence where freshness is required.
-   Providing evidence references for synthesis and Judge validation.
-   Supporting traceability from a recommendation back to its supporting
    material.

Evidence should be represented as structured references and metadata
rather than copied as large unstructured text into every workflow entry.

------------------------------------------------------------------------

## 13. Synthesizer and Judge

### 13.1 Synthesizer

The Synthesizer combines completed specialist outputs into a coherent
response. It may use an SLM when the task requires reasoning across
multiple findings or generating a natural-language explanation.

It should receive structured agent outputs and their evidence references
from the Blackboard. It should not independently invent missing facts or
treat unsupported agent outputs as verified evidence.

Simple cases may be assembled using deterministic templates. More
complex cross-agent reasoning may justify an SLM call.

### 13.2 Judge

The Judge evaluates whether the proposed result meets the system's
quality and evidence requirements.

It can check:

-   Whether required agent results are present.
-   Whether claims have supporting evidence.
-   Whether evidence is sufficiently fresh for the claim.
-   Whether agent outputs conflict.
-   Whether uncertainty and limitations are represented.
-   Whether the recommendation violates defined safety or policy
    constraints.

The Judge may combine deterministic validation with model-assisted
evaluation where semantic reasoning is required.

Its output should be a constrained decision, such as:

-   **PASS:** accept the result.
-   **REVISE:** return structured issues that identify missing, stale,
    inconsistent, or insufficient evidence.
-   **ABSTAIN:** do not provide an unsupported conclusion; return an
    appropriate limitation or request for more information.

The Judge evaluates; it does not directly mutate workflow state or
launch agents. The Workflow Executor acts on the Judge's decision.
Revisions use the Dependency Engine to invalidate and rerun affected
tasks. A bounded revision budget prevents endless correction cycles.

There is no separate Publisher component in the current design.
Finalization and delivery are responsibilities of the Workflow Executor
and Chat Repository.

``` mermaid
flowchart TD
    A[Specialist results in Blackboard] --> S[Synthesizer]
    S --> P[Proposed response]
    P --> J[Judge]
    J --> D{Decision}
    D -->|PASS| F[Workflow Executor finalizes]
    D -->|REVISE| R[Structured revision issues]
    R --> I[Dependency Engine invalidates affected tasks]
    I --> X[Workflow Executor reruns required work]
    X --> A
    D -->|ABSTAIN| AB[Return limitation or request more information]
```

------------------------------------------------------------------------

## 14. Cloud execution architecture

### 14.1 Cloud Gateway

The Cloud Gateway is the controlled entry point from the mobile
application to cloud execution. It handles:

-   Authentication and authorization.
-   Request validation.
-   API versioning.
-   Task delegation and response correlation.
-   Timeouts and error mapping.
-   Secure transport and request limits.

The gateway should accept well-defined task requests rather than
arbitrary instructions to run unrestricted tools.

### 14.2 Cloud Orchestrator

The Cloud Orchestrator coordinates cloud-owned workflows and cloud-side
task execution. In a mobile-owned hybrid turn, the cloud may instead
receive delegated tasks and execute them as a worker under the mobile
orchestrator's control.

The cloud implementation can retain Python, FastAPI, and LangGraph.
LangGraph is an implementation technology for cloud workflow execution;
it does not change the mobile turn-ownership model.

### 14.3 Cloud Specialist Agents

Cloud workers provide operations that are too expensive, unavailable, or
unsuitable for local execution. They should use the same logical
task/result contracts as compatible mobile workers where practical.

A logical agent can have local and cloud implementations with different
capabilities. The Registry and Placement Policy resolve which
implementation is suitable.

### 14.4 Cloud knowledge and retrieval

The cloud can host larger knowledge retrieval infrastructure, including:

-   Original document storage.
-   Metadata and provenance storage.
-   Vector search infrastructure such as FAISS, if selected.
-   Text retrieval and reranking components.
-   Cloud-hosted models where justified.

FAISS is a vector similarity-search library, not a complete knowledge
database. It must be paired with document storage and
metadata/provenance management.

The cloud's multimodal RAG design remains subject to evaluation. The
baseline should not assume that adding image embeddings or a
vision-language model automatically improves results. Compare a
specialist image classifier followed by text-based evidence retrieval
against multimodal alternatives using measured accuracy, grounding,
latency, and cost.

------------------------------------------------------------------------

## 15. Synchronization Manager

The Synchronization Manager coordinates relevant data between local and
cloud environments.

Its responsibilities may include:

-   Uploading permitted local results or artifacts.
-   Downloading updated knowledge packs.
-   Reconciling conversation and analysis history.
-   Tracking synchronization status and failures.
-   Avoiding duplicate application of the same result or event.
-   Respecting user permissions and data-sharing settings.

Synchronization is distinct from live task execution. A task result can
be returned to the mobile orchestrator immediately while other
non-urgent data synchronization happens separately.

The exact conflict-resolution and offline synchronization policies
remain to be specified.

------------------------------------------------------------------------

## 16. End-to-end workflow

The following sequence illustrates a hybrid workflow in which a user
requests an assessment involving disease, soil, and weather.

``` mermaid
sequenceDiagram
    actor User
    participant UI as Flutter App
    participant Mode as Mode Resolver
    participant Orch as Mobile Orchestrator
    participant SLM as Local SLM Host
    participant Dep as Dependency Engine
    participant BB as Blackboard
    participant Reg as Agent Registry
    participant Place as Placement Policy
    participant Local as Local Workers
    participant Cloud as Cloud Gateway / Workers
    participant Synth as Synthesizer / Judge

    User->>UI: Submit question and plant image
    UI->>Mode: Request execution mode
    Mode-->>UI: Hybrid mode selected
    UI->>Orch: Start turn
    Orch->>SLM: Generate structured task plan
    SLM-->>Orch: Task graph with agents and dependencies
    Orch->>Orch: Validate plan deterministically
    Orch->>BB: Store turn and task definitions
    Orch->>Dep: Evaluate task readiness
    Dep-->>Orch: Return ready tasks
    Orch->>Reg: Request compatible implementations
    Reg-->>Orch: Local and cloud candidates
    Orch->>Place: Evaluate remaining graph and current conditions
    Place-->>Orch: Ready task decisions and tentative placements

    par Local task
        Orch->>Local: Execute task
        Local-->>Orch: Structured task result
        Orch->>BB: Commit result
        Orch->>Dep: Re-evaluate local result consumers
    and Delegated cloud task
        Orch->>Cloud: Delegate typed task request
        Cloud-->>Orch: Structured task result
        Orch->>BB: Commit result
        Orch->>Dep: Re-evaluate cloud result consumers
    end

    Orch->>Dep: Re-evaluate dependencies
    Dep-->>Orch: Synthesis task is ready
    Orch->>Synth: Synthesize completed evidence
    Synth-->>Orch: Proposed response
    Orch->>Synth: Judge proposed response
    Synth-->>Orch: PASS / REVISE / ABSTAIN
    Orch->>BB: Commit final workflow state
    Orch-->>UI: Return progress and final result
    UI-->>User: Display evidence-grounded response
```

### 16.1 Deterministic execution after planning

After the Planner returns its structured task graph, the normal workflow
should not require an SLM for:

-   Agent lookup.
-   Capability validation.
-   Tool selection for predefined operations.
-   Dependency checks.
-   Ready-task selection.
-   Placement.
-   Parallel dispatch.
-   Task-state transitions.
-   Retry and timeout handling.
-   Blackboard updates.
-   Structured result validation.

An SLM can still be used later for synthesis or semantic evaluation if
the task warrants it. The goal is selective inference, not a prohibition
on all subsequent model calls.

### 16.2 Failure handling

The Workflow Executor handles ordinary failures through explicit
policies:

-   **Transient tool or network failure:** retry according to bounded
    retry rules.
-   **Cloud task unavailable:** wait, retry, or use a compatible local
    implementation if allowed and feasible.
-   **Invalid task result:** reject it and report a structured failure.
-   **Missing dependency:** keep the downstream task blocked.
-   **Upstream result changed:** invalidate affected downstream results
    and recompute them.
-   **SLM returns an invalid plan:** reject it before dispatch.
-   **Judge requests revision:** rerun only the affected work where
    dependency information allows.
-   **Revision budget exhausted:** abstain or return a qualified result.

Retries must be idempotent or protected against duplicate side effects.
Task and turn identifiers should be used for correlation and
deduplication.

------------------------------------------------------------------------

## 17. Logical component inventory

The following table summarizes the architecture. These are logical
responsibilities, not a requirement to deploy one service per row.

  ------------------------------------------------------------------------
  Component               Primary responsibility  Initial implementation
                                                  boundary
  ----------------------- ----------------------- ------------------------
  Flutter Application     User interaction and    Flutter app
                          presentation            

  Chat Repository         UI-to-orchestrator      Mobile application
                          boundary and            module
                          conversation access     

  Execution Mode Resolver Initial                 Mobile module
                          mobile/cloud/hybrid     
                          mode selection          

  Mobile Orchestrator     Owns and coordinates    Dart module
                          mobile-owned turns      

  Planner                 SLM-assisted structured Orchestrator
                          task decomposition      subcomponent

  Workflow Executor       Deterministic workflow  Orchestrator
                          lifecycle and dispatch  subcomponent

  Dependency Engine       Dependency readiness    Orchestrator
                          and invalidation        subcomponent

  Placement Policy        Per-task execution-site Workflow Executor
                          decision                subcomponent

  Task Dispatcher         Resolve and dispatch    Orchestrator
                          tasks to workers        subcomponent

  Blackboard              Shared workflow         In-memory state with
                          information space       SQLite persistence

  Agent Registry          Agent capability and    Mobile/cloud runtime
                          implementation lookup   registry

  Specialist Workers      Execute domain-specific Local classes and/or
                          operations              cloud workers

  Tool Host               Controlled tool access  Local/cloud runtime
                                                  module

  Local SLM Host          On-device language      Local model runtime
                          inference               

  Local Vision Runtime    Lightweight image       Local model runtime
                          inference               

  Resource Monitor        Device and network      Mobile platform
                          observations            integration

  KV Cache Controller     Local SLM KV-cache      Inference-runtime
                          lifecycle               integration

  Local Knowledge and     Offline curated         SQLite/documents/index
  Evidence Store          knowledge and retrieval 

  Evidence Manager        Provenance, freshness,  Shared workflow
                          and evidence            service/module
                          association             

  Synthesizer             Combine agent outputs   Worker or orchestrator
                                                  module

  Judge                   Validate proposed       Worker or orchestrator
                          result                  module

  Cloud Gateway           Secure cloud task/API   FastAPI service
                          boundary                

  Cloud Orchestrator      Cloud workflow          Python/LangGraph
                          coordination            

  Cloud Specialist Agents Cloud-side domain       Python workers/services
                          operations              

  Cloud Knowledge         Cloud document and      Cloud data services
  Services                retrieval               
                          infrastructure          

  Synchronization Manager Local/cloud data        Mobile module and cloud
                          synchronization         endpoints
  ------------------------------------------------------------------------

------------------------------------------------------------------------

## 18. Key architectural decisions

The following decisions form the current baseline:

1.  Croptimum supports mobile, cloud, and hybrid execution.
2.  Every turn has one authoritative coordinator.
3.  A mobile-owned hybrid turn remains coordinated by the Mobile
    Orchestrator; cloud tasks are delegated work.
4.  Mid-turn ownership transfer is excluded from the initial
    implementation.
5.  Use one local planning SLM call for each free-text query in a
    phone-owned Mobile or Hybrid turn.
6.  Construct the plan directly for a structured app action with a
    known operation, using zero planning SLM calls.
7.  The generated plan must be validated deterministically before
    execution.
8.  Agent lookup, capability checks, tool invocation for predefined
    operations, dependency handling, scheduling, retries, and state
    updates use deterministic logic.
9.  Retain the Blackboard architecture.
10. Use an in-memory Blackboard for runtime access and SQLite for
    persistence.
11. Keep Planner, Workflow Executor, Dependency Engine, Placement
    Policy, and Dispatcher as logical responsibilities inside the Mobile
    Orchestrator rather than separate mobile services.
12. Use capability-based Agent Registry resolution. A logical agent may
    have different local and cloud implementations.
13. Use lightweight local vision inference and text-based offline
    retrieval as the initial mobile direction; do not assume a full
    multimodal image-vector RAG pipeline on mobile.
14. Use SQLite FTS5 for initial local lexical retrieval; add semantic
    retrieval only if experiments justify it.
15. Treat the Resource Monitor as an observer, not a placement or cache
    decision-maker.
16. Keep Placement Policy and KV Cache Controller as separate decision
    responsibilities.
17. Retain a cloud backend using FastAPI and Python/LangGraph.
18. Keep evidence provenance and freshness available to synthesis and
    Judge validation.
19. Judge decisions are constrained to PASS, REVISE, or ABSTAIN; the
    Workflow Executor controls the resulting actions.
20. Do not add a separate Publisher component.

------------------------------------------------------------------------

## 19. Design items to specify next

The architecture is now sufficiently defined to proceed to detailed
contracts. The following are intentionally not fully specified in this
document:

1.  **Planner output format:** exact task graph schema, task types,
    operation identifiers, dependency representation, and plan metadata.
2.  **Agent Registry structure:** registration schema, capability
    matching, implementation selection, and version compatibility.
3.  **Workflow Executor state machine:** task and turn states, allowed
    transitions, cancellation, timeout, and recovery.
4.  **Blackboard data model:** entry types, keys, versioning, access
    methods, event notifications, and persistence rules.
5.  **Dependency Engine interface:** readiness evaluation, dependency
    invalidation, and selective recomputation.
6.  **Wave Join mechanism:** how concurrent task groups are joined and
    how partial failures are handled.
7.  **Task request/result contracts:** common envelope, payload schemas,
    evidence references, errors, progress, and schema versioning.
8.  **Correction and retry lifecycle:** bounded plan correction, task
    retries, Judge-driven revision, idempotency, and termination
    conditions.
9.  **Placement policy:** refine the contracts and calibrate the
    [proposed lookahead method](packages/croptimum_orchestration/lib/src/placement/README.md).
10. **Resource-monitoring policy:** signals, sampling, thresholds, and
    event handling.
11. **Adaptive KV loading:** qualify runtime support, then calibrate
    checkpoint costs and retention budgets on Android.
12. **Synchronization policy:** conflict resolution, offline changes,
    deduplication, and data-sharing permissions.
13. **Evaluation plan:** latency, SLM-call count, resource consumption,
    energy, task success, evidence quality, and output quality.

These specifications should refine the architecture without changing its
core separation: **the SLM proposes the work; validated deterministic
orchestration controls its execution; agents perform bounded operations;
and the Blackboard preserves shared workflow information.**
