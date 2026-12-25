import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/test_payload.dart';
import '../support/fixtures.dart';
import '../support/matchers.dart';

/// A message of the cloud's own test set. Broken ones are wrapped with a
/// description of what is wrong.
Map<String, Object?> cloud(String name) {
  final json = fixture('edge_handle/$name');
  return json['description'] == null
      ? json
      : json['payload']! as Map<String, Object?>;
}

TaskResult read(Map<String, Object?> json) =>
    TaskResult.fromJson(json, testDecoders, fromCloud: true);

void main() {
  test('reads a real cloud result that has findings and no payload', () {
    final json = cloud('task-result.findings-only');
    final result = read(json);

    expect(result.payload, isNull);
    expect(result.findings, hasLength((json['findings']! as List).length));
    final dose = result.findings.firstWhere(
      (f) => f.kind == 'chemical_control',
    );
    expect(dose.isDose, isTrue);
    expect(dose.isEssential, isTrue);
    expect(result.toJson()['findings'], json['findings']);
  });

  test('refuses a finding whose source is missing', () {
    expect(
      () => read(cloud('invalid.finding-without-its-source')),
      throwsDecodeAt(r'$.findings[0]'),
    );
  });

  test('refuses a successful result with nothing in it', () {
    expect(
      () => read(cloud('invalid.empty-result')),
      throwsDecodeAt(r'$.payload'),
    );
  });

  test('ignores fields a newer cloud adds, and refuses them elsewhere', () {
    final json = jsonDecode(
      jsonEncode(cloud('task-result.findings-only')),
    ) as Map<String, Object?>;
    json['later'] = 1;
    ((json['findings']! as List).first as Map)['later'] = 1;
    ((json['evidence']! as List).first as Map)['later'] = 1;

    expect(read(json).findings, isNotEmpty);
    expect(
      () => TaskResult.fromJson(json, testDecoders),
      throwsA(isA<DecodeException>()),
    );
  });

  Finding finding({
    String safety = 'none',
    String importance = 'essential',
    String text = 'Drain the bed.',
    String? condition,
    List<String> evidenceIds = const ['E1'],
  }) => Finding(
    id: 'F1',
    kind: 'control',
    subject: 'maize',
    safety: safety,
    importance: importance,
    text: text,
    condition: condition,
    evidenceIds: evidenceIds,
  );

  test('reads unknown values the careful way', () {
    expect(finding(safety: 'later').isDose, isTrue);
    expect(finding(importance: 'later').isEssential, isTrue);
    expect(finding(importance: 'detail').isEssential, isFalse);
  });

  test('keeps a condition with its text', () {
    expect(finding().line, 'Drain the bed.');
    expect(finding(condition: 'If wet').line, 'If wet: Drain the bed.');
  });

  test('needs text of a sane length and one to eight distinct sources', () {
    for (final make in [
      () => finding(text: ''),
      () => finding(text: 'x' * 513),
      () => finding(evidenceIds: []),
      () => finding(evidenceIds: ['E1', 'E1']),
      () => finding(evidenceIds: [for (var i = 0; i < 9; i++) 'E$i']),
    ]) {
      expect(make, throwsArgumentError);
    }
  });
}
