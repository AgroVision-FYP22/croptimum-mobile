import 'dart:math';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'catalog_en.dart';
import 'constants.dart';
import 'draft.dart';
import '../findings/findings_renderer.dart';
import '../findings/select_findings.dart';
import 'finding_renderer.dart';
import 'message_catalog.dart';
import 'weather_renderer.dart';

/// Writes the answer from accepted findings using fixed templates.
///
/// No language model is involved, and the same inputs always give the same
/// text. Each line is produced together with the claim that describes it.
class TemplateSynthesizer {
  TemplateSynthesizer({
    List<FindingRenderer> renderers = const [WeatherFindingRenderer()],
    this.policy = const FreshnessPolicy(),
    this.maxLength = maxDraftLength,
    this.maxClaims = maxDraftClaims,
  }) : _byType = {for (final r in renderers) r.type: r},
       _byOperation = {
         for (final r in renderers)
           for (final operation in r.operationIds) operation: r,
       };

  final FreshnessPolicy policy;

  /// Limits for each task in the plan. The Judge applies the same ones.
  final int maxLength;
  final int maxClaims;
  final Map<ValueType, FindingRenderer> _byType;
  final Map<OperationId, FindingRenderer> _byOperation;

  /// Throws [StateError] if a renderer asks for a message the catalog lacks.
  Draft compose({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime now,
  }) {
    final language = languageOf(locale);
    final catalog = messageCatalogs[language.language]!;
    final context = RenderContext(now: now, policy: policy);

    var fragments = _fragments(snapshot, gaps, context);
    if (fragments.isEmpty) {
      fragments = [
        Fragment(
          key: 'gap.generic',
          kind: ClaimKind.limitation,
          taskId: 'none',
        ),
      ];
    }
    // Drop optional lines, last first, until the answer fits.
    final room = max(1, snapshot.tasks.length);
    while (_tooLong(fragments, catalog, room)) {
      final index = fragments.lastIndexWhere((f) => f.optional);
      if (index < 0) break;
      fragments = [...fragments]..removeAt(index);
    }
    return _write(fragments, catalog, language);
  }

  List<Fragment> _fragments(
    WorkflowSnapshot snapshot,
    List<SettledGap> gaps,
    RenderContext context,
  ) {
    final fragments = <Fragment>[];
    final known = <String>{};
    var showsForecast = false;
    for (final record in snapshot.tasks) {
      known.add(record.taskId);
      final result = snapshot.acceptedResults[record.taskId];
      final accepted =
          result != null &&
          (record.state == TaskState.succeeded ||
              record.state == TaskState.partial);
      if (accepted) {
        final type = result.payload?.type;
        final rendered = result.findings.isNotEmpty
            ? const FindingsRenderer().render(
                result,
                RenderContext(
                  now: context.now,
                  policy: context.policy,
                  holdDoses: holdsDoses(snapshot, record.taskId),
                ),
              )
            : _byType[type]?.render(result, context) ??
                  [_unsupported(record.taskId)];
        fragments.addAll(rendered);
        showsForecast |=
            type == forecastValueType &&
            rendered.any((fragment) => fragment.kind == ClaimKind.fact);
      } else {
        final operation = record.activeAttempt?.operationId;
        fragments.add(
          Fragment(
            key: _byOperation[operation]?.unavailableKey ?? 'gap.generic',
            kind: ClaimKind.limitation,
            taskId: record.taskId,
          ),
        );
      }
    }
    fragments.addAll(_notes(snapshot, showsForecast: showsForecast));
    for (final gap in gaps) {
      if (known.add(gap.taskId)) {
        fragments.add(
          Fragment(
            key: 'gap.generic',
            kind: ClaimKind.limitation,
            taskId: gap.taskId,
          ),
        );
      }
    }
    return fragments;
  }

  /// What the turn inputs say about how they were obtained, such as a place
  /// taken from a town name. The key is the claim's task, so the Judge can
  /// check that each note is stated, whichever wording it gets.
  List<Fragment> _notes(
    WorkflowSnapshot snapshot, {
    required bool showsForecast,
  }) {
    final keys =
        snapshot.currentInputVersions.keys.where(isTurnNoteVersionKey).toList()
          ..sort();
    return [
      for (final key in keys)
        Fragment(
          key: _noteMessage(turnNoteName(key), showsForecast: showsForecast),
          kind: ClaimKind.limitation,
          taskId: key,
        ),
    ];
  }

  /// The wording of the approximate place speaks of a forecast, so an answer
  /// that shows none, such as a fertilizer table, gets one that does not.
  static String _noteMessage(String name, {required bool showsForecast}) {
    if (name == 'approximate_location' && !showsForecast) {
      return 'note.approximate_area';
    }
    final message = 'note.$name';
    return englishCatalog.messages.containsKey(message)
        ? message
        : 'gap.generic';
  }

  Fragment _unsupported(String taskId) => Fragment(
    key: 'gap.unsupported_finding',
    kind: ClaimKind.limitation,
    taskId: taskId,
    args: {'task': taskId},
  );

  bool _tooLong(List<Fragment> fragments, MessageCatalog catalog, int room) {
    var length = 0;
    for (final fragment in fragments) {
      length += catalog.render(fragment.key, fragment.args).length + 1;
    }
    return length - 1 > maxLength * room || fragments.length > maxClaims * room;
  }

  Draft _write(
    List<Fragment> fragments,
    MessageCatalog catalog,
    ({String language, bool fellBack}) language,
  ) {
    final text = StringBuffer();
    final claims = <DraftClaim>[];
    for (final fragment in fragments) {
      if (text.isNotEmpty) text.write('\n');
      final start = text.length;
      text.write(catalog.render(fragment.key, fragment.args));
      claims.add(
        DraftClaim(
          id: 'c${claims.length + 1}',
          kind: fragment.kind,
          start: start,
          end: text.length,
          taskIds: [fragment.taskId],
          citations: fragment.citations,
          values: fragment.values,
          messageKey: fragment.key,
        ),
      );
    }
    return Draft(
      text: text.toString(),
      language: language.language,
      templateVersion: templateVersion,
      claims: claims,
      languageFallback: language.fellBack,
      reviewed: catalog.reviewed,
    );
  }
}
