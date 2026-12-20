import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../implementation_option.dart';
import '../placement_context.dart';
import 'gated_policy.dart';

/// Baseline: hand-set rules (methodology A9.2).
///
/// A task prefers the cloud when the battery is below
/// `PlacementConfig.staticLowBatteryLevel` and the phone is known not to be
/// charging, or when its local implementation runs on the vision lane. It
/// prefers local otherwise. The other site is the fallback if the first is
/// gated out, so a down link sends the task local through the link gate.
final class StaticRules extends GatedPolicy {
  /// Creates the policy with the gates and thresholds of [config].
  StaticRules(super.config);

  @override
  String get name => 'static_rules';

  @override
  List<ImplementationOption> preferenceOrder(
    String taskId,
    List<ImplementationOption> options,
    PlacementContext context,
  ) {
    final local = [
      for (final o in options)
        if (o.site == ExecutionSite.local) o,
    ];
    final cloud = [
      for (final o in options)
        if (o.site == ExecutionSite.cloud) o,
    ];
    final visionTask = local.any((o) => o.lane == ExecutionLane.vision);
    return _lowBattery(context.snapshot) || visionTask
        ? [...cloud, ...local]
        : [...local, ...cloud];
  }

  // An unknown battery or charging state does not satisfy the rule.
  bool _lowBattery(PlacementSnapshot snapshot) {
    final level = snapshot.batteryLevel;
    return level != null &&
        level < config.staticLowBatteryLevel &&
        snapshot.charging == false;
  }
}
