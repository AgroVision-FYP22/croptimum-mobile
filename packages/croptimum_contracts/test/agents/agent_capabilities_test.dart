import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';

AgentCapabilities build({
  Map<String, String> ports = const {'topic': 'text', 'crop': 'text'},
  Set<String> requiredPorts = const {'topic', 'crop'},
  int contractVersion = 1,
  String agent = 'disease',
  String op = 'disease.lookup',
  String? resourceProfileKey = 'disease.lookup/local',
}) => AgentCapabilities(
  agent: agent,
  op: op,
  implId: 'disease-lookup-local',
  implementationVersion: '1.0.0',
  site: ExecutionSite.local,
  lane: ExecutionLane.deterministic,
  contractVersion: contractVersion,
  ports: ports,
  requiredPorts: requiredPorts,
  payloadType: 'Guidance',
  requiredPacks: ['disease'],
  resourceProfileKey: resourceProfileKey,
  supportsCancel: true,
);

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('agent_capabilities');
    expect(wire(build().toJson()), json);
    expect(wire(AgentCapabilities.fromJson(json).toJson()), json);
  });

  test('omits an absent resource profile key', () {
    final json = build(resourceProfileKey: null).toJson();
    expect(json.keys, isNot(contains('resourceProfileKey')));
  });

  test('has the documented lanes', () {
    expect(ExecutionLane.values.map((l) => l.wireName), [
      'slm',
      'vision',
      'deterministic',
      'cloud',
    ]);
  });

  test('leaves version support and port subsets to the registry', () {
    final other = build(contractVersion: 2, requiredPorts: {'photo'});
    final decoded = AgentCapabilities.fromJson(wire(other.toJson()));
    expect(decoded.contractVersion, 2);
    expect(decoded.requiredPorts, {'photo'});
  });

  test('rejects a bad port name or type', () {
    expect(() => build(ports: {'Topic': 'text'}), throwsArgumentError);
    expect(() => build(ports: {'topic': 'string'}), throwsArgumentError);
    expect(() => build(ports: {'topic': 'payload:'}), throwsArgumentError);
    expect(
      () => AgentCapabilities.fromJson(
        fixture('agent_capabilities')..['ports'] = {'topic': 'string'},
      ),
      throwsDecodeAt(r'$.ports.topic'),
    );
  });

  test('accepts a payload port type', () {
    expect(build(ports: {'history': 'payload:History'}).ports, hasLength(1));
  });

  test('rejects a duplicate required port', () {
    final json = fixture('agent_capabilities')
      ..['requiredPorts'] = ['topic', 'topic'];
    expect(
      () => AgentCapabilities.fromJson(json),
      throwsDecodeAt(r'$.requiredPorts'),
    );
  });

  test('rejects more than eight ports', () {
    const names = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i'];
    expect(
      () => build(ports: {for (final name in names) name: 'text'}),
      throwsArgumentError,
    );
  });

  test('rejects a contract version below one', () {
    expect(() => build(contractVersion: 0), throwsArgumentError);
    expect(
      () => AgentCapabilities.fromJson(
        fixture('agent_capabilities')..['contractVersion'] = 0,
      ),
      throwsDecodeAt(r'$.contractVersion'),
    );
  });

  test('rejects an op that does not start with the agent name', () {
    for (final op in ['pest.lookup', 'diseases.lookup']) {
      expect(() => build(op: op), throwsArgumentError, reason: op);
      expect(
        () => AgentCapabilities.fromJson(
          fixture('agent_capabilities')..['op'] = op,
        ),
        throwsDecodeAt(r'$.op'),
        reason: op,
      );
    }
    expect(() => build(agent: 'dis'), throwsArgumentError);
  });
}
