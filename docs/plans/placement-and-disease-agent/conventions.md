# Coding conventions for this plan

These apply to every milestone in this plan, on top of [AGENTS.md](../../../AGENTS.md) and the root `analysis_options.yaml`. If a convention here conflicts with AGENTS.md, AGENTS.md wins; stop and ask.

## 1. Package layout

```text
packages/<package>/
  lib/<package>.dart        # public exports only
  lib/src/<module>/...      # implementation; one main type per file
  test/<module>/..._test.dart   # mirrors lib/src
  test/fixtures/...         # small hand-written fixtures
  README.md                 # implemented vs planned
```

- Export a type from `lib/<package>.dart` only when another package needs it.
- File names `snake_case.dart`; one public class (plus its small helpers) per file.
- Shared golden vectors used by both Dart and Python live in `evaluation/fixtures/<area>/`.
- Add `test` as a dev dependency when a package gets its first test: run `dart pub add --dev test` in that package directory (the workspace resolves it).

## 2. Dart style

- Dart 3 features are welcome: `sealed`, `final class`, records, pattern matching, exhaustive `switch`.
- Value types are immutable: `final` fields, `const` constructors where possible, unmodifiable collections (`List.unmodifiable`) for list fields.
- No `==`/`hashCode` overrides unless a milestone needs them. Tests compare `toJson()` output.
- No global mutable state, no service locators. Dependencies arrive through constructors.
- Prefer explicit types on public APIs. Keep public APIs small.
- Every public type and method gets a one-line `///` doc comment saying what it is for. Don't restate the code.
- No `print`. Diagnostics go through the logging interfaces of section 7 or are returned as typed results.

## 3. JSON (decisions D1–D3)

- Field names `camelCase`; enum wire values `snake_case`.
- Absent optional fields are omitted when encoding and accepted as absent when decoding. An explicit `null` for an optional field is rejected.
- Decoders are strict. Reject: unknown fields, missing required fields, wrong types, unknown enum values, `NaN`/`Infinity`, empty required strings, lists longer than their bound (default 32), integers where a positive value is required but zero or negative is given.
- Every decode failure throws `DecodeException` with the JSON path of the problem, e.g. `$.correlation.attempt`.
- Timestamps: UTC, RFC 3339 with milliseconds, `Z` suffix. Decoding rejects non-UTC offsets.
- Each enum has a `wireName` and a static `fromWire(String, String path)` that throws `DecodeException` for unknown values.

Use one shared reader so every decoder behaves the same. M01 implements it in `croptimum_contracts/lib/src/json/`:

```dart
/// Thrown when JSON doesn't match a contract. [path] locates the problem.
final class DecodeException implements Exception {
  DecodeException(this.path, this.message);
  final String path;
  final String message;
  @override
  String toString() => 'DecodeException($path): $message';
}

/// Reads one JSON object strictly and reports unread keys.
final class JsonReader {
  JsonReader(Object? json, this.path)
      : _map = json is Map<String, Object?>
            ? json
            : throw DecodeException(path, 'expected an object');

  final Map<String, Object?> _map;
  final String path;
  final Set<String> _read = {};

  String requireString(String key, {int maxLength = 4096}) { /* ... */ }
  String? optionalString(String key, {int maxLength = 4096}) { /* ... */ }
  int requireInt(String key, {int? min, int? max}) { /* ... */ }
  double requireDouble(String key, {double? min, double? max}) { /* rejects non-finite */ }
  bool requireBool(String key) { /* ... */ }
  DateTime requireTimestamp(String key) { /* UTC RFC 3339 only */ }
  T requireObject<T>(String key, T Function(JsonReader r) decode) { /* ... */ }
  List<T> requireList<T>(String key, T Function(Object? item, String path) decode,
      {int maxItems = 32}) { /* ... */ }

  /// Call last: throws if the object had keys nobody read.
  void done() { /* compare _map.keys with _read */ }
}
```

A decoder then reads like this:

