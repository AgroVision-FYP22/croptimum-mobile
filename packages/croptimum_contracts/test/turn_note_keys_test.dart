import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('turn note keys are namespaced and told apart from other keys', () {
    expect(
      turnNoteVersionKey('approximate_location'),
      'note:approximate_location',
    );
    expect(isTurnNoteVersionKey('note:approximate_location'), isTrue);
    expect(isTurnNoteVersionKey('location'), isFalse);
    expect(isTurnNoteVersionKey(taskOutputVersionKey('t1')), isFalse);
    expect(turnNoteName('note:one_day_covered'), 'one_day_covered');
  });

  test('turn note keys reject empty or nested names', () {
    expect(() => turnNoteVersionKey(''), throwsArgumentError);
    expect(() => turnNoteVersionKey('a:b'), throwsArgumentError);
    expect(() => turnNoteName('location'), throwsArgumentError);
    expect(() => turnNoteName('note:'), throwsArgumentError);
  });
}
