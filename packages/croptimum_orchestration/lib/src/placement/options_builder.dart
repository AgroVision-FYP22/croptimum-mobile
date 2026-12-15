import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'implementation_option.dart';
import 'mode/request_profile.dart';
import 'option_estimate.dart';
import 'placement_config.dart';
import 'sensitive_data.dart';
import 'task_graph_view.dart';

/// Builds the candidate [ImplementationOption]s for a turn's remaining tasks.
///
/// Pure: it reads the registry and the config and changes neither. Estimates
/// are unknown until M12.
final class PlacementOptionsBuilder {
  /// Creates a builder that reads candidates from [registry].
  ///
  /// Throws [ArgumentError] if [config] lacks an operation the registry holds,
  /// so a missing entry fails at startup and not in the middle of a turn.
  /// Construct it after the registry is sealed.
  PlacementOptionsBuilder({required this._registry, required this._config}) {
    final missing = [
      for (final signature in _registry.operationCatalog())
        if (!_config.operations.containsKey(signature.op)) signature.op,
    ];
    if (missing.isNotEmpty) {
      throw ArgumentError(
        'the placement config has no entry for: ${missing.join(', ')}',
      );
    }
  }

  final AgentRegistry _registry;
  final PlacementConfig _config;

  /// The kinds of user data [profile] says the request carries.
  static Set<SensitiveData> carriedDataOf(RequestProfile profile) => {
    if (profile.hasImage) SensitiveData.photo,
    if (profile.hasPoint) SensitiveData.location,
    if (profile.historyRequested) SensitiveData.history,
  };

  /// Options for every remaining task of [graph], by task, in Registry order.
  ///
  /// Not-ready implementations and, in a Mobile turn, cloud ones are kept, so
  /// the gates can say why they were removed. A cloud option's sensitive data
  /// is what its operation sends that the request [carriedData] contains.
  /// Throws [ArgumentError] for a cloud-owned turn or an operation the config
  /// does not know.
  Map<String, List<ImplementationOption>> build({
    required TaskGraphView graph,
    required ExecutionMode mode,
    required Set<SensitiveData> carriedData,
  }) {
    if (mode == ExecutionMode.cloud) {
      throw ArgumentError('a cloud-owned turn is not placed on the phone');
    }
    return {
      for (final taskId in graph.taskIds)
        if (graph.remainingTaskIds.contains(taskId))
          taskId: _optionsFor(taskId, graph.op(taskId), carriedData),
    };
  }

  List<ImplementationOption> _optionsFor(
    String taskId,
    String op,
    Set<SensitiveData> carriedData,
  ) {
    final exposed = _config
        .operation(op)
        .sensitiveInputs
        .intersection(carriedData);
    return [
      for (final entry in _registry.candidates(op))
        ImplementationOption(
          taskId: taskId,
          implId: entry.capabilities.implId,
          site: entry.capabilities.site,
          lane: entry.capabilities.lane,
          estimate: OptionEstimate.unknown(),
          availability: entry.availability,
          sensitiveData: entry.capabilities.site == ExecutionSite.cloud
              ? exposed
              : const {},
        ),
    ];
  }
}
