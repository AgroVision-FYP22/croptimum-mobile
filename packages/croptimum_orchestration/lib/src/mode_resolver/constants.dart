import 'package:croptimum_contracts/croptimum_contracts.dart';

const modeResolverPolicyVersion = 'mode-v1';
const modeResolverMaxCapabilityAge = Duration(seconds: 15);

/// Automatic selection is opt-in through the user's explicit Auto preference.
const automaticModeOrder = [
  ExecutionMode.hybrid,
  ExecutionMode.cloud,
  ExecutionMode.mobile,
];
