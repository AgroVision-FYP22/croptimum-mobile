import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../implementation_option.dart';
import '../placement_context.dart';
import 'gated_policy.dart';

/// Baseline: every task runs on its first feasible local implementation, in
/// Registry order. A task with none is blocked, even if the cloud could run it.
final class AlwaysLocal extends GatedPolicy {
  /// Creates the policy with the gates of [config].
  AlwaysLocal(super.config);

  @override
  String get name => 'always_local';

  @override
  List<ImplementationOption> preferenceOrder(
    String taskId,
    List<ImplementationOption> options,
    PlacementContext context,
  ) => [
    for (final option in options)
      if (option.site == ExecutionSite.local) option,
  ];
}
