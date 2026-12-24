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

  /// The question names more than one day: two different ones, or a range
  /// that one day cannot stand for, such as "next week".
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
    this.words,
  });

  /// `YYYY-MM-DD`, in Sri Lanka time.
  final String date;
  final DateSource source;

  /// The question asked for a span ("this week") but one day is covered.
  final bool onlyOneDayCovered;

  /// The day as the farmer wrote it, such as "on Friday". Null when the
  /// message names no day or only says "now", or a picker chose it.
  final String? words;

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
/// An English message often says what has happened before it asks about a day:
/// "I sprayed three weeks ago, will it rain tomorrow?". The past time is then
/// background, and so is "now" beside another day. When the message asks about
/// both ("did it rain yesterday, and will it rain tomorrow?") or joins them
/// ("now or tomorrow"), the farmer is asked.
///
/// A range is never answered as if one day were all of it. A short one that is
/// close ("this week", "this weekend", "the next 3 days") gives its first day
/// still to come, with [DateRead.onlyOneDayCovered] set so that the answer says
/// so. Any other ("next week", "this month", "before Friday") is asked about,
/// unless it is only background to a day the message names.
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

    final scan = _Scan(question);
    final hits = <_Hit>[];

    _priceDays(scan);
    _pastTimes(scan);
    _weekdayPhrases(scan, hits, start);
    _countedDays(scan, hits, start);
    _ranges(scan, hits, start);
    _isoDates(scan, hits, start);
    _slashDates(scan, hits, start);
    _namedDates(scan, hits, start);
    _relativeWords(scan, hits, start);
    _weekdays(scan, hits, start);
    _spans(scan, hits, start);
    _unreadable(scan);
    _openEnds(scan, hits);

    if (scan.problem != null) return DateNeedsClarification(scan.problem!);
    if (_unansweredRange(scan, hits) case final problem?) {
      return DateNeedsClarification(problem);
    }
    if (hits.isEmpty && scan.past.isEmpty) {
      return DateRead(_format(start), source: DateSource.today);
    }
    final days = _daysAskedAbout(scan, hits, start);
    if (days == null) {
      return const DateNeedsClarification(DateProblem.ambiguous);
    }
    if (days.isEmpty && scan.past.isNotEmpty) {
      return DateNeedsClarification(scan.past.first.problem);
    }
    return _choose(scan, days.isEmpty ? hits : days, start);
  }

  /// Why a range the message names cannot be passed over, or null when there is
  /// none, or a day is named and the range is only background to it.
  DateProblem? _unansweredRange(_Scan scan, List<_Hit> hits) {
    if (scan.ranges.isEmpty) return null;
    final days = hits.where((hit) => !hit.span && !hit.now);
    if (days.isEmpty) return scan.ranges.first.problem;
    final wanted = scan.ranges.any(
      (range) =>
          scan.isAsked(range.start) ||
          days.any(
            (hit) => scan.areJoined(
              (start: range.start, end: range.end),
              (start: hit.start, end: hit.end),
            ),
          ),
    );
    return wanted ? DateProblem.ambiguous : null;
  }

  /// The [hits] without the background: past times, and "now" beside another
  /// day. Null when the message asks about the background too.
  List<_Hit>? _daysAskedAbout(_Scan scan, List<_Hit> hits, DateTime start) {
    final live = hits.where((hit) => !hit.date.isBefore(start)).toList();
    if (live.isEmpty) return live;
    final past = [
      for (final time in scan.past) (start: time.start, end: time.end),
      for (final hit in hits)
        if (hit.date.isBefore(start)) (start: hit.start, end: hit.end),
    ];
    bool asked(({int start, int end}) time) =>
        scan.isAsked(time.start) ||
        live.any(
          (hit) => scan.areJoined(time, (start: hit.start, end: hit.end)),
        );
    if (past.any(asked)) return null;

    final others = live.where((hit) => !hit.now && !hit.span).toList();
    if (others.isEmpty || others.length == live.length) return live;
    final now = live.where((hit) => hit.now);
    final nowIsAsked = now.any(
      (hit) =>
          scan.isAsked(hit.start) ||
          others.any(
            (other) => scan.areJoined(
              (start: hit.start, end: hit.end),
              (start: other.start, end: other.end),
            ),
          ),
    );
    // Kept, so that two different days are still seen as two.
    return nowIsAsked ? live : live.where((hit) => !hit.now).toList();
  }

  DateReading _choose(_Scan scan, List<_Hit> hits, DateTime start) {
    // A concrete day beats a loose span such as "this week".
    final concrete = hits.where((hit) => !hit.span).toList();
    final spans = hits.where((hit) => hit.span).toList();
    final used = concrete.isEmpty ? spans : concrete;
    if (used.map((hit) => hit.date).toSet().length > 1) {
      return const DateNeedsClarification(DateProblem.ambiguous);
    }
    final day = used.first;
    var partial = false;
    for (final span in spans) {
      if (concrete.isEmpty) {
        partial |= span.last.isAfter(span.date);
        continue;
      }
      // "This week, on Saturday" asks for Saturday. "Tomorrow and this week"
      // asks for both.
      final joined = concrete.any(
        (hit) => scan.areJoined(
          (start: hit.start, end: hit.end),
          (start: span.start, end: span.end),
        ),
      );
      final inside =
          !day.date.isBefore(span.date) && !day.date.isAfter(span.last);
      if (!inside && (joined || scan.isAsked(span.start))) {
        return const DateNeedsClarification(DateProblem.ambiguous);
      }
      partial |= joined;
    }
    return _check(
      day.date,
      start,
      DateSource.words,
      onlyOne: partial,
      // "What do I do now?" names no day.
      words: day.now ? null : scan.wordsOf(day),
    );
  }

  DateReading _check(
    DateTime date,
    DateTime start,
    DateSource source, {
    bool onlyOne = false,
    String? words,
  }) {
    final ahead = date.difference(start).inDays;
    if (ahead < 0) return const DateNeedsClarification(DateProblem.past);
    if (ahead > _horizon) {
      return const DateNeedsClarification(DateProblem.tooFarAhead);
    }
    return DateRead(
      _format(date),
      source: source,
      onlyOneDayCovered: onlyOne,
      words: words,
    );
  }

  /// The day of a price is not the day of a forecast: in "rain tomorrow, and
  /// today's coconut price" only tomorrow is asked for.
  void _priceDays(_Scan scan) {
    const day = '(?:today|tonight|tomorrow|yesterday|this week|last week)';
    const price = '(?:price|rate|market|cost)s?';
    scan.consume(
      RegExp(
        "(?<![\\p{L}\\p{N}])(?:$day['’]?s(?:\\s+[\\p{L}]+){0,3}?\\s+$price"
        '|$price(?:\\s+(?:of|for|in|at)(?:\\s+[\\p{L}]+){1,3}?)?\\s+$day)'
        '(?![\\p{L}\\p{N}])',
        unicode: true,
      ),
      (_) => true,
    );
  }

  /// English times gone by. Alone they are a problem; beside a day to come
  /// they are background.
  void _pastTimes(_Scan scan) {
    void past(RegExp pattern, DateProblem problem) {
      scan.consume(pattern, (m) {
        scan.past.add((start: m.start, end: m.end, problem: problem));
        return true;
      });
    }

    past(
      RegExp(
        r'(?<![\p{L}\p{N}])(?:(?:about|around|a|an|few|couple|of|some|several'
        r'|half|\d+|one|two|three|four|five|six|seven|eight|nine|ten)\s+)*'
        r'(?:(?:hour|day|week|month|season|year)s?|long)\s+ago(?![\p{L}\p{N}])',
        unicode: true,
      ),
      DateProblem.unreadable,
    );
    past(
      RegExp(
        r'(?<![\p{L}\p{N}])(?:last\s+(?:week|weekend|month|year|season)'
        r'|(?:last|past|previous)\s+(?:few|couple\s+of|several|\d+|one|two'
        r'|three|four|five|six|seven|eight|nine|ten)'
        r'\s+(?:day|week|month|season|year)s?)(?![\p{L}\p{N}])',
        unicode: true,
      ),
      DateProblem.unreadable,
    );
    past(
      RegExp(
        r'(?<![\p{L}\p{N}])(?:yesterday|last\s+(?:night|monday|tuesday'
        r'|wednesday|thursday|friday|saturday|sunday))(?![\p{L}\p{N}])',
        unicode: true,
      ),
      DateProblem.past,
    );
  }

  // -- weekdays with a word that moves them, counted days and ranges ---------

  /// English only. "Next Friday" is read when both of its meanings, the coming
  /// Friday and the one of next week, are the same day. Else it is asked about.
  void _weekdayPhrases(_Scan scan, List<_Hit> hits, DateTime start) {
    final nextMonday = start.add(Duration(days: 8 - start.weekday));
    DateTime inNextWeek(String day) =>
        nextMonday.add(Duration(days: _englishDays[day]! - 1));

    // A habit, not a day: "every Friday", "on Mondays", "at weekends".
    scan.consume(
      _words(
        '(?:every|each)\\s+(?:weekend|$_dayNames)|(?:$_fullDays|weekend)s',
      ),
      (m) => scan.range(m, DateProblem.ambiguous),
    );
    scan.consume(
      _words(
        '(?:on\\s+)?(?:next\\s+week(?:[\'’]?s)?(?:\\s+on)?\\s+(?<a>$_dayNames)'
        '|(?<b>$_dayNames)\\s+(?:of\\s+)?next\\s+week)',
      ),
      (match) {
        final m = match as RegExpMatch;
        final day = m.namedGroup('a') ?? m.namedGroup('b')!;
        hits.add(_Hit(inNextWeek(day), m));
        return true;
      },
    );
    scan.consume(
      _words(
        '(?:on\\s+)?(?:the\\s+)?(?<which>next|following|(?:this\\s+)?coming'
        '|upcoming)\\s+(?<day>$_dayNames|sat|sun|wed)',
      ),
      (match) {
        final m = match as RegExpMatch;
        final day = m.namedGroup('day')!;
        final ahead = (_englishDays[day]! - start.weekday - 1) % 7 + 1;
        final nearest = start.add(Duration(days: ahead));
        final isNext = const {
          'next',
          'following',
        }.contains(m.namedGroup('which'));
        if (isNext && nearest != inNextWeek(day)) {
          return scan.range(m, DateProblem.ambiguous);
        }
        hits.add(_Hit(nearest, m));
        return true;
      },
    );
    // "Sat", "sun" and "wed" are also other words, so they need a sign that a
    // day is meant.
    scan.consume(
      RegExp(
        r'(?<![\p{L}\p{N}])(?:on|this)\s+(sat|sun|wed)'
        r'(?=\s*(?:$|[?.!,;]|(?:morning|afternoon|evening|night)))',
        unicode: true,
      ),
      (m) {
        hits.add(_Hit(_nearest(_englishDays[m[1]!]!, start), m));
        return true;
      },
    );
  }

  static DateTime _nearest(int weekday, DateTime start) =>
      start.add(Duration(days: (weekday - start.weekday) % 7));

  /// "In 3 days" and "three days from now". Weeks and rough counts are ranges.
  void _countedDays(_Scan scan, List<_Hit> hits, DateTime start) {
    // How often something is done.
    scan.consume(
      _words('(?:times|once|twice)\\s+(?:in|every)\\s+(?:$_count)\\s+days?'),
      (_) => true,
    );
    // Counted from another day: "two days after Friday".
    scan.consume(
      _words(
        '(?:(?:$_count|a|the)\\s+(?:days?|weeks?)\\s+(?:after|from|before|on)'
        '\\s+(?:the\\s+)?(?:$_dayNames|weekend)'
        '|(?:$_count|a)\\s+(?:days|weeks?)\\s+(?:after|from|before)'
        '\\s+(?:$_tomorrowWords)'
        '|(?:the\\s+)?day\\s+before\\s+(?:$_tomorrowWords))',
      ),
      (m) => scan.range(m, DateProblem.unreadable),
    );
    scan.consume(
      _words(
        '(?:$_tomorrowWords)\\s*(?:,|/|and|or)\\s*(?:the\\s+)?'
        '(?:day\\s+after|next\\s+day|following\\s+day)(?!\\s+tom)',
      ),
      (m) => scan.range(m, DateProblem.ambiguous),
    );
    // A choice or a rough count: "in 2 or 3 days", "in about a week".
    scan.consume(
      _words(
        '(?:(?:in|after)\\s+(?:about\\s+|around\\s+|another\\s+)?)?'
        '(?:$_count)\\s*(?:-|–|to|or)\\s*(?:$_count)\\s+(?:days|weeks|months)'
        '(?!\\s+(?:old|after|ago))'
        '|in\\s+(?:(?:about|around|another)\\s+(?:$_count)|(?:a\\s+)?'
        '(?:few|couple\\s+of)|several)\\s+days(?!\\s+old)'
        '|(?:in|after)\\s+(?:(?:about|around|another)\\s+)?'
        '(?:$_count|an?|(?:a\\s+)?(?:few|couple\\s+of)|several)\\s+'
        '(?:weeks?|months?)(?:[\'’]?s?\\s+time)?(?!\\s+old)'
        '|after\\s+(?:$_count|(?:a\\s+)?(?:few|couple\\s+of)|several)\\s+days'
        '|(?:$_count|an?|(?:a\\s+)?(?:few|couple\\s+of)|several)\\s+'
        '(?:weeks?|months?)\\s+(?:from\\s+(?:now|today)|later)'
        '|(?:$_count|(?:a\\s+)?(?:few|couple\\s+of)|several)\\s+days\\s+later'
        '|(?:(?:a\\s+)?(?:few|couple\\s+of)|several)\\s+days\\s+from\\s+'
        '(?:now|today)',
      ),
      (m) => scan.range(m, DateProblem.ambiguous),
    );
    scan.consume(
      _words(
        'in\\s+(?<a>$_count)\\s+days?(?:[\'’]?\\s+time)?(?!\\s+old)'
        '|(?<b>$_count)\\s+days?\\s+(?:from\\s+(?:now|today)|hence)',
      ),
      (match) {
        final m = match as RegExpMatch;
        final days = _number(m.namedGroup('a') ?? m.namedGroup('b')!);
        hits.add(_Hit(start.add(Duration(days: days)), m, dated: false));
        return true;
      },
    );
  }

  /// Ranges that no single day may stand for, and the short ones that give
  /// their first day with a note.
  void _ranges(_Scan scan, List<_Hit> hits, DateTime start) {
    if (start.weekday >= DateTime.saturday) {
      // Only at a weekend is it clear which one the next is.
      final saturday = _nearest(
        DateTime.saturday,
        start.add(const Duration(days: 1)),
      );
      scan.consume(_words('next\\s+weekend'), (m) {
        hits.add(
          _Hit(saturday, m, until: saturday.add(const Duration(days: 1))),
        );
        return true;
      });
    }
    scan.consume(
      _words(
        '(?:(?:early|late|later|mid|middle\\s+of|end\\s+of|start\\s+of'
        '|beginning\\s+of|rest\\s+of)\\s+)?(?:the\\s+|this\\s+|in\\s+the\\s+)*'
        '(?:next|coming|following|upcoming)\\s+(?:(?:few|couple\\s+of|several'
        '|$_count)\\s+)?(?:weeks?|weekend|months?|seasons?|years?|day)'
        '|(?:early|late|later|mid|middle\\s+of|end\\s+of)\\s+(?:the\\s+|this\\s+)?'
        '(?:week|month|season|year)'
        '|(?:this|rest\\s+of\\s+the)\\s+(?:month|season|year|yala|maha)'
        '|week\\s+after\\s+next',
      ),
      (m) => scan.range(m, DateProblem.ambiguous),
    );
    scan.consume(
      _words(
        '(?:full\\s+moon\\s+)?poya(?:\\s+day)?|christmas(?:\\s+eve)?'
        '|new\\s+year(?:[\'’]?s)?(?:\\s+(?:day|eve))?|vesak|avurudu',
      ),
      (m) => scan.range(m, DateProblem.unreadable),
    );
    scan.consume(
      _words(
        '(?:within|for|next|coming)(?:\\s+(?:the|next|coming))*\\s+(?<a>$_count)'
        '\\s+days(?!\\s+old)|(?<b>$_count)[\\s-]+days?\\s+(?:weather\\s+)?forecast',
      ),
      (match) {
        final m = match as RegExpMatch;
        final days = _number(m.namedGroup('a') ?? m.namedGroup('b')!);
        hits.add(_Hit(start, m, until: start.add(Duration(days: days))));
        return true;
      },
    );
  }

  /// A day that only ends or starts a range ("before Friday", "from tomorrow")
  /// is not the day asked about, and one something was done on ("we sprayed on
  /// Monday", "since Monday") has gone by.
  void _openEnds(_Scan scan, List<_Hit> hits) {
    hits.removeWhere((hit) {
      if (hit.now) return false;
      final before = scan.question.substring(0, hit.start);
      final after = scan.question.substring(hit.end);
      final gone = (
        start: hit.start,
        end: hit.end,
        problem: DateProblem.unreadable,
      );
      if (_since.hasMatch(before)) {
        scan.past.add(gone);
        return true;
      }
      if (_openStart.hasMatch(before) || _openEnd.hasMatch(after)) {
        scan.ranges.add((
          start: hit.start,
          end: hit.end,
          problem: DateProblem.ambiguous,
        ));
        return true;
      }
      if (!hit.dated && !scan.isAsked(hit.start)) {
        final clause = scan.clauseBefore(hit.start);
        if (_done.hasMatch(clause) && !_planned.hasMatch(clause)) {
          scan.past.add(gone);
          return true;
        }
      }
      return false;
    });
  }

  static final _since = RegExp(
    r'(?<![\p{L}])since\s+(?:the\s+)?$',
    unicode: true,
  );

  // "Wait until tomorrow" is about tomorrow.
  static final _openStart = RegExp(
    r'(?<![\p{L}])(?<!(?:wait|waiting)\s+)(?:before|until|till|til|by|after'
    r'|from|up\s?to|around)\s+(?:the\s+|this\s+)?$',
    unicode: true,
  );
  static final _openEnd = RegExp(r'^\s+onwards?(?![\p{L}])', unicode: true);
  static final _done = RegExp(
    r'(?<![\p{L}])(?:i|we|it|they|he|she|leaves|plants)\s+'
    r'(?:(?:have|has|had|just|already|also|only|all)\s+)*'
    r'(?:\p{L}+ed|put|sowed|did|was|were|got|gave|saw|bought|began|came|found)'
    r'(?![\p{L}])',
    unicode: true,
  );
  static final _planned = RegExp(
    r'(?<![\p{L}])(?:plan\w*|want\w*|hop(?:e|ed|ing)|decid\w*|intend\w*'
    r'|need\w*|going\s+to|will|wish\w*|expect\w*|schedul\w*)(?![\p{L}])',
    unicode: true,
  );

  static RegExp _words(String pattern) => RegExp(
    '(?<![\\p{L}\\p{N}])(?:$pattern)(?![\\p{L}\\p{N}])',
    unicode: true,
  );

  static const _count =
      r'\d{1,3}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve'
      '|thirteen|fourteen';

  static int _number(String text) =>
      int.tryParse(text) ?? _numberWords.indexOf(text) + 1;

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
        hits.add(_Hit(date, m));
      }
      return true;
    });
  }

  void _slashDates(_Scan scan, List<_Hit> hits, DateTime start) {
    // "20-12-2026" and "20.12.2026".
    scan.consume(RegExp(r'(?<!\d)(\d{1,2})([-.])(\d{1,2})\2(\d{4})(?!\d)'), (
      m,
    ) {
      final date = _calendar(
        int.parse(m[4]!),
        int.parse(m[3]!),
        int.parse(m[1]!),
      );
      if (date == null) {
        scan.fail(DateProblem.unreadable);
      } else {
        hits.add(_Hit(date, m));
      }
      return true;
    });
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
          hits.add(_Hit(date, m));
        }
        return true;
      },
    );
  }

  void _namedDates(_Scan scan, List<_Hit> hits, DateTime start) {
    final months = _monthNames.keys.join('|');
    // "20-25 Dec", "20 and 21 Dec", "Dec 20 to 25": several days.
    scan.consume(
      RegExp(
        '(?<![\\d\\p{L}/.-])\\d{1,2}(?:st|nd|rd|th)?\\s*(?:-|–|to|and|or|&)\\s*'
        '\\d{1,2}(?:st|nd|rd|th)?\\s*(?:of\\s+)?(?:$months)(?![\\p{L}])'
        '|(?<![\\p{L}])(?:$months)\\s+\\d{1,2}(?:st|nd|rd|th)?\\s*'
        '(?:(?:-|–|to)\\s*\\d{1,2}(?:st|nd|rd|th)?(?!\\d)'
        '|(?:and|or|&)\\s*\\d{1,2}(?:st|nd|rd|th)?(?=\\s*(?:\$|[?.!,])))',
        unicode: true,
      ),
      (m) => scan.range(m, DateProblem.ambiguous),
    );
    // "20 Dec", "20th of December 2026"
    scan.consume(
      RegExp(
        '(?<![\\d\\p{L}])(\\d{1,2})(?:st|nd|rd|th)?\\s*(?:of\\s+)?'
        '($months)(?![\\p{L}])(?:,?\\s*(\\d{4})(?!\\d))?',
        unicode: true,
      ),
      (m) {
        _named(scan, hits, start, m, m.group(1)!, m.group(2)!, m.group(3));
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
        _named(scan, hits, start, m, m.group(2)!, m.group(1)!, m.group(3));
        return true;
      },
    );
  }

  void _named(
    _Scan scan,
    List<_Hit> hits,
    DateTime start,
    Match m,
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
      hits.add(_Hit(date, m));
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
      scan.consumeWords(entry.words, (m) {
        hits.add(
          _Hit(
            start.add(Duration(days: entry.days)),
            m,
            now: m[0] == 'now' || m[0] == 'right now',
          ),
        );
      });
    }
  }

  void _weekdays(_Scan scan, List<_Hit> hits, DateTime start) {
    for (final entry in _weekdayWords.entries) {
      scan.consumeWords(entry.value, (m) {
        hits.add(_Hit(_nearest(entry.key, start), m, dated: false));
      });
    }
  }

  void _spans(_Scan scan, List<_Hit> hits, DateTime start) {
    final sunday = start.weekday == DateTime.sunday;
    scan.consumeWords(_weekendWords, (m) {
      // On a Sunday only that day is left of it.
      final first = sunday ? start : _nearest(DateTime.saturday, start);
      hits.add(_Hit(first, m, until: _nearest(DateTime.sunday, first)));
    });
    final weekEnd = _nearest(DateTime.sunday, start);
    final later = start.add(const Duration(days: 7));
    scan.consumeWords(_weekWords, (m) {
      hits.add(_Hit(start, m, until: sunday ? later : weekEnd));
    });
    scan.consumeWords(
      _spanWords,
      (m) => hits.add(_Hit(start, m, until: later)),
    );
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

  static String _format(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class _Hit {
  _Hit(
    this.date,
    Match match, {
    DateTime? until,
    this.now = false,
    this.dated = true,
  }) : start = match.start,
       end = match.end,
       span = until != null,
       last = until ?? date;

  /// The day, or the first day of a span.
  final DateTime date;

  /// The last day of a span; otherwise [date].
  final DateTime last;

  /// Where the words are in the question.
  final int start;
  final int end;

  /// The English "now", which often only sets the scene.
  final bool now;

  /// Whether the words fix the day. A bare weekday or a count of days may also
  /// tell of the past: "we sprayed on Monday".
  final bool dated;

  /// A loose span such as "this week".
  final bool span;
}

/// The question text, with what has been read blanked out so that no part is
/// read twice.
///
/// It is read in lower case, with one space between words and without the
/// zero-width joiners that Sinhala writers often leave out. It is not
/// Unicode-normalised: the word lists are written in the form people usually
/// type.
class _Scan {
  factory _Scan(String typed) {
    final text = StringBuffer();
    final origin = <int>[];
    var index = 0;
    for (final rune in typed.runes) {
      final char = String.fromCharCode(rune);
      final at = index;
      index += char.length;
      if (_joiners.hasMatch(char)) continue;
      final isSpace = char.trim().isEmpty;
      if (isSpace && (origin.isEmpty || typed[origin.last].trim().isEmpty)) {
        continue;
      }
      final lower = isSpace ? ' ' : char.toLowerCase();
      text.write(lower);
      for (var i = 0; i < lower.length; i++) {
        origin.add(at);
      }
    }
    return _Scan._(typed, text.toString(), origin);
  }

  _Scan._(this._typed, this.text, this._origin) : question = text;

  static final _joiners = RegExp('[\u200b\u200c\u200d\ufeff]');

  final String _typed;

  /// For each place in [question], where it is in the message as typed.
  final List<int> _origin;

  /// Blanking keeps the length, so offsets into [text] and [question] agree.
  String text;
  final String question;

  /// The farmer's words for [hit], with "on" as in "on Friday".
  String wordsOf(_Hit hit) {
    final on = RegExp(
      r'(?<![\p{L}])on\s$',
      unicode: true,
    ).firstMatch(question.substring(0, hit.start));
    final start = _origin[on?.start ?? hit.start];
    final end = hit.end < _origin.length ? _origin[hit.end] : _typed.length;
    return _typed.substring(start, end).trim();
  }

  DateProblem? problem;

  /// English times gone by, with the problem each is when nothing else is
  /// said about a day.
  final past = <({int start, int end, DateProblem problem})>[];

  /// Ranges that no day may stand for, with the problem each is when the
  /// message names no day.
  final ranges = <({int start, int end, DateProblem problem})>[];

  /// Sets [match] aside as one of [ranges]. Returns true, for [consume].
  bool range(Match match, DateProblem problem) {
    ranges.add((start: match.start, end: match.end, problem: problem));
    return true;
  }

  String clauseBefore(int index) {
    final before = question.substring(0, index);
    final cut = before.lastIndexOf(_clauseStart);
    return cut < 0 ? before : before.substring(cut);
  }

  /// Whether the words before [index] in its clause already ask something, so
  /// that the time there is part of the question: "did it rain yesterday".
  bool isAsked(int index) => _asking.hasMatch(clauseBefore(index));

  /// Whether only "or", "and" or the like stands between two times.
  bool areJoined(({int start, int end}) a, ({int start, int end}) b) {
    final (first, second) = a.start < b.start ? (a, b) : (b, a);
    return first.end <= second.start &&
        _joiner.hasMatch(question.substring(first.end, second.start));
  }

  static final _clauseStart = RegExp(
    r'[.,;:?!]|(?<![\p{L}])(?:and|but|so|then|because)(?![\p{L}])',
    unicode: true,
  );
  static final _asking = RegExp(
    r'(?<![\p{L}])(?:(?:did|was|were|is|are|will|does|has|can|could|should'
    r'|shall|may)\s+(?:it|i|we|they|there|the|that|my)|how|what|when)'
    r'(?![\p{L}])',
    unicode: true,
  );
  static final _joiner = RegExp(
    r'^[\s,]*(?:or|and|vs|versus|to|/|-|–|&)(?:\s+(?:on|in|for|the|also))*\s*$',
  );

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

/// "Tomorrow" with its usual misspellings: left unread, the app would answer
/// for today.
const _tomorrows = [
  'tomorrow',
  'tommorow',
  'tommorrow',
  'tomorow',
  'tomorrows',
  'tomorrw',
  'tomarrow',
  'tomoro',
  '2morrow',
  'tmrw',
  'tmr',
  'tmw',
];
final _tomorrowWords = _tomorrows.join('|');

const _numberWords = [
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
  'thirteen',
  'fourteen',
];

/// Longest phrases come first; each match is blanked before the next list.
final _relative = <_RelativeWords>[
  _RelativeWords(2, [
    for (final word in _tomorrows) ...[
      'day after $word',
      'the day after $word',
    ],
    'anidda',
    'අනිද්දා',
    'අනිද්දාට',
    'நாளை மறுநாள்',
    'நாளைமறுநாள்',
  ]),
  _RelativeWords(1, [
    ..._tomorrows,
    'heta',
    'හෙට',
    'හෙටට',
    'හෙටම',
    'நாளை',
    'நாளைக்கு',
    'நாளைய',
    'naalai',
  ]),
  const _RelativeWords(0, [
    'today',
    'todays',
    'tonight',
    'tonite',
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

/// The English names a word such as "next" can stand before. "Sat", "sun" and
/// "wed" are other words too, so they are not in [_dayNames].
const _englishDays = <String, int>{
  'monday': 1,
  'mon': 1,
  'tuesday': 2,
  'tues': 2,
  'tue': 2,
  'wednesday': 3,
  'wensday': 3,
  'wednsday': 3,
  'wed': 3,
  'thursday': 4,
  'thurs': 4,
  'thur': 4,
  'thu': 4,
  'friday': 5,
  'fri': 5,
  'saturday': 6,
  'saterday': 6,
  'sat': 6,
  'sunday': 7,
  'sun': 7,
};
const _fullDays = 'monday|tuesday|wednesday|thursday|friday|saturday|sunday';
final _dayNames = _englishDays.keys
    .where((name) => !const {'sat', 'sun', 'wed'}.contains(name))
    .join('|');

/// Monday is 1, as in `DateTime.weekday`.
const _weekdayWords = <int, List<String>>{
  1: [
    'monday',
    'mon',
    'සඳුදා',
    'සඳුදාට',
    'திங்கள்',
    'திங்கட்கிழமை',
    'திங்கள்கிழமை',
  ],
  2: [
    'tuesday',
    'tues',
    'tue',
    'අඟහරුවාදා',
    'අඟහරුවාදාට',
    'செவ்வாய்',
    'செவ்வாய்க்கிழமை',
  ],
  3: [
    'wednesday',
    'wensday',
    'wednsday',
    'බදාදා',
    'බදාදාට',
    'புதன்',
    'புதன்கிழமை',
  ],
  4: [
    'thursday',
    'thurs',
    'thur',
    'thu',
    'බ්රහස්පතින්දා',
    'බ්රහස්පතින්දාට',
    'வியாழன்',
    'வியாழக்கிழமை',
  ],
  5: ['friday', 'fri', 'සිකුරාදා', 'සිකුරාදාට', 'வெள்ளி', 'வெள்ளிக்கிழமை'],
  6: ['saturday', 'saterday', 'සෙනසුරාදා', 'සෙනසුරාදාට', 'சனி', 'சனிக்கிழமை'],
  7: ['sunday', 'ඉරිදා', 'ඉරිදාට', 'ஞாயிறு', 'ஞாயிற்றுக்கிழமை'],
};

/// Spans the forecast answers with one day only.
const _spanWords = <String>[
  'next few days',
  'few days',
  'next couple of days',
  'coming days',
  'next days',
  'week ahead',
];
const _weekWords = <String>[
  'this week',
  'rest of the week',
  'මේ සතිය',
  'මෙම සතිය',
  'இந்த வாரம்',
];
const _weekendWords = <String>['this weekend', 'the weekend', 'weekend'];

const _pastWords = <String>['ඊයේ', 'நேற்று', 'நேற்றிரவு'];

/// Words about time that are not a day the forecast can be asked for.
const _unreadableWords = <String>['ago'];
