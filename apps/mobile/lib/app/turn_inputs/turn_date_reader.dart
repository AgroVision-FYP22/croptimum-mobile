import 'package:croptimum_agents/croptimum_agents.dart' show weatherHorizonDays;
import 'package:croptimum_contracts/croptimum_contracts.dart' show isLocalDate;

/// Why a date could not be used. The farmer is asked again in plain words.
enum DateProblem {
  /// The date has already gone by.
  past,

  /// The date is beyond the days a forecast can cover.
  tooFarAhead,

  /// The question has words or numbers about a date that could not be read.
  unreadable,

  /// The question names more than one different day.
  ambiguous,
}

/// Where a date came from.
enum DateSource { picker, words, today }

sealed class DateReading {
  const DateReading();
}

/// A date the forecast can be asked for.
final class DateRead extends DateReading {
  const DateRead(
    this.date, {
    required this.source,
    this.onlyOneDayCovered = false,
  });

  /// `YYYY-MM-DD`, in Sri Lanka time.
  final String date;
  final DateSource source;

  /// The question asked for a span ("this week") but one day is covered.
  final bool onlyOneDayCovered;

  @override
  String toString() => 'DateRead($date, ${source.name})';
}

/// The question has to be asked again.
final class DateNeedsClarification extends DateReading {
  const DateNeedsClarification(this.problem);

  final DateProblem problem;

  @override
  String toString() => 'DateNeedsClarification(${problem.name})';
}

/// Reads the day a question is about, with fixed rules and no language model.
///
/// Days are Sri Lanka days (UTC+5:30). A day chosen on a picker wins over
/// words. A question with no date words means today. Anything that looks like
/// a date but cannot be read is not guessed: the farmer is asked.
///
/// The Sinhala and Tamil words are drafts and need a native speaker's review.
class TurnDateReader {
  TurnDateReader({DateTime Function()? clock, this.horizonDays})
    : _clock = clock ?? DateTime.now;

  /// How many days ahead are accepted. Defaults to the weather horizon.
  final int? horizonDays;
  final DateTime Function() _clock;

  int get _horizon => horizonDays ?? weatherHorizonDays;

  /// A date without a year that went by this many days ago, or fewer, is read
  /// as a past date this year.
  static const _recentDays = 60;

  /// Today in Sri Lanka, as a UTC midnight so day arithmetic is exact.
  DateTime get today {
    final local = _clock().toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateTime.utc(local.year, local.month, local.day);
  }

  DateReading read(String question, {String? picked}) {
    final start = today;
    if (picked != null) {
      if (!isLocalDate(picked)) {
        return const DateNeedsClarification(DateProblem.unreadable);
      }
      return _check(
        DateTime.parse('${picked}T00:00:00.000Z'),
        start,
        DateSource.picker,
      );
    }

    final scan = _Scan(_normalise(question));
    final hits = <_Hit>[];

    _isoDates(scan, hits, start);
    _slashDates(scan, hits, start);
    _namedDates(scan, hits, start);
    _relativeWords(scan, hits, start);
    _weekdays(scan, hits, start);
    _spans(scan, hits, start);
    _unreadable(scan);

    if (scan.problem != null) return DateNeedsClarification(scan.problem!);
    if (hits.isEmpty) {
      return DateRead(_format(start), source: DateSource.today);
    }
    // A concrete day beats a loose span such as "this week".
    final concrete = hits.where((hit) => !hit.span).toList();
    final used = concrete.isEmpty ? hits : concrete;
    final days = used.map((hit) => hit.date).toSet();
    if (days.length > 1) {
      return const DateNeedsClarification(DateProblem.ambiguous);
    }
    final reading = _check(
      days.single,
      start,
      DateSource.words,
      onlyOne: concrete.isEmpty,
    );
    return reading;
  }

  DateReading _check(
    DateTime date,
    DateTime start,
    DateSource source, {
    bool onlyOne = false,
  }) {
    final ahead = date.difference(start).inDays;
    if (ahead < 0) return const DateNeedsClarification(DateProblem.past);
    if (ahead > _horizon) {
      return const DateNeedsClarification(DateProblem.tooFarAhead);
    }
    return DateRead(_format(date), source: source, onlyOneDayCovered: onlyOne);
  }

  // -- explicit dates ------------------------------------------------------

  void _isoDates(_Scan scan, List<_Hit> hits, DateTime start) {
    scan.consume(RegExp(r'(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)'), (m) {
      final date = _calendar(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
      );
      if (date == null) {
        scan.fail(DateProblem.unreadable);
      } else {
        hits.add(_Hit(date));
      }
      return true;
    });
  }

