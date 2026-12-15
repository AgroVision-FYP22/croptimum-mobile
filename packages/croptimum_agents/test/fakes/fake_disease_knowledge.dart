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

  /// Thrown by the matching call when set.
  Object? packInfoError;
  Object? resolveError;
  Object? passagesError;

  /// Run at the start of the matching call, to move a clock or cancel.
  void Function()? onPackInfo;
  void Function()? onResolve;
  void Function()? onPassages;

  /// Names of the calls made, in order.
  final List<String> calls = [];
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
  Future<Subject?> subjectForVisualLabel(String visualLabel) =>
      throw UnimplementedError('disease.lookup never maps a visual label');

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) async {
    calls.add('passages');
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
  Future<Distinction?> distinction(String subjectA, String subjectB) =>
      throw UnimplementedError('disease.lookup never reads a distinction');
}
