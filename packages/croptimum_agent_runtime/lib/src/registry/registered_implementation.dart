import 'package:croptimum_contracts/croptimum_contracts.dart';

/// One registry entry as it stood when it was read.
final class RegisteredImplementation {
  /// Groups a worker with its declared capabilities and readiness.
  const RegisteredImplementation({
    required this.capabilities,
    required this.worker,
    required this.availability,
  });

  /// What the worker declared when it was registered.
  final AgentCapabilities capabilities;

  /// The worker to dispatch to.
  final AgentWorker worker;

  /// Readiness at the time this entry was read.
  final Availability availability;
}
