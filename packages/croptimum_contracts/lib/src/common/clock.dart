import 'instant.dart';

/// Supplies the current time, so that time-dependent rules can be tested.
abstract interface class Clock {
  Instant now();
}

/// Supplies new lowercase UUIDs, so that runs can be replayed in tests.
abstract interface class IdSource {
  String uuid();
}
