/// What one operation takes and returns, without naming any implementation.
final class OperationSignature {
  /// Creates an unmodifiable signature with its ports sorted by name.
  OperationSignature({
    required this.op,
    required Map<String, String> ports,
    required Set<String> requiredPorts,
    required this.payloadType,
  }) : ports = Map.unmodifiable({
         for (final name in ports.keys.toList()..sort()) name: ports[name]!,
       }),
       requiredPorts = Set.unmodifiable(requiredPorts.toList()..sort());

  /// `agent.operation`.
  final String op;

  /// Port name to `text`, `artifact` or `payload:<PayloadType>`.
  final Map<String, String> ports;

  /// Ports a request must bind.
  final Set<String> requiredPorts;

  /// The `payloadType` of successful results.
  final String payloadType;

  /// Whether [other] has the same ports, required ports and payload type.
  bool hasSameShape(OperationSignature other) =>
      payloadType == other.payloadType &&
      ports.length == other.ports.length &&
      ports.entries.every((port) => other.ports[port.key] == port.value) &&
      requiredPorts.length == other.requiredPorts.length &&
      requiredPorts.containsAll(other.requiredPorts);
}
