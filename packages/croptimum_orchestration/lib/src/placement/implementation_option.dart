import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'option_estimate.dart';
import 'sensitive_data.dart';

/// One implementation that could run one task.
final class ImplementationOption {
  /// Creates an option; [sensitiveData] is what it would send out of the phone.
  ImplementationOption({
    required this.taskId,
    required this.implId,
    required this.site,
    required this.lane,
    required this.estimate,
    required this.availability,
    Set<SensitiveData> sensitiveData = const {},
  }) : sensitiveData = Set.unmodifiable(sensitiveData) {
    if (taskId.isEmpty) throw ArgumentError('taskId must not be empty');
    if (implId.isEmpty) throw ArgumentError('implId must not be empty');
    if (availability.implId != implId) {
      throw ArgumentError('availability belongs to another implementation');
    }
  }

  /// Task this option would run.
  final String taskId;

  /// Implementation in the Registry.
  final String implId;

  /// Where it runs.
  final ExecutionSite site;

  /// The resource it competes for.
  final ExecutionLane lane;

  /// Expected cost and quality.
  final OptionEstimate estimate;

  /// Readiness when the option was built.
  final Availability availability;

  /// Kinds of user data this option would send to the cloud. Empty for a local
  /// option and for a cloud option whose request carries none.
  final Set<SensitiveData> sensitiveData;

  /// Whether this option would expose sensitive data.
  bool get exposesSensitiveData => sensitiveData.isNotEmpty;
}
