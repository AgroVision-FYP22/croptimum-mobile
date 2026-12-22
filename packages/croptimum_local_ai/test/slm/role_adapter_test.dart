import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('identity covers the content and the scale', () {
    final adapter = RoleAdapter(sha256: 'A' * 64);
    expect(adapter.identity, '${'a' * 64}@1.0');
    expect(RoleAdapter(sha256: 'b' * 64).identity, isNot(adapter.identity));
    expect(
      RoleAdapter(sha256: 'a' * 64, scale: 0.5).identity,
      isNot(adapter.identity),
    );
  });

  test('rejects a malformed hash and a scale that would drop the adapter', () {
    expect(() => RoleAdapter(sha256: 'abc'), throwsArgumentError);
    for (final scale in [0.0, -1.0, double.nan, double.infinity]) {
      expect(
        () => RoleAdapter(sha256: 'a' * 64, scale: scale),
        throwsArgumentError,
      );
    }
  });
}
