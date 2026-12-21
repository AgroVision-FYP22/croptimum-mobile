# Role KV residency: implementation status

Implemented and unit tested (fake backend, fake monitor; 29 tests):
- budget ledger (`kv_ledger.dart`), controller and five policy modes
  (`role_kv_controller.dart`), event log without raw content (`kv_events.dart`),
  optional backend capability interface (`role_residency_backend.dart`),
  host wiring (`local_slm_host.dart`, optional `kv:` argument).

Not implemented (needs the device build, a provisioned LFM2 model and a phone):
- `AndroidSlmBackend` / `SlmChannel.kt` / `slm.cpp` implementation of
  `RoleResidencyBackend`. The production context has one sequence; coexistence,
  `seq_cp` working-sequence isolation and complete LFM2 state preservation must
  be validated before `stateVerified` may be true.
- App composition wiring of the shared `ResourceMonitor` into the controller.
- Milestone A real-model fixture, restart/corruption/parity tests, the runner,
  PSS/RSS sampling and any physical context resizing result.

Run: `flutter test packages/croptimum_local_ai/test/kv`.
