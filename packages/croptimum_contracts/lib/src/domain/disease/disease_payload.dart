import '../../evidence/claim.dart';
import '../../json/decode_exception.dart';
import '../../json/field_rules.dart';
import '../../json/json_reader.dart';
import '../../tasks/task_payload.dart';
import '../crop.dart';
import 'candidate.dart';
import 'disease_gate.dart';

/// What the user must supply again before a disease can be identified.
enum NeedsInput {
  /// A better photo.
  photo('photo'),

  /// The crop.
  crop('crop');

  const NeedsInput(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static NeedsInput fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// The result of identifying a disease from a leaf photo.
final class DiseasePayload implements TaskPayload, HasClaims {
  /// Creates a payload whose parts agree with its [gate].
  DiseasePayload({
    required this.crop,
    required List<Candidate> candidates,
    required this.gate,
    List<String> symptomIds = const [],
    List<Claim> findings = const [],
    this.needsInput,
    this.pestSuspected = false,
    this.discriminator,
  }) : candidates = List.unmodifiable(candidates),
       symptomIds = List.unmodifiable(symptomIds),
       findings = List.unmodifiable(findings) {
    checkSize(this.candidates.length, 'candidates', max: maxCandidates);
    checkSize(this.symptomIds.length, 'symptomIds');
    checkSize(this.findings.length, 'findings', max: maxFindings);
    for (final symptomId in this.symptomIds) {
      checkString(symptomId, 'symptomIds entry');
    }
    final violation = _violation(
      this.candidates,
      gate,
      this.findings,
      needsInput,
      discriminator,
    );
    if (violation != null) {
      throw ArgumentError('${violation.field}: ${violation.message}');
    }
  }

  /// Decodes a payload found at [path].
  static DiseasePayload fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final crop = r.requireEnum('crop', Crop.fromWire);
    final candidates = r.requireList(
      'candidates',
      Candidate.fromJson,
      maxItems: maxCandidates,
    );
    final gate = r.requireEnum('gate', DiseaseGate.fromWire);
    final symptomIds = r.requireList('symptomIds', JsonReader.asString);
    final findings = r.requireList(
      'findings',
      Claim.fromJson,
      maxItems: maxFindings,
    );
    final needsInputName = r.optionalString('needsInput');
    final needsInput = needsInputName == null
        ? null
        : NeedsInput.fromWire(needsInputName, r.pathOf('needsInput'));
    final pestSuspected = r.optionalBool('pestSuspected') ?? false;
    final discriminatorJson = r.optionalValue('discriminator');
    final discriminator = discriminatorJson == null
        ? null
        : Claim.fromJson(discriminatorJson, r.pathOf('discriminator'));
    r.done();

    final violation = _violation(
      candidates,
      gate,
      findings,
      needsInput,
      discriminator,
    );
    if (violation != null) {
      throw DecodeException(r.pathOf(violation.field), violation.message);
    }
    return DiseasePayload(
      crop: crop,
      candidates: candidates,
      gate: gate,
      symptomIds: symptomIds,
      findings: findings,
      needsInput: needsInput,
      pestSuspected: pestSuspected,
      discriminator: discriminator,
    );
  }

  static RuleViolation? _violation(
    List<Candidate> candidates,
    DiseaseGate gate,
    List<Claim> findings,
    NeedsInput? needsInput,
    Claim? discriminator,
  ) {
    for (var i = 1; i < candidates.length; i++) {
      if (candidates[i].score > candidates[i - 1].score) {
        return (
          field: 'candidates[$i].score',
          message: 'candidates must be sorted by score, highest first',
        );
      }
    }
    final outOfScope = gate == DiseaseGate.outOfScope;
    if (needsInput != null) {
      if (!outOfScope) {
        return (field: 'needsInput', message: 'only allowed when out of scope');
      }
      if (candidates.isNotEmpty) {
        return (field: 'candidates', message: 'not allowed with needsInput');
      }
    }
    if (!outOfScope && candidates.isEmpty) {
      return (field: 'candidates', message: 'required for this gate');
    }
    if (outOfScope && findings.isNotEmpty) {
      return (field: 'findings', message: 'not allowed when out of scope');
    }
    if (discriminator != null) {
      if (gate != DiseaseGate.uncertain) {
        return (field: 'discriminator', message: 'only allowed when uncertain');
      }
      if (candidates.length < 2) {
        return (field: 'discriminator', message: 'needs two candidates');
      }
    }
    return null;
  }

  /// The [payloadType] of this class.
  static const String type = 'Disease';

  /// Most candidates reported.
  static const int maxCandidates = 3;

  /// Most findings reported.
  static const int maxFindings = 6;

  /// The crop the photo was scored for.
  final Crop crop;

  /// Highest score first; empty only when out of scope.
  final List<Candidate> candidates;

  /// How far [candidates] can be relied on.
  final DiseaseGate gate;

  /// Symptoms matched; nothing on the phone fills this yet.
  final List<String> symptomIds;

  /// Statements drawn from guidance text, allowed when accepted or uncertain;
  /// empty when out of scope.
  final List<Claim> findings;

  /// Set when a new input could turn an out-of-scope result into an answer.
  final NeedsInput? needsInput;

  /// Whether the leaf damage looks like a pest rather than a disease.
  final bool pestSuspected;

  /// How the top two candidates of an uncertain result differ.
  final Claim? discriminator;

  @override
  String get payloadType => type;

  @override
  List<Claim> get claims => List.unmodifiable([...findings, ?discriminator]);

  @override
  Map<String, Object?> toJson() => {
    'crop': crop.wireName,
    'candidates': [for (final candidate in candidates) candidate.toJson()],
    'gate': gate.wireName,
    'symptomIds': symptomIds,
    'findings': [for (final claim in findings) claim.toJson()],
    'needsInput': ?needsInput?.wireName,
    if (pestSuspected) 'pestSuspected': true,
    'discriminator': ?discriminator?.toJson(),
  };
}
