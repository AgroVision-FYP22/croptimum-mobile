import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('is not cancelled until the source says so', () {
    final source = CancellationSource();
    expect(source.token.isCancelled, isFalse);
    source.cancel();
    expect(source.token.isCancelled, isTrue);
  });

  test('completes whenCancelled, also for a late listener', () async {
    final source = CancellationSource();
    final early = source.token.whenCancelled;
    source.cancel();
    await expectLater(early, completes);
    await expectLater(source.token.whenCancelled, completes);
  });

  test('ignores a second cancel', () {
    final source = CancellationSource()..cancel();
    expect(source.cancel, returnsNormally);
  });
}