```dart
static ArtifactRef fromJson(Object? json, [String path = r'$']) {
  final r = JsonReader(json, path);
  final value = ArtifactRef(
    id: r.requireString('id'),
    sha256: r.requireString('sha256', maxLength: 64),
    mime: r.requireString('mime'),
    bytes: r.requireInt('bytes', min: 1),
  );
  r.done();
  return value;
}
```

Constructors validate the same invariants for values built in code and throw `ArgumentError`. Decoders catch nothing: invalid input surfaces as `DecodeException`.

## 4. Errors

- Workers never throw from `executeTask`. Every failure becomes a `TaskResult` with `status: failed` and a `TaskError` code. Use this mapping:

| Cause | `TaskErrorCode` |
|---|---|
| Request fails `validateRequest`, or a required input is missing or has the wrong type | `invalid_input` (with `field`) |
| Operation not supported by this implementation | `unsupported` |
| Port throws `PortException(unavailable)` or a required model/pack is missing | `unavailable` |
| Deadline passed | `timeout` |
| Cancellation requested | `cancelled` |
| Port returns data that fails validation | `bad_result` |
| Any other unexpected exception | `interrupted`, and the exception is logged through the worker's diagnostic sink |

- Ports (interfaces implemented by other packages) throw `PortException` with a `PortErrorCode` (`unavailable`, `corrupt`, `timeout`, `invalid_argument`). Adapters convert library exceptions into `PortException` at the boundary.
- Never convert a failure into an empty successful result (AGENTS.md section 12). Missing evidence is a gap.
- Gaps are short stable codes, `snake_case`, namespaced by agent: `disease.unknown_topic`, `disease.no_guidance`. Each milestone lists its gap codes.

## 5. Async, deadlines and cancellation

- `ExecutionContext` carries a `Deadline` and a `CancellationToken` (M01).
- `Deadline` uses an injectable `Clock` (monotonic). Tests use a fake clock; no real waiting in unit tests.
- Workers check `context.cancellation.isCancelled` and `context.deadline.isExpired` before and after every port call. Pass the remaining time to ports that accept a timeout.
- Heavy CPU work (image decode, preprocessing, inference) runs off the calling isolate (`Isolate.run` or the inference engine's own isolate).
- Don't leave futures unawaited. Use `unawaited(...)` only with a comment explaining why.

## 6. Tests

- Framework: `package:test` (`flutter_test` in Flutter packages).
- Each public behaviour has a test; each failure mapping in section 4 that a component can produce has a test.
- Use fakes, not mocks: small hand-written classes implementing the port, in `test/fakes/`. Fakes can be programmed to return values, throw `PortException`, delay with the fake clock, or observe cancellation.
- No network, no real models, no real device in unit tests. Real-model and on-device checks are separate, opt-in tests tagged `@Tags(['device'])` or `@Tags(['model'])` and excluded by default via `dart_test.yaml`.
- Test names say the behaviour: `test('rejects a duplicate implementation id', ...)`.
- JSON contracts get: round trip, every rejection rule in section 3 that applies, and one golden JSON fixture per type in `test/fixtures/`.
- Random-input (property) tests use a fixed seed and print it on failure.

## 7. Logging

- Decision and outcome logging follows README decision D4–D6 and milestone M11.
- Components never write files directly. They call a sink interface (`PlacementLogSink`, `DiagnosticSink`); the app supplies the file-backed implementation.
- Logs never contain user text, photos, exact locations, credentials or tokens.

## 8. Python (pack build, ml, simulator)

- Python 3.11+. Each tool folder has `requirements.txt` with pinned versions and a `README.md` with the exact commands.
- Format and lint with `ruff`; tests with `pytest`.
- Inputs and outputs are command-line arguments; no hard-coded paths such as `E:\…`.
- Outputs are deterministic for the same inputs (sorted iteration, fixed timestamps passed as arguments) so hashes are reproducible.
- Ask the user before downloading datasets or model weights; record source URL, licence and SHA-256 of everything downloaded.
- Large inputs and outputs (datasets, weights, generated packs) stay outside git; `.gitignore` covers them.
