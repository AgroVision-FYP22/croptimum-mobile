import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'operation_signature.dart';
import 'registered_implementation.dart';
import 'registry_exception.dart';

/// Indexes worker implementations by operation and tracks their readiness.
///
/// It filters and never ranks: placement chooses among what it returns. It is
/// meant for a single isolate and does no locking.
final class AgentRegistry {
  /// Creates an empty registry that stamps availability with [clock].
  AgentRegistry({required this._clock});

  /// The only task contract version the registry accepts.
  static const int _contractVersion = 1;

  final Clock _clock;
  final Map<String, RegisteredImplementation> _byImplId = {};
  final Map<String, OperationSignature> _signatures = {};
  bool _sealed = false;
  int _generation = 0;

  /// Counts availability changes, so a stale read can be detected.
  int get generation => _generation;

  /// Adds [worker]. Throws [RegistryException] and changes nothing on refusal.
  void register(
    AgentWorker worker, {
    bool initiallyReady = true,
    String? reason,
  }) {
    if (_sealed) {
      throw RegistryException(RegistryErrorCode.sealed);
    }
    final capabilities = worker.capabilities;
    _checkCapabilities(capabilities);
    final implId = capabilities.implId;
    if (_byImplId.containsKey(implId)) {
      throw RegistryException(RegistryErrorCode.duplicateImpl, implId);
    }
    final signature = OperationSignature(
      op: capabilities.op,
      ports: capabilities.ports,
      requiredPorts: capabilities.requiredPorts,
      payloadType: capabilities.payloadType,
    );
    final known = _signatures[signature.op];
    if (known != null && !known.hasSameShape(signature)) {
      throw RegistryException(
        RegistryErrorCode.signatureMismatch,
        '$implId differs from the registered ${signature.op}',
      );
    }
    // Built before any write, so an empty reason leaves the registry as it was.
    final entry = RegisteredImplementation(
      capabilities: capabilities,
      worker: worker,
      availability: Availability(
        implId: implId,
        generation: _generation,
        ready: initiallyReady,
        reason: reason,
        observedAt: _clock.nowUtc(),
      ),
    );
    _byImplId[implId] = entry;
    _signatures.putIfAbsent(signature.op, () => signature);
  }

  /// Closes registration once bootstrap has finished.
  void seal() => _sealed = true;

  /// Ready implementations of [op] on [allowedSites]: local before cloud, then
  /// by `implId`.
  List<RegisteredImplementation> match(
    String op, {
    required Set<ExecutionSite> allowedSites,
  }) => List.unmodifiable(
    candidates(op).where(
      (entry) =>
          entry.availability.ready &&
          allowedSites.contains(entry.capabilities.site),
    ),
  );

  /// Every implementation of [op], ready or not, in the order of [match].
  List<RegisteredImplementation> candidates(String op) {
    final found = [
      for (final entry in _byImplId.values)
        if (entry.capabilities.op == op) entry,
    ]..sort(_bySiteThenImplId);
    return List.unmodifiable(found);
  }

  /// Records readiness; the generation rises only if [ready] or [reason] differs.
  void setAvailability(String implId, {required bool ready, String? reason}) {
    final entry = implementation(implId);
    final current = entry.availability;
    if (current.ready == ready && current.reason == reason) return;
    final availability = Availability(
      implId: implId,
      generation: _generation + 1,
      ready: ready,
      reason: reason,
      observedAt: _clock.nowUtc(),
    );
    _generation = availability.generation;
    _byImplId[implId] = RegisteredImplementation(
      capabilities: entry.capabilities,
      worker: entry.worker,
      availability: availability,
    );
  }

  /// Every registered operation, sorted by name, whether or not it is ready.
  List<OperationSignature> operationCatalog() => List.unmodifiable(
    _signatures.values.toList()..sort((a, b) => a.op.compareTo(b.op)),
  );

  /// The entry for [implId]; throws `unknown_impl` if there is none.
  RegisteredImplementation implementation(String implId) =>
      _byImplId[implId] ??
      (throw RegistryException(RegistryErrorCode.unknownImpl, implId));

  static void _checkCapabilities(AgentCapabilities capabilities) {
    if (capabilities.contractVersion != _contractVersion) {
      throw RegistryException(
        RegistryErrorCode.invalidCapabilities,
        '${capabilities.implId}: unsupported contract version '
        '${capabilities.contractVersion}',
      );
    }
    if (!capabilities.ports.keys.toSet().containsAll(
      capabilities.requiredPorts,
    )) {
      throw RegistryException(
        RegistryErrorCode.invalidCapabilities,
        '${capabilities.implId}: a required port is not declared',
      );
    }
  }

  static int _bySiteThenImplId(
    RegisteredImplementation a,
    RegisteredImplementation b,
  ) {
    // ExecutionSite declares local before cloud.
    final bySite = a.capabilities.site.index.compareTo(
      b.capabilities.site.index,
    );
    return bySite != 0
        ? bySite
        : a.capabilities.implId.compareTo(b.capabilities.implId);
  }
}
