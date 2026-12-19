# M12–M16 outlines

These milestones depend on what M01–M11 actually build, so they are outlines. Before implementing one, run a planning session that expands it into a detailed spec file (`milestones/M1x-<name>.md`) in the same format as M01–M11, get it reviewed, then implement.

<a id="m12"></a>
## M12. Cost estimates and profile store

**Package:** `croptimum_orchestration` · **Methodology:** A4, B2 (profile store), B6

- `CostEstimator` producing `OptionEstimate` (mean and p90) for each option:
  - local SLM: input tokens ÷ prefill rate + expected output tokens ÷ decode rate + model/session switch, × thermal factor; warm KV prefix reduces prefill through a read-only estimate port (define it in contracts; teammates' KV controller implements it; fake until then);
  - local vision: profiled time per model and input size × thermal factor;
  - local deterministic: running average per operation;
  - cloud: RTT + upload bytes ÷ up rate + server time + download bytes ÷ down rate;
  - energy: local per token or per inference; cloud bytes × J/byte + radio tail;
  - metered bytes: exact payload size + expected response;
  - quality: prior per (operation, implementation).
- `ProfileStore` interface with a JSON-file implementation: device profile, vision profile, op stats (EWMA α 0.2 and p90), link stats, calibration. Seeded from `config/profiles/<device>.json`; updated from `task_outcome` records.
- Unknown profile values stay unknown; gates and search treat them conservatively (never zero).
- Tests: hand-computed values per formula; thermal scaling; EWMA updates; missing profiles; persistence round trip and corrupt-file recovery.

<a id="m13"></a>
## M13. Lookahead search

**Package:** `croptimum_orchestration`, `evaluation/fixtures/placement/` · **Methodology:** A3, A6.3–A6.4, B3 Algorithm 2, B5, B7

- List-schedule simulation over lanes (`slm` 1, `vision` 1, `deterministic` c_L, `cloud` c_C) with switch costs → makespan.
- Branch-and-bound with topological order (ready first), energy and data pruning, lower bound (critical path with fastest feasible options + minimum quality penalty), C4 deadline and C5 quality checks on complete plans, tie-breaks (fewer bytes, fewer switches, local).
- Relaxation order: data (unless data saver), energy (unless battery critical), deadline, non-critical quality floors; never privacy or critical floors; every relaxation logged.
- Plan inertia δ for pending tasks; time cap (config `searchTimeLimitMs`) with fallback to a `GreedyWeighted` baseline.
- ~50 golden scenarios as JSON in `evaluation/fixtures/placement/` (graph, snapshot, options with estimates, budgets, expected plan), read by Dart tests and later by the simulator.
- Property tests (fixed seeds): gated options never chosen; committed tasks ready; budgets respected unless a relaxation is logged; deterministic output; equals brute force on graphs ≤ 6 tasks.
- Benchmark test reporting search time per epoch for 8-task graphs.

<a id="m14"></a>
## M14. Budget manager

**Package:** `croptimum_orchestration` · **Methodology:** A3 (budgets), B6

- Per-turn energy allowance β_E from battery band, charging and thermal state; data allowance β_D from metered state and data saver.
- Virtual queues Q^E and Q^D updated after each turn, persisted in a small JSON file, with gains κ and targets from config.
- Turn spend tracking; remaining budgets for `PlacementContext`; energy allowance for the Mode Resolver's `planningTooCostly`.
- Tests: each band; queue growth and decay across turns; data saver; corrupt file recovery.

<a id="m15"></a>
## M15. Replay simulator

**Location:** `evaluation/simulator/` (Python) · **Methodology:** A8, B7 item 4

- Reads JSON Lines logs (M11 format) and the placement config file.
- Ports the gates, estimates, baselines and lookahead from Dart; decisions use only estimates available at that point, outcomes come from logs (A8.2).
- Parity test: every vector in `evaluation/fixtures/placement/` produces the same plan in Python as in Dart; a mismatch fails.
- Synthetic log generator for development until real logs exist (M20).
- Outputs per-turn totals and the A9.4 metrics as CSV.

<a id="m16"></a>
## M16. App wiring and on-device profiling

**Location:** `apps/mobile` · **Depends on:** M09, M11, teammates' Executor (or a minimal stand-in agreed with them)

- Composition root: Registry, disease workers, `TfliteLeafImageAnalyzer`, `SqliteDiseaseKnowledge`, Mode Resolver, placement with `AlwaysLocal`, `JsonlFileSink` in the app documents directory.
- Ship the int8 model and pack as app assets copied to private storage on first run, verified against their manifests.
- Verify on Android: FTS5 available in the app's SQLite; LiteRT plugin runs the int8 model; decode limits hold for large photos.
- Profiling as a Flutter integration test (no UI calling workers directly, per AGENTS.md): run each disease operation N times on fixture photos and record latency, peak memory and energy (where measurable) into the profile store format of M12.
- Pull logs from the device with `adb` and document the command in `evaluation/README.md`.
