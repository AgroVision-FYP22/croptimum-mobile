import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

JsonReader reader(Map<String, Object?> json) => JsonReader(json, r'$');

void main() {
  test('rejects a value that is not an object', () {
    expect(() => JsonReader(<Object?>[], r'$.a'), throwsDecodeAt(r'$.a'));
    expect(() => JsonReader(null, r'$'), throwsDecodeAt(r'$'));
  });

  test('rejects an unknown field', () {
    final r = reader({'a': 'x', 'extra': 1})..requireString('a');
    expect(r.done, throwsDecodeAt(r'$.extra'));
  });

  test('rejects a missing required field', () {
    expect(() => reader({}).requireString('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({}).requireInt('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({}).requireDouble('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({}).requireBool('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({}).requireTimestamp('a'), throwsDecodeAt(r'$.a'));
  });

  test('accepts an absent optional field', () {
    final r = reader({});
    expect(r.optionalString('a'), isNull);
    expect(r.optionalInt('b'), isNull);
    expect(r.optionalTimestamp('c'), isNull);
    expect(r.optionalObject('d', (_) => 1), isNull);
    r.done();
  });

  test('rejects an explicit null for an optional field', () {
    expect(
      () => reader({'a': null}).optionalString('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(() => reader({'a': null}).optionalInt('a'), throwsDecodeAt(r'$.a'));
    expect(
      () => reader({'a': null}).optionalTimestamp('a'),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('rejects wrong types', () {
    expect(() => reader({'a': 1}).requireString('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': '1'}).requireInt('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': 1.0}).requireInt('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': '1'}).requireDouble('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': 1}).requireBool('a'), throwsDecodeAt(r'$.a'));
    expect(
      () => reader({'a': 1}).requireList('a', JsonReader.asString),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 1}).requireObject('a', (_) => 1),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('accepts a whole number where a double is expected', () {
    expect(reader({'a': 1}).requireDouble('a'), 1.0);
  });

  test('reads an optional boolean', () {
    expect(reader({}).optionalBool('a'), isNull);
    expect(reader({'a': false}).optionalBool('a'), isFalse);
    expect(() => reader({'a': 1}).optionalBool('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': null}).optionalBool('a'), throwsDecodeAt(r'$.a'));
  });

  test('rejects non-finite numbers', () {
    for (final value in [double.nan, double.infinity]) {
      expect(
        () => reader({'a': value}).requireDouble('a'),
        throwsDecodeAt(r'$.a'),
      );
    }
  });

  test('rejects numbers out of range', () {
    expect(
      () => reader({'a': 0}).requireInt('a', min: 1),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 9}).requireInt('a', max: 8),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 1.5}).requireDouble('a', max: 1),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': -0.1}).requireDouble('a', min: 0),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('rejects empty, over-long and badly formed strings', () {
    expect(() => reader({'a': ''}).requireString('a'), throwsDecodeAt(r'$.a'));
    expect(() => reader({'a': ''}).optionalString('a'), throwsDecodeAt(r'$.a'));
    expect(
      () => reader({'a': 'abc'}).requireString('a', maxLength: 2),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 'x' * 4097}).requireString('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 'x1'}).requireString('a', pattern: RegExp(r'^x$')),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('rejects a list longer than its bound, 32 by default', () {
    final json = <String, Object?>{'a': List<Object?>.filled(33, 'x')};
    expect(
      () => reader(json).requireList('a', JsonReader.asString),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('rejects a list shorter than its minimum', () {
    expect(
      () =>
          reader({'a': <Object?>[]})
              .requireList('a', JsonReader.asString, minItems: 1),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('reports the index of a bad list item', () {
    expect(
      () => reader({
        'a': <Object?>['x', 2],
      }).requireList('a', JsonReader.asString),
      throwsDecodeAt(r'$.a[1]'),
    );
  });

  test('rejects unknown fields in a nested object', () {
    expect(
      () => reader({
        'a': <String, Object?>{'b': 1},
      }).requireObject('a', (_) => 1),
      throwsDecodeAt(r'$.a.b'),
    );
  });

  test('reads a map and rejects bad keys, nulls and excess entries', () {
    final keys = RegExp(r'^[a-z]+$');
    Map<String, String> read(Map<String, Object?> map, {int max = 32}) =>
        reader({'m': map}).requireMap(
          'm',
          JsonReader.asString,
          keyPattern: keys,
          maxEntries: max,
        );

    expect(read({'a': 'x'}), {'a': 'x'});
    expect(() => read({'A': 'x'}), throwsDecodeAt(r'$.m.A'));
    expect(() => read({'a': null}), throwsDecodeAt(r'$.m.a'));
    expect(() => read({'a': 'x', 'b': 'y'}, max: 1), throwsDecodeAt(r'$.m'));
  });

  test('reads a UTC timestamp with milliseconds', () {
    final value = reader({'t': '2026-12-14T10:30:05.120Z'})
        .requireTimestamp('t');
    expect(value, DateTime.utc(2026, 12, 14, 10, 30, 5, 120));
    expect(value.isUtc, isTrue);
  });

  test('rejects other timestamp forms', () {
    for (final bad in [
      '2026-12-14T10:30:05.120+00:00',
      '2026-12-14T10:30:05.120+05:30',
      '2026-12-14T10:30:05.120',
      '2026-12-14T10:30:05Z',
      '2026-12-14T10:30:05.120456Z',
      '2026-13-14T10:30:05.120Z',
      '2026-02-30T10:30:05.120Z',
    ]) {
      expect(
        () => reader({'t': bad}).requireTimestamp('t'),
        throwsDecodeAt(r'$.t'),
        reason: bad,
      );
    }
  });

  test('writes timestamps with milliseconds, dropping microseconds', () {
    expect(
      JsonWrite.toUtcIso(DateTime.utc(2026, 1, 2, 3, 4, 5, 6, 789)),
      '2026-01-02T03:04:05.006Z',
    );
  });

  test('reads an enum by its wire name and rejects others', () {
    ExecutionSite read(Map<String, Object?> json) =>
        reader(json).requireEnum('s', ExecutionSite.fromWire);

    expect(read({'s': 'cloud'}), ExecutionSite.cloud);
    expect(() => read({'s': 'edge'}), throwsDecodeAt(r'$.s'));
    expect(() => read({'s': 1}), throwsDecodeAt(r'$.s'));
    expect(() => read({}), throwsDecodeAt(r'$.s'));
  });

  test('reads an optional double', () {
    expect(reader({}).optionalDouble('a'), isNull);
    expect(reader({'a': 2}).optionalDouble('a'), 2.0);
    expect(reader({'a': 0.5}).optionalDouble('a', min: 0, max: 1), 0.5);
    expect(
      () => reader({'a': null}).optionalDouble('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': '1'}).optionalDouble('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': double.nan}).optionalDouble('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': double.infinity}).optionalDouble('a'),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': 1.5}).optionalDouble('a', max: 1),
      throwsDecodeAt(r'$.a'),
    );
    expect(
      () => reader({'a': -1}).optionalDouble('a', min: 0),
      throwsDecodeAt(r'$.a'),
    );
  });

  test('reads an optional enum', () {
    expect(reader({}).optionalEnum('s', ExecutionSite.fromWire), isNull);
    expect(
      reader({'s': 'local'}).optionalEnum('s', ExecutionSite.fromWire),
      ExecutionSite.local,
    );
    expect(
      () => reader({'s': 'edge'}).optionalEnum('s', ExecutionSite.fromWire),
      throwsDecodeAt(r'$.s'),
    );
    expect(
      () => reader({'s': null}).optionalEnum('s', ExecutionSite.fromWire),
      throwsDecodeAt(r'$.s'),
    );
  });

  test('rejects an explicit null for a required field', () {
    final reads = <String, Object? Function(JsonReader r)>{
      'string': (r) => r.requireString('a'),
      'int': (r) => r.requireInt('a'),
      'double': (r) => r.requireDouble('a'),
      'bool': (r) => r.requireBool('a'),
      'timestamp': (r) => r.requireTimestamp('a'),
      'enum': (r) => r.requireEnum('a', ExecutionSite.fromWire),
      'object': (r) => r.requireObject('a', (_) => 1),
      'list': (r) => r.requireList('a', JsonReader.asString),
    };
    for (final MapEntry(:key, value: read) in reads.entries) {
      expect(
        () => read(reader({'a': null})),
        throwsDecodeAt(r'$.a'),
        reason: key,
      );
    }
  });

  test('rejects an explicit null for an optional object', () {
    expect(
      () => reader({'a': null}).optionalObject('a', (_) => 1),
      throwsDecodeAt(r'$.a'),
    );
  });
}