  void _slashDates(_Scan scan, List<_Hit> hits, DateTime start) {
    // "3/4 acre" is a quantity, not 3 April.
    final quantity = RegExp(
      r'\s*(?:(?:acres?|ac|ha|hectares?|kg|g|l|litres?|liters?|ml|perch(?:es)?)\b|%)',
    );
    scan.consume(
      RegExp(r'(?<![\d/])(\d{1,2})/(\d{1,2})(?:/(\d{4}))?(?![\d/])'),
      (m) {
        final rest = scan.text.substring(m.end);
        // Read as an amount and set aside, so it is not read as a date.
        if (quantity.matchAsPrefix(rest) != null) return true;
        final day = int.parse(m.group(1)!);
        final month = int.parse(m.group(2)!);
        final year = m.group(3);
        final date = _dayMonth(
          day,
          month,
          year == null ? null : int.parse(year),
          start,
        );
        if (date == null) {
          scan.fail(DateProblem.unreadable);
        } else {
          hits.add(_Hit(date));
        }
        return true;
      },
    );
  }

  void _namedDates(_Scan scan, List<_Hit> hits, DateTime start) {
    final months = _monthNames.keys.join('|');
    // "20 Dec", "20th of December 2026"
    scan.consume(
      RegExp(
        '(?<![\\d\\p{L}])(\\d{1,2})(?:st|nd|rd|th)?\\s*(?:of\\s+)?'
        '($months)(?![\\p{L}])(?:,?\\s*(\\d{4})(?!\\d))?',
        unicode: true,
      ),
      (m) {
        _named(scan, hits, start, m.group(1)!, m.group(2)!, m.group(3));
        return true;
      },
    );
    // "Dec 20", "December 20th, 2026"
    scan.consume(
      RegExp(
        '(?<![\\p{L}])($months)\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?!\\d)'
        '(?:,?\\s*(\\d{4})(?!\\d))?',
        unicode: true,
      ),
      (m) {
        _named(scan, hits, start, m.group(2)!, m.group(1)!, m.group(3));
        return true;
      },
    );
  }

  void _named(
    _Scan scan,
    List<_Hit> hits,
    DateTime start,
    String day,
    String month,
    String? year,
  ) {
    final date = _dayMonth(
      int.parse(day),
      _monthNames[month]!,
      year == null ? null : int.parse(year),
      start,
    );
    if (date == null) {
      scan.fail(DateProblem.unreadable);
    } else {
      hits.add(_Hit(date));
    }
  }

  /// A day and month. Without a year, this year's is meant, or next year's
  /// when this year's went by long ago.
  DateTime? _dayMonth(int day, int month, int? year, DateTime start) {
    if (year != null) return _calendar(year, month, day);
    final thisYear = _calendar(start.year, month, day);
    if (thisYear == null) {
      // 29 February in a year without one: try next year before giving up.
      return _calendar(start.year + 1, month, day);
    }
    if (!thisYear.isBefore(start)) return thisYear;
    final nextYear = _calendar(start.year + 1, month, day);
    if (nextYear == null) return thisYear;
    // A day that went by recently is a past day. One long gone is read as the
    // coming year's, which is then judged against the forecast horizon.
    final wentBy = start.difference(thisYear).inDays;
    return wentBy <= _recentDays ? thisYear : nextYear;
  }

  DateTime? _calendar(int year, int month, int day) {
    if (year < 2000 || year > 2200) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final date = DateTime.utc(year, month, day);
    return date.month == month ? date : null; // 30 February rolls over.
  }

  // -- words ---------------------------------------------------------------

  void _relativeWords(_Scan scan, List<_Hit> hits, DateTime start) {
    // Longest phrases first, so "day after tomorrow" is not read as
    // "tomorrow".
    for (final entry in _relative) {
      scan.consumeWords(entry.words, (_) {
        hits.add(_Hit(start.add(Duration(days: entry.days))));
      });
    }
  }

  void _weekdays(_Scan scan, List<_Hit> hits, DateTime start) {
    for (final entry in _weekdayWords.entries) {
      scan.consumeWords(entry.value, (_) {
        final ahead = (entry.key - start.weekday) % 7;
        hits.add(_Hit(start.add(Duration(days: ahead))));
      });
    }
  }

  void _spans(_Scan scan, List<_Hit> hits, DateTime start) {
    scan.consumeWords(_spanWords, (_) => hits.add(_Hit(start, span: true)));
  }

  void _unreadable(_Scan scan) {
    scan.consumeWords(_pastWords, (_) => scan.fail(DateProblem.past));
    scan.consumeWords(_unreadableWords, (_) {
      scan.fail(DateProblem.unreadable);
    });
    // Full month names with no day, and numbers left over that still look like
    // a date, are not guessed.
    scan.consumeWords([
      for (final name in _monthNames.keys)
        if (name.length > 3 && name != 'may') name,
    ], (_) => scan.fail(DateProblem.unreadable));
    for (final pattern in [
      RegExp(r'(?<![\d/])\d{1,2}\s*/\s*\d{1,2}'),
      RegExp(r'(?<!\d)\d{4}-\d{1,2}'),
      RegExp(r'(?<![\d\p{L}])\d{1,2}(st|nd|rd|th)(?![\p{L}])', unicode: true),
    ]) {
      if (pattern.hasMatch(scan.text)) scan.fail(DateProblem.unreadable);
    }
  }

  // -- text ----------------------------------------------------------------

