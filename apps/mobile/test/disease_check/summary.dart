import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'wiring.dart';

/// A short readable account of a `disease.identify` result for [photo].
Future<String> describeIdentify(
  DiseaseWiring wiring,
  String photo,
  TaskResult result,
) async {
  final out = StringBuffer()
    ..writeln('photo:   $photo')
    ..writeln('status:  ${_status(result)}')
    ..writeln('version: ${result.implementationVersion}');
  final payload = result.payload;
  if (payload is! DiseasePayload) {
    return (out..writeln(_error(result))).toString();
  }

  out.writeln('crop:    ${payload.crop.wireName}');
  out.writeln(
    'gate:    ${payload.gate.wireName}'
    '${payload.needsInput == null ? '' : ' (needs ${payload.needsInput!.wireName})'}'
    '${payload.pestSuspected ? ' (pest suspected)' : ''}',
  );
  out.writeln('candidates:');
  for (final (index, candidate) in payload.candidates.indexed) {
    final subject = await wiring.knowledge.subjectForVisualLabel(
      candidate.visualLabel,
    );
    out.writeln(
      '  ${index + 1}. ${subject?.displayName ?? '?'} '
      '(${candidate.subjectId}) score ${candidate.score.toStringAsFixed(4)}'
      ' [${candidate.visualLabel}]',
    );
  }
  if (payload.candidates.isEmpty) out.writeln('  none');
  out.write(await _claims(wiring, payload, result));
  out.writeln(
    'gaps:    ${result.gaps.isEmpty ? 'none' : result.gaps.join(', ')}',
  );
  return out.toString();
}

/// A short readable account of a `disease.lookup` result for [topic].
Future<String> describeLookup(
  DiseaseWiring wiring,
  String topic,
  TaskResult result,
) async {
  final out = StringBuffer()
    ..writeln('topic:   $topic')
    ..writeln('status:  ${_status(result)}')
    ..writeln('version: ${result.implementationVersion}');
  final payload = result.payload;
  if (payload is! GuidancePayload) {
    return (out..writeln(_error(result))).toString();
  }

  out.writeln('subject: ${payload.subjectId} (${payload.crop.wireName})');
  out.writeln(
    'sections: ${payload.sections.map((s) => s.wireName).join(', ')}',
  );
  final urls = await wiring.sourceUrls(payload.subjectId, payload.crop);
  out.write(_claimLines(payload.findings, result, urls));
  out.writeln(
    'gaps:    ${result.gaps.isEmpty ? 'none' : result.gaps.join(', ')}',
  );
  return out.toString();
}

Future<String> _claims(
  DiseaseWiring wiring,
  DiseasePayload payload,
  TaskResult result,
) async {
  final urls = payload.candidates.isEmpty
      ? <String, String>{}
      : await wiring.sourceUrls(
          payload.candidates.first.subjectId,
          payload.crop,
        );
  final out = StringBuffer()
    ..write(_claimLines(payload.findings, result, urls));
  if (payload.discriminator case final claim?) {
    out.writeln('how the top two differ:');
    out.write(_claimLines([claim], result, urls));
  }
  return out.toString();
}

String _claimLines(
  List<Claim> claims,
  TaskResult result,
  Map<String, String> urls,
) {
  if (claims.isEmpty) return 'guidance: none\n';
  final out = StringBuffer('guidance:\n');
  for (final claim in claims) {
    out.writeln('  ${claim.id}: ${claim.text.replaceAll('\n', ' ')}');
    for (final id in claim.evidenceIds) {
      final evidence = result.evidence.firstWhere((e) => e.id == id);
      final url = urls[evidence.locator];
      out.writeln(
        '      source ${evidence.sourceId} (${evidence.locator})'
        '${url == null ? '' : ' $url'}',
      );
    }
  }
  return out.toString();
}

String _status(TaskResult result) => result.error == null
    ? result.status.wireName
    : '${result.status.wireName} (${result.error!.code.wireName})';

String _error(TaskResult result) =>
    'error:   ${result.error?.code.wireName}'
    '${result.error?.field == null ? '' : ' on ${result.error!.field}'}'
    '${result.gaps.isEmpty ? '' : ', gaps ${result.gaps.join(', ')}'}';
