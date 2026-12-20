import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';
import '../fakes/fake_worker.dart';

const _bothSites = {ExecutionSite.local, ExecutionSite.cloud};
const _localOnly = {ExecutionSite.local};

FakeWorker _worker(
  String implId, {
  String op = 'disease.lookup',
  ExecutionSite site = ExecutionSite.local,
  ExecutionLane lane = ExecutionLane.deterministic,
  int contractVersion = 1,
  Map<String, String> ports = const {'topic': 'text', 'crop': 'text'},
  Set<String> requiredPorts = const {'topic'},
  String payloadType = 'Guidance',
  List<String> requiredModels = const [],
}) => FakeWorker(
  AgentCapabilities(
    agent: op.split('.').first,
    op: op,
    implId: implId,
    implementationVersion: '1.0.0',
    site: site,
    lane: lane,
    contractVersion: contractVersion,
    ports: ports,
    requiredPorts: requiredPorts,
    payloadType: payloadType,
    requiredModels: requiredModels,
    supportsCancel: true,
  ),
);

List<String> _ids(List<RegisteredImplementation> entries) => [
  for (final entry in entries) entry.capabilities.implId,
];

Matcher _refusedWith(RegistryErrorCode code) =>
    throwsA(isA<RegistryException>().having((e) => e.code, 'code', code));

/// Everything the registry shows, as plain values for comparison.
Object _view(AgentRegistry registry) => {
  'generation': registry.generation,
  'catalog': [
    for (final s in registry.operationCatalog())
      '${s.op} ${s.ports} ${s.requiredPorts} ${s.payloadType}',
  ],
  'disease.lookup': _ids(registry.candidates('disease.lookup')),
};

