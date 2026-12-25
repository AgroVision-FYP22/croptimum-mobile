import '../../evidence/claim.dart';
import '../../json/field_rules.dart';
import '../../json/json_reader.dart';
import '../../tasks/task_payload.dart';
import '../crop.dart';
import 'guidance_section.dart';

/// Reference guidance about one named subject.
final class GuidancePayload implements TaskPayload, HasClaims {
  /// Creates a payload without repeated sections or passages.
  GuidancePayload({
    required this.subjectId,
    required this.crop,
    List<GuidanceSection> sections = const [],
    List<String> passageIds = const [],
    List<Claim> findings = const [],
  }) : sections = List.unmodifiable(sections),
       passageIds = List.unmodifiable(passageIds),
       findings = List.unmodifiable(findings) {
    checkString(subjectId, 'subjectId');
    checkSize(this.passageIds.length, 'passageIds', max: maxPassages);
    checkSize(this.findings.length, 'findings', max: maxFindings);
    for (final passageId in this.passageIds) {
      checkString(passageId, 'passageIds entry');
    }
    if (hasRepeats(this.sections)) {
      throw ArgumentError('sections must not repeat');
    }
    if (hasRepeats(this.passageIds)) {
      throw ArgumentError('passageIds must not repeat');
    }
  }

  /// Decodes a payload found at [path].
  static GuidancePayload fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final subjectId = r.requireString('subjectId');
    final crop = r.requireEnum('crop', Crop.fromWire);
    final sections = r.requireList(
      'sections',
      (item, path) =>
          GuidanceSection.fromWire(JsonReader.asString(item, path), path),
      maxItems: GuidanceSection.values.length,
    );
    if (hasRepeats(sections)) r.fail('sections', 'duplicate section');
    final passageIds = r.requireList(
      'passageIds',
      JsonReader.asString,
      maxItems: maxPassages,
    );
    if (hasRepeats(passageIds)) r.fail('passageIds', 'duplicate id');
    final findings = r.requireList(
      'findings',
      Claim.fromJson,
      maxItems: maxFindings,
    );
    r.done();
    return GuidancePayload(
      subjectId: subjectId,
      crop: crop,
      sections: sections,
      passageIds: passageIds,
      findings: findings,
    );
  }

  /// The [payloadType] of this class.
  static const String type = 'Guidance';

  /// Most passages reported: one for each section.
  static const int maxPassages = 6;

  /// Most findings reported.
  static const int maxFindings = 6;

  /// The subject the guidance is about.
  final String subjectId;

  /// The crop it applies to.
  final Crop crop;

  /// The sections the returned passages came from; empty when none were found.
  final List<GuidanceSection> sections;

  /// The knowledge pack passages used.
  final List<String> passageIds;

  /// Statements drawn from those passages.
  final List<Claim> findings;

  @override
  String get payloadType => type;

  @override
  List<Claim> get claims => findings;

  @override
  Map<String, Object?> toJson() => {
    'subjectId': subjectId,
    'crop': crop.wireName,
    'sections': [for (final section in sections) section.wireName],
    'passageIds': passageIds,
    'findings': [for (final claim in findings) claim.toJson()],
  };
}
