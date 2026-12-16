import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  const uuid = '3f2b8c1e-9a4d-4e6f-8b21-0c5d7e9f1a2b';
  final digest = 'a1' * 32;

  test('accepts valid values and prints them unchanged', () {
    expect(SessionId.parse(uuid).value, uuid);
    expect(TurnId.parse(uuid).toString(), uuid);
    expect(InvocationId.parse(uuid).value, uuid);
    expect(RequestId.parse(uuid).value, uuid);
    expect(TaskId.parse('synth').value, 'synth');
    expect(TaskId.parse('t1.retry_2').value, 't1.retry_2');
    expect(Sha256.parse(digest).value, digest);
  });

  test('rejects malformed UUIDs', () {
    final bad = [
      '',
      't1',
      uuid.toUpperCase(),
      uuid.replaceAll('-', ''),
      '{$uuid}',
      '$uuid\n',
      uuid.substring(1),
    ];
    for (final text in bad) {
      expect(() => TurnId.parse(text), throwsFormatException, reason: text);
    }
  });

  test('rejects malformed task names', () {
    for (final text in ['', 'T1', 't 1', 't-1', 't1\n', 'a' * 41]) {
      expect(() => TaskId.parse(text), throwsFormatException, reason: text);
    }
    expect(TaskId.parse('a' * 40).value, hasLength(40));
  });

  test('rejects malformed digests', () {
    for (final text in ['', 'a' * 63, 'a' * 65, 'A' * 64, 'g' * 64]) {
      expect(() => Sha256.parse(text), throwsFormatException, reason: text);
    }
  });

  test('compares by kind and text', () {
    expect(TurnId.parse(uuid), TurnId.parse(uuid));
    expect(TurnId.parse(uuid).hashCode, TurnId.parse(uuid).hashCode);
    expect(TurnId.parse(uuid), isNot(RequestId.parse(uuid)));
    expect({TurnId.parse(uuid), RequestId.parse(uuid)}, hasLength(2));
  });
}
