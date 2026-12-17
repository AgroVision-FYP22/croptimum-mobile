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
PlacementSnapshot takenAt, batteryLevel? (0..1), charging?, batterySaver?, thermal?,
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

## Notes from implementation (15 December 2026)

Settled with the plan owner, for points the spec left open:

- **C17 (new conflict):** Algorithm 1 sends a Hybrid preference that can't be met to `fallbackOrder`, but the placement README says the resolver can pick Cloud before the turn when the phone can't plan, with no extra consent. The README wins, as with D9. If the preference is Hybrid, Hybrid is infeasible *only* because the phone can't plan, and Cloud is feasible (sharing included), the resolver chooses Cloud before reading `fallbackOrder`, with `needsConsent` false and reasons ending `pref_infeasible`, `hybrid_cannot_plan_cloud`. Every other case follows Algorithm 1. Tested on both sides.
- **Auto and consent:** choosing Auto is the user's opt-in, so an Auto decision never needs consent. Consent applies only when a fixed preference falls back.
- **Dated live data:** `ModeConfig.datedLiveDataOps` defaults to `{weather.forecast}`. A live need is met locally only when its operation is in that set and a ready local implementation exists; the builder records those needs in `RequestProfile.cachedDataOps`. Mobile is then feasible and the decision carries the warning `cached_data.<op>`. A need with no operation (market prices, `market.price`) or no ready implementation gives `live_data_unavailable`. **M11:** derive this set from the placement config's `freshness.cachedAllowedWithFlag` so there is one source.

Implementation choices:

- **Extra reason codes:** `hybrid_cannot_plan_cloud`, `planning_too_costly` and `snapshot_unknown_charging` (charging state unknown while the battery is low or unknown). Codes and warnings match `^[a-z][a-z0-9_.]*$`.
- **Reason order:** causes first, in the order checked, then outcome codes; repeats are dropped. A fixed preference gives the preferred mode's causes, those of each fallback tried, `pref_infeasible`, then `fallback_used` or `no_mode`. Auto gives the rejected modes' causes, then `auto_hybrid`, `auto_cloud` or `auto_mobile`, or `no_mode`.
- **Link codes:** any link state but `up` gives `link_down`. With no gateway configured only `gateway_not_configured` is reported for the cloud side.
- **Unknown readings:** never satisfy a check that needs them. A fast path needs none. An unknown `slmPeakBytes` counts as "doesn't fit". Charging overrides a low or unknown battery. Unknown heat does not make planning "too costly".
- **`fastPathEligible`** is on `RequestProfile` and copied from `PlanningCapability` by the builder. `RequestProfile` also has `hasPoint` and `cachedDataOps`, which the sharing and live-data checks need.
- **Sharing:** a photo needs `allowPhotoUpload`, a location `allowLocation`, history `allowHistory`. The default `SharingPolicy` shares nothing.
- **Planning too costly:** follows the spec literally, so very hot phones go to Cloud even on a fast path.
- **Lexicon:** English, matched at word starts with common endings (`rain\w*`, `spot\w*`, `leaf|leaves`). Weather terms add `weather.forecast`. Disease terms add `disease.lookup` only without an image. Market terms add the live need `market.price` and no operation. A structured operation replaces text and image inference.
- **Memory fit:** required bytes are `ceil(peak × (1 + margin))`, with a tiny allowance for floating-point noise.
- **Not read:** `takenAt` and `lowMemory`; Algorithm 1 doesn't use them.
- **Contracts additions:** `ExecutionMode` gained `wireName`/`fromWire`; `JsonReader` gained `optionalDouble` and `optionalEnum`; `ThermalLevel.atLeast` compares severity. A `ModeDecision` needs at least one reason code, and consent needs a mode. `UserExecutionSettings.fallbackOrder` holds at most 3 distinct modes.
- **Config:** `ModeConfig` is a plain Dart class. The shared versioned config file of B6 comes with M11.

## Review fixes (15 December 2026)

- **Location sharing:** `ModeConfig.locationOps` (default `{weather.forecast}`) lists the operations that send the field location. `RequestProfile.hasPoint` is true only if a point is known and a likely operation is in that set, so a known point with only `disease.lookup` doesn't trip `allowLocation`. `contextComplete` still uses the known point.
- **Unknown battery:** when both battery and charging are unknown, the resolver reports `snapshot_unknown_battery` and `snapshot_unknown_charging`.
- **Detail codes:** `cannot_plan` is followed by one detail code for each failed check: `cannot_plan.slm_missing` (the only code when the model is not installed), `cannot_plan.slm_size_unknown`, `cannot_plan.memory`, `cannot_plan.thermal`, `cannot_plan.battery`. An unknown reading adds its `snapshot_unknown_*` code right after the detail code.
- **Hybrid to Cloud by fallback:** this can't happen. Hybrid is feasible only if Cloud is, so Hybrid failing while Cloud works means only planning failed, and C17 takes that move first. Cloud to Hybrid can't happen for the same reason. A test pins this down.
- **README:** the orchestration README now says what phase 1 returns: Mobile when feasible, otherwise no mode with reasons.
- **For M11:** `locationOps`, `datedLiveDataOps` and the registry metadata are separate sources of the same placement facts. Derive both sets from the placement config (`freshness.cachedAllowedWithFlag` and the operation's privacy tags) so there is one config.
