# Repository structure

The Flutter app is the composition root. The nine runtime packages have distinct ownership so model, platform and cloud adapters can evolve alongside a small deterministic runtime. The package manifests and public Dart library entry points are present. Most runtime packages start as empty libraries with a design guide. Shared contracts define the initial mode, operation catalog, planning, validation, task, evidence, placement, and workflow message types; orchestration execution logic is being added incrementally.

## Application and packages

| Directory | Start here for |
|---|---|
| [apps/mobile](apps/mobile/README.md) | Flutter launch, app composition, features and Android runner |
| [croptimum_contracts](packages/croptimum_contracts/README.md) | Shared Dart messages, values and interfaces |
| [croptimum_orchestration](packages/croptimum_orchestration/README.md) | Planner, validation, workflow, mode resolution and placement |
| [croptimum_blackboard](packages/croptimum_blackboard/README.md) | Versioned workflow state and durable recovery |
| [croptimum_agent_runtime](packages/croptimum_agent_runtime/README.md) | Worker contract, registry, dispatch integration and Tool Host |
| [croptimum_agents](packages/croptimum_agents/README.md) | Agricultural specialists, History, Synthesis and Judge |
| [croptimum_local_ai](packages/croptimum_local_ai/README.md) | Device inference and KV cache lifecycle |
| [croptimum_knowledge](packages/croptimum_knowledge/README.md) | Offline retrieval and evidence management |
| [croptimum_device_runtime](packages/croptimum_device_runtime/README.md) | Device and network observations |
| [croptimum_cloud_bridge](packages/croptimum_cloud_bridge/README.md) | Mobile transport for server-owned turns and delegated tasks |

Import a package through `package:<name>/<name>.dart`. Keep internals under `lib/src/` and tests beside the owning package under `test/`. Export a type after another package needs it. The app can assemble all concrete packages. Orchestration and agents may use the agent runtime, and all components can use the shared contracts. Place cross-package ports in the contracts package when required to avoid circular dependencies.

## Documentation and research

| Directory | Contents |
|---|---|
| [docs](docs/README.md) | Architecture context and earlier design proposals |
| [knowledge_packs](knowledge_packs/README.md) | Source inventory, manifests and offline pack build inputs |
| [ml](ml/README.md) | Model selection, conversion and runtime profiling |
| [evaluation](evaluation/README.md) | Reproducible scenarios, benchmark harnesses and reports |

Most planned modules have a path in their package README. Add smaller directories alongside the corresponding code as components grow. Keep generated packs, caches, on-device databases and model binaries out of source control.

The root `pubspec.yaml` defines one [Dart Pub workspace](https://dart.dev/tools/pub/workspaces) with a shared `pubspec.lock`. Use Flutter 3.50.3 and its bundled Dart 3.14.3 SDK. Run `flutter pub get --enforce-lockfile` at the root to install the shared dependency versions. See [development setup](CONTRIBUTING.md#3-development-setup) for the Android build requirements.
