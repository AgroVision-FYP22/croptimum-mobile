import '../execution/execution_site.dart';
import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// The local resource a worker competes for.
enum ExecutionLane {
  /// The on-device language model.
  slm('slm'),

  /// The on-device vision model.
  vision('vision'),

  /// Fixed code with no model.
  deterministic('deterministic'),

  /// A remote service.
  cloud('cloud');

  const ExecutionLane(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ExecutionLane fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// What one implementation of one operation declares about itself.
///
/// The Registry, not this type, checks that [contractVersion] is supported and
/// that [requiredPorts] are all in [ports].
final class AgentCapabilities {
  /// Creates a validated, unmodifiable record.
  AgentCapabilities({
    required this.agent,
    required this.op,
    required this.implId,
    required this.implementationVersion,
    required this.site,
    required this.lane,
    required this.contractVersion,
    required Map<String, String> ports,
    required Set<String> requiredPorts,
    required this.payloadType,
    List<String> requiredModels = const [],
    List<String> requiredPacks = const [],
    this.resourceProfileKey,
    required this.supportsCancel,
  }) : ports = Map.unmodifiable(ports),
       requiredPorts = Set.unmodifiable(requiredPorts),
       requiredModels = List.unmodifiable(requiredModels),
       requiredPacks = List.unmodifiable(requiredPacks) {
    checkString(agent, 'agent');
    checkString(op, 'op', pattern: operationPattern);
    if (!_isOperationOf(agent, op)) {
      throw ArgumentError('op must start with the agent name and a dot');
    }
    checkString(implId, 'implId');
    checkString(implementationVersion, 'implementationVersion');
    checkAtLeast(contractVersion, 1, 'contractVersion');
    checkSize(this.ports.length, 'ports', max: maxPorts);
    for (final MapEntry(:key, :value) in this.ports.entries) {
      checkString(key, 'ports name', pattern: portPattern);
      checkString(value, 'ports type', pattern: portTypePattern);
    }
    checkSize(this.requiredPorts.length, 'requiredPorts', max: maxPorts);
    for (final port in this.requiredPorts) {
      checkString(port, 'requiredPorts entry', pattern: portPattern);
    }
    checkString(payloadType, 'payloadType');
    checkSize(this.requiredModels.length, 'requiredModels');
    for (final model in this.requiredModels) {
      checkString(model, 'requiredModels entry');
    }
    checkSize(this.requiredPacks.length, 'requiredPacks');
    for (final pack in this.requiredPacks) {
      checkString(pack, 'requiredPacks entry');
    }
    if (resourceProfileKey case final key?) {
      checkString(key, 'resourceProfileKey');
    }
  }

  /// Decodes capabilities found at [path].
  static AgentCapabilities fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final required = r.requireList(
      'requiredPorts',
      (item, path) => JsonReader.asString(item, path, pattern: portPattern),
      maxItems: maxPorts,
    );
    if (required.toSet().length != required.length) {
      r.fail('requiredPorts', 'duplicate port');
    }
    final agent = r.requireString('agent');
    final op = r.requireString('op', pattern: operationPattern);
    if (!_isOperationOf(agent, op)) {
      r.fail('op', 'does not belong to the agent');
    }
    final value = AgentCapabilities(
      agent: agent,
      op: op,
      implId: r.requireString('implId'),
      implementationVersion: r.requireString('implementationVersion'),
      site: r.requireEnum('site', ExecutionSite.fromWire),
      lane: r.requireEnum('lane', ExecutionLane.fromWire),
      contractVersion: r.requireInt('contractVersion', min: 1),
      ports: r.requireMap(
        'ports',
        (item, path) =>
            JsonReader.asString(item, path, pattern: portTypePattern),
        keyPattern: portPattern,
        maxEntries: maxPorts,
      ),
      requiredPorts: required.toSet(),
      payloadType: r.requireString('payloadType'),
      requiredModels: r.requireList('requiredModels', JsonReader.asString),
      requiredPacks: r.requireList('requiredPacks', JsonReader.asString),
      resourceProfileKey: r.optionalString('resourceProfileKey'),
      supportsCancel: r.requireBool('supportsCancel'),
    );
    r.done();
    return value;
  }

  static bool _isOperationOf(String agent, String op) =>
      op.startsWith('$agent.');

  /// Most ports one operation may declare.
  static const int maxPorts = 8;

  /// Agent name, the prefix of [op].
  final String agent;

  /// `agent.operation`.
  final String op;

  /// Unique ID of this implementation.
  final String implId;

  /// Version reported in its results.
  final String implementationVersion;

  /// Where it runs.
  final ExecutionSite site;

  /// What it competes with for resources.
  final ExecutionLane lane;

  /// Task contract version it speaks.
  final int contractVersion;

  /// Port name to `text`, `artifact` or `payload:<PayloadType>`.
  final Map<String, String> ports;

  /// Ports a request must bind.
  final Set<String> requiredPorts;

  /// The `payloadType` of successful results.
  final String payloadType;

  /// Models that must be installed.
  final List<String> requiredModels;

  /// Knowledge packs that must be installed.
  final List<String> requiredPacks;

  /// Key of the measured profile, held outside the registration.
  final String? resourceProfileKey;

  /// Whether it stops when asked to.
  final bool supportsCancel;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'agent': agent,
    'op': op,
    'implId': implId,
    'implementationVersion': implementationVersion,
    'site': site.wireName,
    'lane': lane.wireName,
    'contractVersion': contractVersion,
    'ports': ports,
    'requiredPorts': requiredPorts.toList()..sort(),
    'payloadType': payloadType,
    'requiredModels': requiredModels,
    'requiredPacks': requiredPacks,
    'resourceProfileKey': ?resourceProfileKey,
    'supportsCancel': supportsCancel,
  };
}
