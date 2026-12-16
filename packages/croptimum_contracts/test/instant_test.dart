import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  const text = '2026-12-16T08:30:00.000Z';

  test('round-trips the standard form', () {
    for (final value in [
      text,
      '1969-07-20T20:17:40.123Z',
      '2028-02-29T23:59:59.999Z',
      '0000-01-01T00:00:00.000Z',
      '9999-12-31T23:59:59.999Z',
    ]) {
      expect(Instant.parse(value).toString(), value);
    }
  });

  test('rejects other spellings and impossible dates', () {
    const bad = [
      '',
      '2026-12-16',
      '2026-12-16T08:30:00Z',
      '2026-12-16T08:30:00.000',
      '2026-12-16T08:30:00.000000Z',
      '2026-12-16T14:00:00.000+05:30',
      '2026-12-16 08:30:00.000Z',
      '2026-12-16T08:30:00.000z',
      '2026-02-30T00:00:00.000Z',
      '2027-02-29T00:00:00.000Z',
      '2026-13-01T00:00:00.000Z',
      '2026-12-16T24:00:00.000Z',
    ];
    for (final value in bad) {
      expect(() => Instant.parse(value), throwsFormatException, reason: value);
    }
  });

  test('converts local time to UTC and drops microseconds', () {
    final utc = DateTime.utc(2026, 12, 16, 8, 30, 0, 0, 999);

    expect(Instant.fromDateTime(utc).toString(), text);
    expect(Instant.fromDateTime(utc.toLocal()).toString(), text);
  });

  test('does arithmetic and ordering', () {
    final issued = Instant.parse(text);
    final limit = issued.add(const Duration(hours: 6));

    expect(limit.toString(), '2026-12-16T14:30:00.000Z');
    expect(limit.difference(issued), const Duration(hours: 6));
    expect(issued.difference(limit), const Duration(hours: -6));
    expect(issued.isBefore(limit), isTrue);
    expect(limit.isAfter(issued), isTrue);
    expect(issued.isAfter(issued), isFalse);
    expect([limit, issued]..sort(), [issued, limit]);
    expect(Instant.fromEpochMs(issued.epochMs), issued);
  });

  test('rejects times outside the four-digit years', () {
    final last = Instant.parse('9999-12-31T23:59:59.999Z');

    expect(() => last.add(const Duration(milliseconds: 1)), throwsRangeError);
  });
}
