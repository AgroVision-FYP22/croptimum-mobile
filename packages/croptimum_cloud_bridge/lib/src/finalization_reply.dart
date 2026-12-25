import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'task_failure.dart';

/// The longest answer and reason accepted, the server's own limits.
const _maxAnswerLength = 20000;
const _maxReasonLength = 4096;

/// What the cloud decided about one turn.
sealed class FinalizationReply {
  const FinalizationReply();
}

/// The answer passed the cloud's judge.
final class AnswerPassed extends FinalizationReply {
  const AnswerPassed(
    this.text, {
    this.sources = const [],
    this.partial = false,
  });

  final String text;

  /// What the answer rests on.
  final List<AnswerSource> sources;

  /// Whether some part of the question could not be confirmed.
  final bool partial;
}

/// The cloud asks for these tasks to be run again.
final class AnswerRevise extends FinalizationReply {
  const AnswerRevise(this.taskIds);

  final Set<String> taskIds;
}

/// The cloud could not give an answer it can stand behind.
final class AnswerAbstain extends FinalizationReply {
  const AnswerAbstain(this.safeReason);

  final String safeReason;
}

/// A readable reply: the decision, or why none could be made.
typedef ReadFinalization = ({
  FinalizationReply? decision,
  TaskFailureCode? error,
});

/// A source of an answer.
typedef AnswerSource = ({String source, int? page});

/// Reads a 200 reply, or throws [CloudFailure] with `badResult` when it is not
/// an acceptable answer to the request named here. Fields this app does not
/// know are ignored.
ReadFinalization readFinalizationReply(
  List<int> body, {
  required String turnId,
  required int revision,
  required String requestId,
  required Set<String> taskIds,
  required int revisionsLeft,
}) {
  try {
    final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    if (json['v'] != 1 ||
        json['turnId'] != turnId ||
        json['revision'] != revision ||
        json['requestId'] != requestId) {
      throw const CloudFailure(
        TaskFailureCode.badResult,
        'The reply answers another request.',
      );
    }
    final decision = json['decision'] as String?;
    final error = json['error'] as Map<String, Object?>?;
    final text = json['finalText'] as String?;
    final reason = json['safeReason'] as String?;
    final revise = (json['taskIdsToRevise'] as List? ?? const [])
        .cast<String>()
        .toSet();
    final citations = (json['citations'] as List? ?? const [])
        .cast<Map<String, Object?>>();
    final partial = json['partial'] as bool? ?? false;

    // Exactly the content of the decision, and nothing of another.
    final given = [
      if (text != null) 'pass',
      if (reason != null) 'abstain',
      if (revise.isNotEmpty) 'revise',
    ];
    final consistent = decision == null
        ? error != null && given.isEmpty
        : error == null && given.length == 1 && given.single == decision;
    if (!consistent ||
        (decision != 'pass' && (citations.isNotEmpty || partial))) {
      throw _unreadable;
    }

    if (decision == null) {
      final code = TaskErrorCode.values.firstWhere(
        (code) => code.wireName == error!['code'],
      );
      return (decision: null, error: TaskFailureCode.values.byName(code.name));
    }
    final FinalizationReply reply;
    switch (decision) {
      case 'pass':
        if (!_usable(text!, _maxAnswerLength)) throw _unreadable;
        reply = AnswerPassed(
          text,
          partial: partial,
          sources: [
            for (final citation in citations)
              (
                source: citation['source'] as String,
                page: citation['page'] as int?,
              ),
          ],
        );
      case 'abstain':
        if (!_usable(reason!, _maxReasonLength)) throw _unreadable;
        reply = AnswerAbstain(reason);
      case 'revise':
        if (revisionsLeft < 1 || !taskIds.containsAll(revise)) {
          throw _unreadable;
        }
        reply = AnswerRevise(revise);
      default:
        throw _unreadable;
    }
    return (decision: reply, error: null);
  } on CloudFailure {
    rethrow;
  } catch (_) {
    // A wrong shape arrives as an Error from a cast.
    throw _unreadable;
  }
}

bool _usable(String text, int limit) =>
    text.trim().isNotEmpty && text.length <= limit;

const _unreadable = CloudFailure(
  TaskFailureCode.badResult,
  'The reply could not be read.',
);
