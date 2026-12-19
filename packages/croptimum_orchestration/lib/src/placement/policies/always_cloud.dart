import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../implementation_option.dart';
import '../placement_context.dart';
import 'gated_policy.dart';

/// Baseline: every task runs on its first feasible cloud implementation. A task
/// with none is blocked. In phase 1 every task is blocked, because the cloud
/// gates reject every cloud option.
final class AlwaysCloud extends GatedPolicy {
  /// Creates the policy with the gates of [config].
  AlwaysCloud(super.config);

  @override
  String get name => 'always_cloud';

  @override
  List<ImplementationOption> preferenceOrder(
    String taskId,
    List<ImplementationOption> options,
    PlacementContext context,
  ) => [
    for (final option in options)
      if (option.site == ExecutionSite.cloud) option,
  ];
}
