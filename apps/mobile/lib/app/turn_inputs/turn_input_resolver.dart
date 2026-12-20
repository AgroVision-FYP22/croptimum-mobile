import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'turn_inputs.dart';

/// Gives each task the values its bindings name: turn inputs from
/// [TurnInputs], and earlier tasks' accepted results from the snapshot.
///
/// A task that asks for something missing gets no value for it, so the
/// executor's own check fails that task instead of running it on a guess.
class TurnInputResolver implements TaskInputResolver {
  TurnInputResolver(this.inputs);

  final TurnInputs inputs;

  @override
  Future<ResolvedTaskInputs> resolve({
    required ValidatedTask task,
    required WorkflowSnapshot snapshot,
    required ImplementationDescriptor implementation,
  }) async {
    final values = <String, TypedValue>{};
    final reads = <ConsumedInputVersion>[];
    final seen = <String>{};

    void read(ConsumedInputVersion? version) {
      if (version != null && seen.add(version.key)) reads.add(version);
    }

    for (final entry in task.inputs.entries) {
      final binding = entry.value;
      switch (binding.sourceKind) {
        case InputSourceKind.turnInput:
          final value = inputs.values[binding.sourceId];
          if (value == null) continue;
          values[entry.key] = value;
          read(snapshot.currentInputVersions[binding.sourceId]);
        case InputSourceKind.taskOutput:
          final payload = snapshot.acceptedResults[binding.sourceId]?.payload;
          if (payload == null) continue;
          values[entry.key] = payload;
          read(
            snapshot.currentInputVersions[taskOutputVersionKey(
              binding.sourceId!,
            )],
          );
        case InputSourceKind.absentOptional:
          break;
      }
    }

    return ResolvedTaskInputs(
      values: values,
      reads: reads,
      digest: canonicalDigest({
        'task': task.id,
        'reads': [
          for (final r in reads)
            {'key': r.key, 'version': r.version, 'digest': r.digest},
        ],
      }),
    );
  }
}
