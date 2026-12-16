import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  /// Matches a [JsonReadException] raised at [path].
  Matcher failsAt(String path) =>
      throwsA(isA<JsonReadException>().having((e) => e.path, 'path', path));

  Object? read(
    Object? json,
    Object? Function(JsonReader r) build, {
    bool ignoreUnknown = false,
  }) => JsonReader.read(json, build, ignoreUnknown: ignoreUnknown);

  test('reads every kind of field', () {
    final json = {
      'v': 1,
      'name': 'rain',
      'count': 2,
      'ok': true,
      'amount': '12.5',
      'at': '2026-12-16T08:30:00.000Z',
      'task': 't1',
      'status': 'partial',
      'nested': {'name': 'x'},
      'items': [
        {'name': 'a'},
        {'name': 'b'},
      ],
      'ids': ['t1', 't2'],
      'note': null,
    };

    final values = JsonReader.read(json, (r) {
      r.version(1);
      return [
        r.string('name'),
        r.integer('count'),
        r.boolean('ok'),
        r.decimal('amount'),
        r.instant('at'),
        r.parsed('task', TaskId.parse),
        r.choice('status', {'ok': 1, 'partial': 2}),
        r.object('nested', (n) => n.string('name')),
        r.objects('items', (n) => n.string('name')),
        r.strings('ids', TaskId.parse),
        r.optional('note', r.string),
        r.optional('missing', r.integer),
      ];
    });

    expect(values, [
      'rain',
      2,
      true,
      Decimal.parse('12.5'),
      Instant.parse('2026-12-16T08:30:00.000Z'),
      TaskId.parse('t1'),
      2,
      'x',
      ['a', 'b'],
      [TaskId.parse('t1'), TaskId.parse('t2')],
      null,
      null,
    ]);
  });

  test('names the field that is wrong', () {
    expect(() => read([], (r) => null), failsAt(r'$'));
    expect(() => read({1: 'x'}, (r) => null), failsAt(r'$'));
    expect(() => read({}, (r) => r.string('a')), failsAt(r'$.a'));
    expect(() => read({'a': 1.5}, (r) => r.integer('a')), failsAt(r'$.a'));
    expect(() => read({'a': null}, (r) => r.string('a')), failsAt(r'$.a'));
    expect(() => read({'a': '1e3'}, (r) => r.decimal('a')), failsAt(r'$.a'));
    expect(
      () => read({'a': 'no'}, (r) => r.choice('a', {'yes': 1})),
      failsAt(r'$.a'),
    );
    expect(() => read({'v': 2}, (r) => r.version(1)), failsAt(r'$.v'));
    expect(
      () => read({
        'a': ['t1', 'T2'],
      }, (r) => r.strings('a', TaskId.parse)),
      failsAt(r'$.a[1]'),
    );
    expect(
      () => read({
        'a': [
          {'b': 1},
        ],
      }, (r) => r.objects('a', (n) => n.string('b'))),
      failsAt(r'$.a[0].b'),
    );
  });

  test('rejects text that is not NFC', () {
    final apart = String.fromCharCodes(const [0x0bc6, 0x0bbe]);

    expect(() => read({'a': apart}, (r) => r.string('a')), failsAt(r'$.a'));
    expect(
      () => read({
        'a': [apart],
      }, (r) => r.strings('a', (s) => s)),
      failsAt(r'$.a[0]'),
    );
  });

  test('rejects unknown fields, also when nested', () {
    final json = {
      'a': {'b': 'x', 'extra': 1},
    };
    Object? build(JsonReader r) => r.object('a', (n) => n.string('b'));

    expect(() => read(json, build), failsAt(r'$.a.extra'));
    expect(read(json, build, ignoreUnknown: true), 'x');
  });

  test('still requires known fields when ignoring unknown ones', () {
    expect(
      () => read({'extra': 1}, (r) => r.string('a'), ignoreUnknown: true),
      failsAt(r'$.a'),
    );
  });

  test('limits list length, with a higher limit on request', () {
    final json = {'a': List.filled(33, 'x')};

    expect(() => read(json, (r) => r.strings('a', (s) => s)), failsAt(r'$.a'));
    expect(read(json, (r) => r.strings('a', (s) => s, max: 64)), hasLength(33));
  });
}