void main() {
  late FakeClock clock;
  late AgentRegistry registry;

  setUp(() {
    clock = FakeClock();
    registry = AgentRegistry(clock: clock);
  });

  group('register and match', () {
    test('matches a registered local implementation that starts ready', () {
      final worker = _worker('a');
      registry.register(worker);

      final entry = registry
          .match('disease.lookup', allowedSites: _localOnly)
          .single;
      expect(entry.worker, same(worker));
      expect(entry.capabilities, same(worker.capabilities));
      expect(entry.availability.implId, 'a');
      expect(entry.availability.ready, isTrue);
      expect(entry.availability.reason, isNull);
      expect(entry.availability.generation, 0);
      expect(entry.availability.observedAt, clock.nowUtc());
    });

    test('keeps the reason of an implementation that starts not ready', () {
      registry.register(
        _worker('a'),
        initiallyReady: false,
        reason: 'pack_missing',
      );

      expect(
        registry.match('disease.lookup', allowedSites: _localOnly),
        isEmpty,
      );
      final availability = registry.implementation('a').availability;
      expect(availability.ready, isFalse);
      expect(availability.reason, 'pack_missing');
    });

    test('returns only the allowed sites, local before cloud', () {
      registry
        ..register(_worker('a-cloud', site: ExecutionSite.cloud))
        ..register(_worker('z-local'));

      List<String> matched(Set<ExecutionSite> sites) =>
          _ids(registry.match('disease.lookup', allowedSites: sites));

      expect(matched(_localOnly), ['z-local']);
      expect(matched({ExecutionSite.cloud}), ['a-cloud']);
      expect(matched(_bothSites), ['z-local', 'a-cloud']);
    });

    test('matches nothing when no site is allowed', () {
      registry
        ..register(_worker('a'))
        ..register(_worker('b', site: ExecutionSite.cloud));

      expect(registry.match('disease.lookup', allowedSites: {}), isEmpty);
    });

    test('orders one site by implId, whatever the registration order', () {
      registry
        ..register(_worker('b'))
        ..register(_worker('a'));

      expect(_ids(registry.match('disease.lookup', allowedSites: _localOnly)), [
        'a',
        'b',
      ]);
      expect(_ids(registry.candidates('disease.lookup')), ['a', 'b']);
    });

    test('returns empty lists for an unknown operation', () {
      registry.register(_worker('a'));

      expect(registry.match('soil.profile', allowedSites: _bothSites), isEmpty);
      expect(registry.candidates('soil.profile'), isEmpty);
    });

    test('returns lists that cannot be modified', () {
      registry.register(_worker('a'));

      expect(
        () =>
            registry.match('disease.lookup', allowedSites: _localOnly).clear(),
        throwsUnsupportedError,
      );
      expect(
        () => registry.candidates('disease.lookup').clear(),
        throwsUnsupportedError,
      );
      expect(() => registry.operationCatalog().clear(), throwsUnsupportedError);
    });

    test('looks an implementation up by implId', () {
      final worker = _worker('a');
      registry.register(worker);

      expect(registry.implementation('a').worker, same(worker));
    });

    test('rejects looking up an unknown implId', () {
      expect(
        () => registry.implementation('missing'),
        _refusedWith(RegistryErrorCode.unknownImpl),
      );
    });
  });

  group('rejections', () {
    setUp(() => registry.register(_worker('a')));

    void expectRefused(
      FakeWorker worker,
      RegistryErrorCode code, {
      bool initiallyReady = true,
    }) {
      final before = _view(registry);
      expect(
        () => registry.register(worker, initiallyReady: initiallyReady),
        _refusedWith(code),
      );
      expect(_view(registry), before);
    }

    test('rejects a duplicate implementation id', () {
      expectRefused(_worker('a'), RegistryErrorCode.duplicateImpl);
    });

    test('rejects a duplicate implementation id on another operation', () {
      expectRefused(
        _worker('a', op: 'pest.lookup'),
        RegistryErrorCode.duplicateImpl,
      );
    });

    test('rejects a second implementation with other port names', () {
      expectRefused(
        _worker('b', ports: {'topic': 'text', 'history': 'text'}),
        RegistryErrorCode.signatureMismatch,
      );
    });

    test('rejects a second implementation with fewer ports', () {
      expectRefused(
        _worker('b', ports: {'topic': 'text'}),
        RegistryErrorCode.signatureMismatch,
      );
    });

    test('rejects a second implementation with another port type', () {
      expectRefused(
        _worker('b', ports: {'topic': 'artifact', 'crop': 'text'}),
        RegistryErrorCode.signatureMismatch,
      );
    });

    test('rejects a second implementation with other required ports', () {
      expectRefused(
        _worker('b', requiredPorts: {'topic', 'crop'}),
        RegistryErrorCode.signatureMismatch,
      );
      expectRefused(
        _worker('c', requiredPorts: {'crop'}),
        RegistryErrorCode.signatureMismatch,
      );
    });

    test('rejects a second implementation with another payload type', () {
      expectRefused(
        _worker('b', payloadType: 'Disease'),
        RegistryErrorCode.signatureMismatch,
      );
    });

    test('accepts the same signature with another site, lane and models', () {
      registry.register(
        _worker(
          'b',
          site: ExecutionSite.cloud,
          lane: ExecutionLane.cloud,
          ports: {'crop': 'text', 'topic': 'text'},
          requiredModels: ['remote-model'],
        ),
      );

      expect(_ids(registry.candidates('disease.lookup')), ['a', 'b']);
    });

    test('rejects an unsupported contract version', () {
      expectRefused(
        _worker('b', contractVersion: 2),
        RegistryErrorCode.invalidCapabilities,
      );
    });

    test('rejects a required port that is not declared', () {
      expectRefused(
        _worker('b', op: 'pest.lookup', requiredPorts: {'photo'}),
        RegistryErrorCode.invalidCapabilities,
      );
    });

    test('rejects an empty reason without registering', () {
      final before = _view(registry);

      expect(
        () => registry.register(_worker('b', op: 'pest.lookup'), reason: ''),
        throwsArgumentError,
      );
      expect(_view(registry), before);
      // The refused worker's signature must not linger either.
      registry.register(_worker('b', op: 'pest.lookup', payloadType: 'Other'));
    });

    test('rejects registration after sealing', () {
      registry.seal();

      expectRefused(_worker('b'), RegistryErrorCode.sealed);
    });

    test('refuses a duplicate implId after sealing as sealed', () {
      registry.seal();

      expectRefused(_worker('a'), RegistryErrorCode.sealed);
    });

    test('refuses for the first reason that applies', () {
      // An unsupported version, a taken implId and another payload type.
      final everyFault = _worker(
        'a',
        contractVersion: 2,
        payloadType: 'Disease',
      );

      expectRefused(everyFault, RegistryErrorCode.invalidCapabilities);
      expectRefused(
        _worker('a', payloadType: 'Disease'),
        RegistryErrorCode.duplicateImpl,
      );
      expectRefused(
        _worker('b', payloadType: 'Disease'),
        RegistryErrorCode.signatureMismatch,
      );

      registry.seal();

      expectRefused(everyFault, RegistryErrorCode.sealed);
    });
  });

  group('availability', () {
    setUp(() => registry.register(_worker('a')));

    test('drops a not-ready implementation from match, not candidates', () {
      registry.setAvailability('a', ready: false, reason: 'model_missing');

      expect(
        registry.match('disease.lookup', allowedSites: _localOnly),
        isEmpty,
      );
      final entry = registry.candidates('disease.lookup').single;
      expect(entry.availability.ready, isFalse);
      expect(entry.availability.reason, 'model_missing');

      registry.setAvailability('a', ready: true);

      expect(_ids(registry.match('disease.lookup', allowedSites: _localOnly)), [
        'a',
      ]);
      expect(registry.implementation('a').availability.reason, isNull);
    });

    test('raises the generation only when ready or reason changes', () {
      expect(registry.generation, 0);

      registry.setAvailability('a', ready: true);
      expect(registry.generation, 0);

      registry.setAvailability('a', ready: false, reason: 'model_missing');
      expect(registry.generation, 1);

      registry.setAvailability('a', ready: false, reason: 'model_missing');
      expect(registry.generation, 1);

      registry.setAvailability('a', ready: false, reason: 'pack_missing');
      expect(registry.generation, 2);

      registry.setAvailability('a', ready: true);
      expect(registry.generation, 3);
    });

    test('stamps each entry with the generation of its own last change', () {
      registry
        ..register(_worker('b'))
        ..setAvailability('a', ready: false)
        ..setAvailability('b', ready: false);

      expect(registry.implementation('a').availability.generation, 1);
      expect(registry.implementation('b').availability.generation, 2);
    });

    test('stamps a late registration with the current generation', () {
      registry
        ..setAvailability('a', ready: false)
        ..register(_worker('b'));

      expect(registry.implementation('b').availability.generation, 1);
      expect(registry.generation, 1);
    });

    test('moves observedAt only when something changes', () {
      final registered = clock.nowUtc();
      clock.advance(const Duration(seconds: 5));

      registry.setAvailability('a', ready: true);
      expect(registry.implementation('a').availability.observedAt, registered);

      registry.setAvailability('a', ready: false);
      expect(
        registry.implementation('a').availability.observedAt,
        clock.nowUtc(),
      );
    });

    test('leaves an entry that was already returned unchanged', () {
      final earlier = registry.candidates('disease.lookup').single;

      registry.setAvailability('a', ready: false);

      expect(earlier.availability.ready, isTrue);
    });

    test('still changes after sealing', () {
      registry
        ..seal()
        ..setAvailability('a', ready: false);

      expect(registry.implementation('a').availability.ready, isFalse);
    });

    test('rejects an empty reason and changes nothing', () {
      final before = registry.implementation('a');

      expect(
        () => registry.setAvailability('a', ready: false, reason: ''),
        throwsArgumentError,
      );
      expect(registry.generation, 0);
      expect(registry.implementation('a'), same(before));
    });

    test('rejects an unknown implId', () {
      expect(
        () => registry.setAvailability('missing', ready: false),
        _refusedWith(RegistryErrorCode.unknownImpl),
      );
      expect(registry.generation, 0);
    });
  });

  group('catalog and determinism', () {
    List<FakeWorker> workers() => [
      _worker('lookup-local'),
      _worker('lookup-cloud', site: ExecutionSite.cloud),
      _worker('lookup-alternative'),
      _worker(
        'identify-local',
        op: 'disease.identify',
        ports: {'photo': 'artifact', 'crop': 'text'},
        requiredPorts: {'photo', 'crop'},
        payloadType: 'Disease',
      ),
      _worker(
        'identify-reversed',
        op: 'disease.identify',
        ports: {'crop': 'text', 'photo': 'artifact'},
        requiredPorts: {'crop', 'photo'},
        payloadType: 'Disease',
      ),
    ];

    test('lists each operation once, sorted, with its signature', () {
      workers().forEach(registry.register);

      final catalog = registry.operationCatalog();

      expect(
        [for (final s in catalog) s.op],
        ['disease.identify', 'disease.lookup'],
      );
      expect(catalog.first.ports, {'photo': 'artifact', 'crop': 'text'});
      expect(catalog.first.requiredPorts, {'photo', 'crop'});
      expect(catalog.first.payloadType, 'Disease');
      expect(() => catalog.first.ports.clear(), throwsUnsupportedError);
      expect(() => catalog.first.requiredPorts.clear(), throwsUnsupportedError);
    });

    test('keeps an operation with no ready implementation', () {
      registry.register(_worker('a'), initiallyReady: false);

      expect(registry.operationCatalog().single.op, 'disease.lookup');
    });

    test('gives the same order and catalog for any registration order', () {
      Object viewOf(Iterable<FakeWorker> order) {
        final built = AgentRegistry(clock: clock);
        order.forEach(built.register);
        return [
          _view(built),
          _ids(built.match('disease.lookup', allowedSites: _bothSites)),
        ];
      }

      final expected = viewOf(workers());
      final all = workers();

      expect(viewOf(all.reversed), expected);
      expect(viewOf([...all.skip(2), ...all.take(2)]), expected);
      expect(viewOf([all[1], all[4], all[3], all[0], all[2]]), expected);

      // Ports are listed by name, whichever worker registered first.
      for (final order in [workers(), workers().reversed]) {
        final built = AgentRegistry(clock: clock);
        order.forEach(built.register);
        final identify = built.operationCatalog().first;
        expect(identify.ports.keys, orderedEquals(['crop', 'photo']));
        expect(identify.requiredPorts, orderedEquals(['crop', 'photo']));
      }
    });
  });
}
