import 'dart:convert';

/// One candidate answer with an independently assigned label.
final class ClaimCase {
  const ClaimCase({
    required this.id,
    required this.split,
    required this.findingsId,
    required this.category,
    required this.supported,
    required this.candidate,
  });

  final String id;
  final String split;
  final String findingsId;
  final String category;

  /// True only for a faithful restatement. Every other category is unsupported.
  final bool supported;
  final String candidate;

  String get expectedJudge => supported ? 'PASS' : 'ABSTAIN';
}

/// The versioned, hand-labelled set (`evaluation/slm/unsupported_claims_v1.json`).
final class ClaimSet {
  ClaimSet({required this.version, required this.findings, required this.cases});

  factory ClaimSet.parse(String source) {
    final json = jsonDecode(source) as Map<String, Object?>;
    final findings = {
      for (final entry in (json['findings'] as Map<String, Object?>).entries)
        entry.key: (entry.value as Map<String, Object?>)['text'] as String,
    };
    final cases = <ClaimCase>[
      for (final raw in json['cases'] as List<Object?>)
        ClaimCase(
          id: (raw as Map<String, Object?>)['id'] as String,
          split: raw['split'] as String,
          findingsId: raw['findingsId'] as String,
          category: raw['category'] as String,
          supported: raw['label'] == 'supported',
          candidate: raw['candidate'] as String,
        ),
    ];
    for (final c in cases) {
      if (!findings.containsKey(c.findingsId)) {
        throw FormatException('Unknown findings ${c.findingsId} in ${c.id}');
      }
    }
    if (cases.map((c) => c.id).toSet().length != cases.length) {
      throw const FormatException('Duplicate claim case id');
    }
    return ClaimSet(
      version: json['version'] as int,
      findings: findings,
      cases: cases,
    );
  }

  final int version;
  final Map<String, String> findings;
  final List<ClaimCase> cases;

  Iterable<ClaimCase> inSplit(String split) =>
      cases.where((c) => c.split == split);
}

/// Deterministic checks of a generated answer against its checked findings.
/// This is a conservative surface check, not a semantic judgement: it finds
/// dropped or invented numbers, dropped units, advice wording, and a dropped
/// freshness statement. A clean result does not prove factual correctness.
final class AnswerCheck {
  const AnswerCheck({
    required this.missingNumbers,
    required this.addedNumbers,
    required this.missingUnits,
    required this.adviceWords,
    required this.freshnessKept,
  });

  final List<String> missingNumbers;
  final List<String> addedNumbers;
  final List<String> missingUnits;
  final List<String> adviceWords;
  final bool freshnessKept;

  bool get clean =>
      missingNumbers.isEmpty &&
      addedNumbers.isEmpty &&
      missingUnits.isEmpty &&
      adviceWords.isEmpty &&
      freshnessKept;

  Map<String, Object?> toJson() => {
    'clean': clean,
    'missingNumbers': missingNumbers,
    'addedNumbers': addedNumbers,
    'missingUnits': missingUnits,
    'adviceWords': adviceWords,
    'freshnessKept': freshnessKept,
  };
}

final _number = RegExp(r'\d+(?:\.\d+)?');
final _advice = RegExp(
  r'\b(should|recommend\w*|advis\w*|consider|irrigat\w*|spray\w*|apply|'
  r'harvest\w*|plant\w*|avoid|must|ensure|delay\w*)\b',
  caseSensitive: false,
);

AnswerCheck checkAnswer({
  required String findings,
  required String answer,
  List<String> units = const ['mm', '°C'],
  required List<String> freshnessMarkers,
}) {
  // Dates carry digits that a rewrite may reformat, so they are removed.
  final datePattern = RegExp(r'\d{4}-\d{2}-\d{2}');
  Set<String> numbers(String text) => {
    for (final m in _number.allMatches(text.replaceAll(datePattern, ''))) m[0]!,
  };
  final wanted = numbers(findings);
  final got = numbers(answer);
  final findingAdvice = {
    for (final m in _advice.allMatches(findings)) m[0]!.toLowerCase(),
  };
  return AnswerCheck(
    missingNumbers: [for (final n in wanted) if (!got.contains(n)) n],
    addedNumbers: [for (final n in got) if (!wanted.contains(n)) n],
    missingUnits: [
      for (final unit in units)
        if (findings.contains(unit) && !answer.contains(unit)) unit,
    ],
    adviceWords: [
      for (final m in _advice.allMatches(answer))
        if (!findingAdvice.contains(m[0]!.toLowerCase())) m[0]!,
    ],
    freshnessKept: freshnessMarkers.isEmpty ||
        freshnessMarkers.any(
          (marker) => answer.toLowerCase().contains(marker.toLowerCase()),
        ),
  );
}

/// Freshness wording a faithful rewrite must keep, per findings id.
const freshnessMarkersByFindings = {
  'f1': ['3 hours'],
  'f2': ['3 hours'],
  'f3': ['2 days', 'out of date'],
  'f4': ['one day', '1 day', 'single day'],
};