  /// Lower case, one space between words, and the zero-width joiners that
  /// Sinhala writers often leave out removed. Not Unicode-normalised: the
  /// word lists are written in the form people usually type.
  static String _normalise(String text) =>
      _stripJoiners(text.toLowerCase()).replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _stripJoiners(String text) =>
      text.replaceAll(RegExp('[​‌‍﻿]'), '');

  static String _format(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class _Hit {
  _Hit(this.date, {this.span = false});

  final DateTime date;

  /// A loose span such as "this week".
  final bool span;
}

/// The question text, with what has been read blanked out so that no part is
/// read twice.
class _Scan {
  _Scan(this.text);

  String text;
  DateProblem? problem;

  void fail(DateProblem next) {
    // A date that has gone is the more useful thing to tell the farmer.
    problem ??= next;
  }

  /// Calls [handle] for each match and blanks it. [handle] returns false to
  /// leave a match alone.
  void consume(RegExp pattern, bool Function(Match match) handle) {
    final blanks = <Match>[];
    for (final match in pattern.allMatches(text)) {
      if (handle(match)) blanks.add(match);
    }
    for (final match in blanks) {
      text = text.replaceRange(
        match.start,
        match.end,
        ' ' * (match.end - match.start),
      );
    }
  }

  void consumeWords(List<String> words, void Function(Match match) handle) {
    final sorted = [...words]..sort((a, b) => b.length.compareTo(a.length));
    final alternatives = sorted.map(RegExp.escape).join('|');
    consume(
      RegExp(
        '(?<![\\p{L}\\p{M}\\p{N}])($alternatives)(?![\\p{L}\\p{M}\\p{N}])',
        unicode: true,
      ),
      (match) {
        handle(match);
        return true;
      },
    );
  }
}

const _monthNames = <String, int>{
  'january': 1,
  'jan': 1,
  'february': 2,
  'feb': 2,
  'march': 3,
  'mar': 3,
  'april': 4,
  'apr': 4,
  'may': 5,
  'june': 6,
  'jun': 6,
  'july': 7,
  'jul': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sept': 9,
  'sep': 9,
  'october': 10,
  'oct': 10,
  'november': 11,
  'nov': 11,
  'december': 12,
  'dec': 12,
};

class _RelativeWords {
  const _RelativeWords(this.days, this.words);

  final int days;
  final List<String> words;
}

/// Longest phrases come first; each match is blanked before the next list.
const _relative = <_RelativeWords>[
  _RelativeWords(2, [
    'day after tomorrow',
    'the day after tomorrow',
    'anidda',
    'අනිද්දා',
    'අනිද්දාට',
    'நாளை மறுநாள்',
    'நாளைமறுநாள்',
  ]),
  _RelativeWords(1, [
    'tomorrow',
    'tmrw',
    'heta',
    'හෙට',
    'හෙටට',
    'හෙටම',
    'நாளை',
    'நாளைக்கு',
    'நாளைய',
    'naalai',
  ]),
  _RelativeWords(0, [
    'today',
    'tonight',
    'now',
    'right now',
    'ada',
    'අද',
    'අදට',
    'අදම',
    'இன்று',
    'இன்றைக்கு',
    'இன்றைய',
    'indru',
  ]),
];

/// Monday is 1, as in `DateTime.weekday`.
const _weekdayWords = <int, List<String>>{
  1: ['monday', 'සඳුදා', 'සඳුදාට', 'திங்கள்', 'திங்கட்கிழமை', 'திங்கள்கிழமை'],
  2: ['tuesday', 'අඟහරුවාදා', 'අඟහරුවාදාට', 'செவ்வாய்', 'செவ்வாய்க்கிழமை'],
  3: ['wednesday', 'බදාදා', 'බදාදාට', 'புதன்', 'புதன்கிழமை'],
  4: ['thursday', 'බ්රහස්පතින්දා', 'බ්රහස්පතින්දාට', 'வியாழன்', 'வியாழக்கிழமை'],
  5: ['friday', 'සිකුරාදා', 'සිකුරාදාට', 'வெள்ளி', 'வெள்ளிக்கிழமை'],
  6: ['saturday', 'සෙනසුරාදා', 'සෙනසුරාදාට', 'சனி', 'சனிக்கிழமை'],
  7: ['sunday', 'ඉරිදා', 'ඉරිදාට', 'ஞாயிறு', 'ஞாயிற்றுக்கிழமை'],
};

/// Spans the forecast answers with one day only.
const _spanWords = <String>[
  'this week',
  'next few days',
  'few days',
  'coming days',
  'next days',
  'rest of the week',
  'week ahead',
  'මේ සතිය',
  'මෙම සතිය',
  'இந்த வாரம்',
];

const _pastWords = <String>[
  'yesterday',
  'last night',
  'ඊයේ',
  'நேற்று',
  'நேற்றிரவு',
];

/// Words about time that are not a day the forecast can be asked for.
const _unreadableWords = <String>[
  'next week',
  'last week',
  'next month',
  'last month',
  'this month',
  'weekend',
  'this weekend',
  'next year',
  'ago',
];
