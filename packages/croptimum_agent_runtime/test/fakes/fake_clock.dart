import 'package:croptimum_contracts/croptimum_contracts.dart';

/// A clock that moves only when a test says so.
final class FakeClock implements Clock {
  Duration _elapsed = Duration.zero;

  @override
  Duration get elapsed => _elapsed;

  @override
  DateTime nowUtc() => DateTime.utc(2026, 12, 14, 10).add(_elapsed);

  void advance(Duration by) => _elapsed += by;
}
