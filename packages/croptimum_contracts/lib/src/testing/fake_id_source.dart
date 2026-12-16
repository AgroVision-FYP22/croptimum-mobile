import '../common/clock.dart';

/// Returns the same sequence of UUIDs on every run.
final class FakeIdSource implements IdSource {
  int _count = 0;

  @override
  String uuid() {
    _count++;
    final tail = _count.toRadixString(16).padLeft(12, '0');
    return '00000000-0000-4000-8000-$tail';
  }
}
