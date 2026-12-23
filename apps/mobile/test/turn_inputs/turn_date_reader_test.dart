import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every rule of the date reader, as a table. Today is Friday 2026-12-18 in
/// Sri Lanka. Sinhala and Tamil words are drafts pending native review.
void main() {
  // 12:00 UTC is 17:30 in Sri Lanka, the same day.
  final reader = TurnDateReader(clock: () => DateTime.utc(2026, 12, 18, 12));

  const zwj = 0x200d;
  final sinhalaThursday = 'බ්${String.fromCharCode(zwj)}රහස්පතින්දා';

  void expectDate(
    String question,
    String date, {
    DateSource source = DateSource.words,
    bool oneDay = false,
    String? reason,
  }) {
    final reading = reader.read(question);
    expect(reading, isA<DateRead>(), reason: reason ?? '"$question"');
    final read = reading as DateRead;
    expect(read.date, date, reason: reason ?? '"$question"');
    expect(read.source, source, reason: reason ?? '"$question"');
    expect(read.onlyOneDayCovered, oneDay, reason: reason ?? '"$question"');
  }

  void expectProblem(String question, DateProblem problem) {
    final reading = reader.read(question);
    expect(
      reading,
      isA<DateNeedsClarification>(),
      reason: '"$question" gave $reading',
    );
    expect((reading as DateNeedsClarification).problem, problem);
  }

  group('no date words means today', () {
    for (final question in [
      '',
      'will it rain',
      'is it good to spray, it may rain',
      '1/2 acre of paddy',
      'how is the snow in the hills',
      'tomorrowland',
      'adapt the plan',
      'අදහස් දෙන්න',
    ]) {
      test('"$question"', () {
        expectDate(question, '2026-12-18', source: DateSource.today);
      });
    }
  });

  group('today', () {
    for (final question in [
      'weather today',
      'TODAY',
      'rain tonight?',
      'rain now',
      'is it raining right now',
      'අද වැස්සද',
      'අදට කාලගුණය',
      'ada wessada',
      'இன்று மழையா',
      'இன்றைக்கு மழை வருமா',
      'indru mazhai',
    ]) {
      test('"$question"', () => expectDate(question, '2026-12-18'));
    }
  });

  group('tomorrow', () {
    for (final question in [
      'weather tomorrow',
      'Tomorrow?',
      'tmrw rain',
      'හෙට වැස්සද',
      'heta wessada',
      'நாளை மழையா',
      'நாளைக்கு மழை',
      'naalai mazhai',
    ]) {
      test('"$question"', () => expectDate(question, '2026-12-19'));
    }
  });

  group('the day after tomorrow', () {
    for (final question in [
      'rain the day after tomorrow',
      'day after tomorrow',
      'anidda wessada',
      'අනිද්දා වැස්සද',
      'நாளை மறுநாள் மழையா',
    ]) {
      test('"$question"', () => expectDate(question, '2026-12-20'));
    }
  });

  group('weekday names are the next one, today included', () {
    final cases = <String, String>{
      'friday': '2026-12-18',
      'saturday': '2026-12-19',
      'sunday': '2026-12-20',
      'monday': '2026-12-21',
      'tuesday': '2026-12-22',
      'wednesday': '2026-12-23',
      'thursday': '2026-12-24',
      'on Monday': '2026-12-21',
      'සඳුදා': '2026-12-21',
      'අඟහරුවාදා': '2026-12-22',
      'බදාදා': '2026-12-23',
      'සිකුරාදා': '2026-12-18',
      'සෙනසුරාදා': '2026-12-19',
      'ඉරිදාට': '2026-12-20',
      'திங்கள்': '2026-12-21',
      'செவ்வாய்க்கிழமை': '2026-12-22',
      'புதன்': '2026-12-23',
      'வியாழன்': '2026-12-24',
      'வெள்ளி': '2026-12-18',
      'சனிக்கிழமை': '2026-12-19',
      'ஞாயிறு': '2026-12-20',
    };
    cases.forEach((question, date) {
      test('"$question"', () => expectDate(question, date));
    });

    test('Sinhala Thursday, typed with or without the joiner', () {
      expectDate(sinhalaThursday, '2026-12-24');
      expectDate('බ්රහස්පතින්දා', '2026-12-24');
    });
  });

  group('written dates', () {
    final cases = <String, String>{
      '2026-12-25': '2026-12-25',
      '2027-1-2': '2027-01-02',
      '25/12/2026': '2026-12-25',
      '25/12': '2026-12-25',
      '2/1': '2027-01-02',
      '25 Dec': '2026-12-25',
      '25 december': '2026-12-25',
      '25th of December': '2026-12-25',
      '25 Dec 2026': '2026-12-25',
      'December 25': '2026-12-25',
      'Dec 25th, 2026': '2026-12-25',
      'rain on 20 Dec please': '2026-12-20',
      '2 Jan': '2027-01-02',
      '1/1 spray': '2027-01-01',
    };
    cases.forEach((question, date) {
      test('"$question"', () => expectDate(question, date));
    });

    test('"3/4 acre" is an amount, so tomorrow is still tomorrow', () {
      expectDate('3/4 acre of paddy tomorrow', '2026-12-19');
      expectDate('3/4 acre', '2026-12-18', source: DateSource.today);
    });

    test('the same day written twice is one day', () {
      expectDate('25 Dec, that is 2026-12-25', '2026-12-25');
    });
  });

  group('the horizon', () {
    test('today plus 15 days is the last day accepted', () {
      expectDate('2027-01-02', '2027-01-02');
      expectProblem('2027-01-03', DateProblem.tooFarAhead);
    });

    test('far dates are too far ahead', () {
      expectProblem('2027-06-01', DateProblem.tooFarAhead);
      expectProblem('3 Jan', DateProblem.tooFarAhead);
      expectProblem('1 Oct', DateProblem.tooFarAhead);
      expectProblem('5/1', DateProblem.tooFarAhead);
    });

    test('the horizon can be set', () {
      final short = TurnDateReader(
        clock: () => DateTime.utc(2026, 12, 18, 12),
        horizonDays: 3,
      );
      expect((short.read('2026-12-21') as DateRead).date, '2026-12-21');
      expect(
        (short.read('2026-12-22') as DateNeedsClarification).problem,
        DateProblem.tooFarAhead,
      );
    });
  });

  group('past dates', () {
    for (final question in [
      'yesterday',
      'rain yesterday?',
      'ඊයේ වැස්සද',
      'நேற்று மழையா',
      '2026-12-17',
      '2025-12-18',
      '10 Dec',
      '20 Nov',
      '17/12',
    ]) {
      test('"$question"', () => expectProblem(question, DateProblem.past));
    }
  });

  group('words about time that cannot be read', () {
    for (final question in [
      'next week',
      'next month',
      'this weekend',
      'weekend weather',
      'in december',
      'on the 5th',
      '3 days ago',
      '20/12/26',
      '2026-02-30',
      '31/04',
      '32 Dec',
      '2026-13-01',
    ]) {
      test(
        '"$question"',
        () => expectProblem(question, DateProblem.unreadable),
      );
    }
  });

  group('two different days are not guessed between', () {
    for (final question in [
      'today or tomorrow',
      'friday and monday',
      '25 Dec or 26 Dec',
      'අද හෙට',
    ]) {
      test('"$question"', () => expectProblem(question, DateProblem.ambiguous));
    }

    test('a word and a written date for the same day agree', () {
      expectDate('tomorrow, 19 Dec', '2026-12-19');
    });
  });

  group('a time gone by is background to the day asked about', () {
    final cases = <String, String>{
      'I sprayed three weeks ago, will it rain tomorrow?': '2026-12-19',
      'I sprayed a few days ago will it rain tomorrow': '2026-12-19',
      'It rained yesterday. Can I spray today?': '2026-12-18',
      'planted last month, rain on saturday?': '2026-12-19',
      'I sprayed last monday, will it rain on tuesday?': '2026-12-22',
      'I planted on 10 Dec, will it rain tomorrow?': '2026-12-19',
      'it is hot right now, will it rain tomorrow?': '2026-12-19',
      'I am in Colombo now so will it rain there on sunday': '2026-12-20',
    };
    cases.forEach((question, date) {
      test('"$question"', () => expectDate(question, date));
    });

    test('and to a span', () {
      expectDate(
        'I sprayed 3 days ago, how is the rain this week?',
        '2026-12-18',
        oneDay: true,
      );
    });

    for (final question in [
      'did it rain yesterday and will it rain tomorrow?',
      'how much did it rain last week, and tomorrow?',
      'yesterday or tomorrow',
      'was it hot on 10 Dec, and tomorrow?',
      'should I spray now or tomorrow?',
      'now or tomorrow',
      'should I spray now, will it rain tomorrow?',
      'I sprayed yesterday, today or tomorrow for rain?',
    ]) {
      test('"$question" is still asked about', () {
        expectProblem(question, DateProblem.ambiguous);
      });
    }

    test('the day of a price is not the day of the forecast', () {
      for (final question in [
        "Rain tomorrow, plus today's tomato price",
        'price of beans today, and will it rain tomorrow?',
        "yesterday's market rate, and rain tomorrow",
      ]) {
        expectDate(question, '2026-12-19');
      }
      expectDate(
        "today's coconut price",
        '2026-12-18',
        source: DateSource.today,
      );
      expectProblem('rain today or tomorrow', DateProblem.ambiguous);
    });

    test('alone it is still a problem', () {
      expectProblem('rain last week', DateProblem.unreadable);
      expectProblem('rain last monday', DateProblem.past);
      expectProblem('a few days ago', DateProblem.unreadable);
    });

    test('it does not excuse words that cannot be read', () {
      expectProblem(
        'I sprayed yesterday, rain next week?',
        DateProblem.unreadable,
      );
    });
  });

  group('spans give one day and say so', () {
    for (final question in [
      'this week',
      'the next few days',
      'coming days',
      'rest of the week',
      'මේ සතිය',
      'இந்த வாரம்',
    ]) {
      test('"$question"', () {
        expectDate(question, '2026-12-18', oneDay: true);
      });
    }

    test('a named day beats a span', () {
      expectDate('this week on saturday', '2026-12-19');
    });
  });

  group('the date picker', () {
    test('wins over words', () {
      final reading = reader.read('tomorrow', picked: '2026-12-22');

      expect(reading, isA<DateRead>());
      expect((reading as DateRead).date, '2026-12-22');
      expect(reading.source, DateSource.picker);
    });

    test('is still held to the past and the horizon', () {
      expect(
        (reader.read(
          '',
          picked: '2026-12-17',
        ) as DateNeedsClarification).problem,
        DateProblem.past,
      );
      expect(
        (reader.read(
          '',
          picked: '2027-02-01',
        ) as DateNeedsClarification).problem,
        DateProblem.tooFarAhead,
      );
    });

    test('must be a real day', () {
      for (final bad in ['abc', '2026-02-30', '18/12/2026', '']) {
        expect(
          (reader.read('', picked: bad) as DateNeedsClarification).problem,
          DateProblem.unreadable,
          reason: bad,
        );
      }
    });
  });

  group('the day is a Sri Lanka day', () {
    test('18:29 UTC is still the 18th at 23:59 local time', () {
      final late = TurnDateReader(
        clock: () => DateTime.utc(2026, 12, 18, 18, 29),
      );

      expect((late.read('today') as DateRead).date, '2026-12-18');
    });

    test('18:30 UTC is already the 19th', () {
      final next = TurnDateReader(
        clock: () => DateTime.utc(2026, 12, 18, 18, 30),
      );

      expect((next.read('today') as DateRead).date, '2026-12-19');
      expect((next.read('tomorrow') as DateRead).date, '2026-12-20');
      expect((next.read('friday') as DateRead).date, '2026-12-25');
    });

    test('a local clock time is converted, not read as Sri Lanka time', () {
      final local = TurnDateReader(
        clock: () => DateTime(2026, 12, 18, 12).toLocal(),
      );

      expect(local.read('today'), isA<DateRead>());
    });

    test('the year turns over', () {
      final newYear = TurnDateReader(
        clock: () => DateTime.utc(2026, 12, 31, 20),
      );

      expect((newYear.read('today') as DateRead).date, '2027-01-01');
      expect((newYear.read('2 Jan') as DateRead).date, '2027-01-02');
    });
  });
}
