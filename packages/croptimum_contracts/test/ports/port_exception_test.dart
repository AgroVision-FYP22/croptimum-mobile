import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('decodes each wire name', () {
    expect(PortErrorCode.values.map((c) => c.wireName), [
      'unavailable',
      'corrupt',
      'timeout',
      'invalid_argument',
    ]);
    for (final code in PortErrorCode.values) {
      expect(PortErrorCode.fromWire(code.wireName, r'$.code'), code);
    }
    expect(
      () => PortErrorCode.fromWire('lost', r'$.code'),
      throwsDecodeAt(r'$.code'),
    );
  });

  test('describes itself with its code', () {
    expect(
      PortException(PortErrorCode.corrupt, 'bad pack').toString(),
      'PortException(corrupt): bad pack',
    );
    expect(
      PortException(PortErrorCode.timeout).toString(),
      'PortException(timeout)',
    );
  });
}
