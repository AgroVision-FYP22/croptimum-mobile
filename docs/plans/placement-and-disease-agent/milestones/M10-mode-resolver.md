# M10. Resource types and Mode Resolver

**Packages:** `croptimum_contracts`, `croptimum_orchestration` · **Depends on:** M01

## Goal

The Execution Mode Resolver as a pure, deterministic function implementing methodology A5 and Algorithm 1 (B3), plus the shared types it needs. In phase 1 it will normally return Mobile because the cloud gateway isn't configured, but every rule is implemented and tested.

## Read first

- [Methodology](../../../research/edge-cloud-methodology.md) A5, B1 (types), B3 Algorithm 1, B6 (defaults), B8 items 5–6
- [placement README](../../../../packages/croptimum_orchestration/lib/src/placement/README.md), "Resolve the mode before planning"
- README decisions D9, conflicts C6, C8, C13

## Contracts (`croptimum_contracts/lib/src/resources/` and `execution/`)

```text
ThermalLevel     none, light, moderate, severe, critical, emergency, shutdown
LinkState        up, degraded, down, recovering
ResourceSnapshot takenAt, batteryLevel? (0..1), charging?, batterySaver?, thermal?,
                 thermalHeadroom?, availableMemoryBytes?, lowMemory?, link?, metered?,
                 rttMsEwma?, failureRateEwma? (0..1), upKbpsEstimate?, downKbpsEstimate?
ModePreference   mobile, hybrid, cloud, auto
UserExecutionSettings preference, fallbackOrder: ExecutionMode[], automaticFallback: bool,
                 dataSaver: bool, sharingPolicy: SharingPolicy
SharingPolicy    allowPhotoUpload: bool, allowLocation: bool, allowHistory: bool
ModeDecision     mode?: ExecutionMode (absent = none feasible), needsConsent: bool,
                 reasonCodes: string[], capabilityWarnings: string[]
```

All with strict JSON (they are logged). Every snapshot field except `takenAt` is optional (C13). The default `UserExecutionSettings` is preference `mobile`, empty fallback, no automatic fallback (C8).

## Orchestration (`croptimum_orchestration/lib/src/placement/mode/`)

| File | Contents |
|---|---|
| `request_facts.dart` | What the app knows before planning: `hasImage`, `imageBytes`, `text?`, `structuredOp?`, `crop?`, `hasPoint`, `historyRequested` |
| `request_profile.dart` | `RequestProfile` (methodology B1 fields) + `likelyOps` |
| `request_profile_builder.dart` | Deterministic builder (below) |
| `planning_capability.dart` | `PlanningCapability { fastPathEligible, slmInstalled, slmPeakBytes?, planningEnergyMj? }` supplied by the app |
| `mode_config.dart` | Limits from B6 and A5: battery critical 0.10, thermal gate severe, memory margin 0.20, RTT limit 1500 ms, failure limit 0.30, coverage minimum 0.8, `gatewayConfigured` (false in phase 1) |
| `execution_mode_resolver.dart` | `ExecutionModeResolver.resolve(...)` |
| `reason_codes.dart` | Constants (below) |

Dependencies: `croptimum_contracts`, `croptimum_agent_runtime` (to read local readiness from the Registry).

### Request profile builder

- `likelyOps`: `structuredOp` if given; else image present → `disease.identify`; text matching a lexicon → ops (`weather|rain|forecast|temperature` → `weather.forecast`; `blight|spot|mildew|wilt|virus|disease|leaf` → `disease.lookup` when no image; `price|market` → mark live data). English lexicon only in phase 1; Sinhala and Tamil terms are a later addition (note it in the README).
- `liveDataNeeds`: ops in `{weather.forecast}` plus market terms.
- `localCoverage`: fraction of `likelyOps` with at least one ready local implementation in the Registry (`match(op, {local})`). No likely ops → 1.0.
- `contextComplete`: crop known when a disease op is likely; point known when weather is likely.

### Resolver (Algorithm 1)

```text
canPlan  = fastPathEligible
           or (slmInstalled and slmFits and thermal < severe
               and (battery > critical or charging))
           where slmFits = availableMemoryBytes ≥ slmPeakBytes × (1 + margin)
cloudOK  = gatewayConfigured and link == up and rtt ≤ limit and failureRate ≤ limit
           and sharing allows the request (photo upload if hasImage, etc.)
hybridOK = canPlan and cloudOK
mobileOK = canPlan and localCoverage ≥ coverageMin and liveNeedsSatisfiedLocally
```

- Unknown snapshot values count as **not satisfied** for feasibility checks that need them (never as zero cost), and add a reason code such as `snapshot_unknown_memory`.
- `liveNeedsSatisfiedLocally`: false when there is a live-data need and no local implementation that accepts dated data; in phase 1, true only if no live-data need. Add a capability warning when cached data would be used.
- Choice and consent exactly as methodology A5 steps 2–3 and B8.6: Mobile → Hybrid/Cloud and Hybrid/Cloud → Mobile are material; Hybrid ↔ Cloud is not; `needsConsent = material and not automaticFallback`. `planningTooCostly`: `planningEnergyMj` known and above the current energy allowance (pass the allowance in; M14 supplies it later, use `null` = not too costly for now) or thermal ≥ `severe`.
- Reason codes: `pref_feasible`, `pref_infeasible`, `auto_hybrid`, `auto_cloud`, `auto_mobile`, `fallback_used`, `no_mode`, `link_down`, `link_slow`, `link_unreliable`, `gateway_not_configured`, `sharing_forbids`, `cannot_plan`, `low_coverage`, `live_data_unavailable`, `snapshot_unknown_<field>`.

## Tests

Table-driven, one row per case:
- Each feasibility condition on both sides of its limit (battery 0.10 vs 0.11 unplugged; charging overrides; thermal moderate vs severe; memory just enough vs just short; RTT 1500 vs 1501; failure 0.30 vs 0.31; coverage 0.8 vs 0.79).
- Auto: hybrid feasible → Hybrid; hybrid infeasible, cloud ok → Cloud; planning too costly → Cloud; only mobile → Mobile; none → no mode with reasons.
- Fixed preference feasible; infeasible with fallback list; infeasible with empty list.
- Consent: Mobile → Hybrid needs consent unless automatic fallback; Hybrid → Cloud doesn't.
- `gatewayConfigured: false` → Cloud and Hybrid infeasible with `gateway_not_configured`.
- Unknown snapshot fields.
- Profile builder: image only; weather text; disease text without image; structured op; registry with and without ready local implementations.

## Acceptance criteria

- Resolver and builder are pure (no I/O, no clock reads except via inputs, no SLM).
- Every decision returns at least one reason code.
- Orchestration README: Mode Resolver implemented; placement in progress.

## Commits

- `feat(contracts): add resource snapshot and execution settings types`
- `feat(orchestration): add request profile builder and mode resolver`
