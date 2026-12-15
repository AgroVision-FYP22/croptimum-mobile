import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('sharing_policy');
    const policy = SharingPolicy(allowPhotoUpload: true);
    expect(wire(policy.toJson()), json);
    expect(wire(SharingPolicy.fromJson(json).toJson()), json);
  });

  test('shares nothing by default', () {
    expect(const SharingPolicy().toJson(), {
      'allowPhotoUpload': false,
      'allowLocation': false,
      'allowHistory': false,
    });
  });

  test('rejects an unknown field', () {
    final json = fixture('sharing_policy')..['allowAll'] = true;
    expect(() => SharingPolicy.fromJson(json), throwsDecodeAt(r'$.allowAll'));
  });

  test('rejects a missing field, a null and a wrong type', () {
    expect(
      () => SharingPolicy.fromJson(
        fixture('sharing_policy')..remove('allowHistory'),
      ),
      throwsDecodeAt(r'$.allowHistory'),
    );
    expect(
      () => SharingPolicy.fromJson(
        fixture('sharing_policy')..['allowLocation'] = null,
      ),
      throwsDecodeAt(r'$.allowLocation'),
    );
    expect(
      () => SharingPolicy.fromJson(
        fixture('sharing_policy')..['allowLocation'] = 1,
      ),
      throwsDecodeAt(r'$.allowLocation'),
    );
  });
}
