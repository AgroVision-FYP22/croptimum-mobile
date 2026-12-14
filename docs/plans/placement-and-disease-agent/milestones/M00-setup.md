# M00. Toolchain, ignore rules and decision record

**Packages:** none · **Depends on:** nothing

## Goal

A working toolchain, ignore rules that keep models and data out of git, and an ADR recording the decisions this plan relies on, so the team can review them before code depends on them.

## Read first

- [README](../README.md) sections 2 and 3
- [CONTRIBUTING.md](../../../../CONTRIBUTING.md) sections 3 and 8
- [ADR 0001](../../../decisions/0001-mobile-execution.md) for the ADR format

## Tasks

1. **Toolchain (the user does this; the session verifies).** Flutter with Dart 3.13.5 or newer on PATH. From the repo root:
   ```powershell
   flutter --version
   flutter pub get
   dart analyze
   ```
   If any command fails, stop and report; don't work around it.
2. **Ignore rules.** Append to `.gitignore` the patterns not already present: `*.keras`, `*.h5`, `*.pth`, `*.pt`, `ml/**/artifacts/`, `ml/**/data/`, `knowledge_packs/**/build/`, `knowledge_packs/**/inputs/`, `evaluation/**/logs/`, `.venv/`, `__pycache__/`, `.pytest_cache/`, `.ruff_cache/`. Keep existing entries.
3. **ADR.** Create `docs/decisions/0002-contracts-logging-and-placement-boundaries.md`, modelled on ADR 0001:
   - Status: proposed, 14 December 2026.
   - Context: the five assigned components, mobile-first build, need for logs and a simulator.
   - Decisions: D1–D22 from the README, grouped as in the README.
   - Resolved conflicts: C1–C16 with their resolutions, marking which need team confirmation.
   - Consequences and review triggers: e.g. revisit D4 if on-device log queries become necessary; revisit D13 when M21 lands.
4. **Docs index.** In [docs/README.md](../../../README.md), add one sentence pointing to `plans/` (working implementation plans) and to `research/edge-cloud-methodology.md`.
5. **Methodology note.** At the top of `docs/research/edge-cloud-methodology.md`, under the title, add one line: "Adopted with the changes recorded in ADR 0002 (operation names, task limit, Mobile-mode escalation, storage)." Change nothing else in that file.

## Acceptance criteria

- `flutter pub get` and `dart analyze` succeed at the root.
- `git status` after creating a dummy `x.tflite`, `ml/disease_classifier/artifacts/a.bin` and `knowledge_packs/disease/build/p.sqlite` shows none of them (delete the dummies afterwards).
- ADR 0002 lists every D and C item from the README with the same meaning.

## Commits

- `chore: ignore model, dataset and generated pack files`
- `docs(docs): record contract, logging and placement decisions in ADR 0002`

## Notes from implementation (14 December 2026)

- **Toolchain:** Flutter 3.44.6 (Dart 3.12.2) could not resolve the workspace. After upgrading to Flutter 3.50.3 (Dart 3.14.3), `flutter pub get` and `dart analyze` succeed.
- **Lock file:** `flutter pub get` on 3.50.3 rewrites `pubspec.lock` (`test_api` 0.7.14, adds `listen`). Decided not to commit that change.
- **Open analyzer notices:** `dart analyze` reports three info-level `deprecated_member_use` notices for `package:flutter/material.dart` in `apps/mobile`. M00 changes no Dart code, so they are not fixed. Resolve them before a milestone touches the app, because the definition of done requires a clean analysis.
- **ADR 0002:** adds a review trigger for D3 (hand-written JSON keeps causing decode defects), which the plan README does not list.
