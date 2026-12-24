import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../support/builders.dart';

/// A programmable [DiseaseKnowledge] that behaves like the real reader where
/// the real reader's notes say it matters: the passage limit covers all the
/// requested sections together, and passages come in the order of the sections.
final class FakeDiseaseKnowledge implements DiseaseKnowledge {
  FakeDiseaseKnowledge({
    PackInfo? pack,
    SubjectResolution? resolution,
    List<Passage> rows = const [],
  }) : pack = pack ?? makePack(),
       resolution = resolution ?? Resolved(subject()),
       rows = List.of(rows);

  PackInfo pack;
  SubjectResolution resolution;

  /// Every passage in the fake pack, in pack order.
  List<Passage> rows;

  /// When set, `passages` returns this instead of querying [rows].
  List<Passage>? passagesOverride;

  /// The spray table of the fake pack.
  List<Treatment> sprays = [];

  /// The subject each classifier label maps to; an unlisted label is unmapped.
  Map<String, Subject> subjectsByLabel = {};

  /// The distinctions in the fake pack, each returned for its own order only.
  List<Distinction> distinctions = [];

  /// When set, `distinction` returns this instead of querying [distinctions].
  Distinction? distinctionOverride;

  /// Thrown by the matching call when set.
  Object? packInfoError;
  Object? resolveError;
  Object? passagesError;
  Object? subjectError;
  Object? distinctionError;

  /// Run at the start of the matching call, to move a clock or cancel.
  void Function()? onPackInfo;
  void Function()? onResolve;
  void Function()? onPassages;
  void Function()? onSubject;
  void Function()? onDistinction;

  /// Names of the calls made, in order.
  final List<String> calls = [];
  final List<String> mappedLabels = [];
  (String, String)? askedDistinction;
  String? askedSubjectId;
  String? resolvedTopic;
  Crop? resolvedCrop;
  List<GuidanceSection>? requestedSections;
  int? requestedLimit;

  @override
  Future<PackInfo> packInfo() async {
    calls.add('packInfo');
    onPackInfo?.call();
    if (packInfoError case final error?) throw error;
    return pack;
  }

  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) async {
    calls.add('resolve');
    resolvedTopic = topic;
    resolvedCrop = crop;
    onResolve?.call();
    if (resolveError case final error?) throw error;
    return resolution;
  }

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) async {
    calls.add('subjectForVisualLabel');
    mappedLabels.add(visualLabel);
    onSubject?.call();
    if (subjectError case final error?) throw error;
    return subjectsByLabel[visualLabel];
  }

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) async {
    calls.add('passages');
    askedSubjectId = subjectId;
    requestedSections = sections;
    requestedLimit = limit;
    onPassages?.call();
    if (passagesError case final error?) throw error;
    if (passagesOverride case final override?) return override;
    final found = <Passage>[];
    for (final section in sections) {
      found.addAll(
        rows.where(
          (row) =>
              row.subjectId == subjectId &&
              row.crop == crop &&
              row.section == section,
        ),
      );
    }
    return found.take(limit).toList();
  }

  @override
  Future<Distinction?> distinction(String subjectA, String subjectB) async {
    calls.add('distinction');
    askedDistinction = (subjectA, subjectB);
    onDistinction?.call();
    if (distinctionError case final error?) throw error;
    if (distinctionOverride case final override?) return override;
    // Like the real reader: the text stored for exactly this order, if any.
    return distinctions
        .where((d) => d.subjectA == subjectA && d.subjectB == subjectB)
        .firstOrNull;
  }

  @override
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  }) async {
    calls.add('treatments');
    return [
      for (final row in sprays)
        if (row.subjectId == subjectId && row.crop == crop) row,
    ];
  }
}
