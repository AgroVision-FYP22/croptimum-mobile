import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fake_registration.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  group('a registration is checked when it is built', () {
    test('a valid one is accepted', () {
      final r = fakeRegistration(['a.one', 'a.two']);

      expect(r.specs.map((s) => s.id.value), ['a.one', 'a.two']);
      expect(() => r.specs.clear(), throwsUnsupportedError);
    });

    test('it needs at least one operation', () {
      expect(
        () => AgentRegistration(
          specs: const [],
          descriptors: const [],
          estimate: estimateOf,
          runner: NoopRunner(),
          roster: rosterFor('X', ['x']),
        ),
        throwsArgumentError,
      );
    });

    test('a descriptor must be for a declared operation', () {
      expect(
        () => fakeRegistration(
          ['a.one'],
          descriptors: [descriptorOf('a.one'), descriptorOf('b.other')],
        ),
        throwsArgumentError,
      );
    });

    test('every operation needs a descriptor, or it could never be placed', () {
      expect(
        () => fakeRegistration(
          ['a.one', 'a.two'],
          descriptors: [descriptorOf('a.one')],
        ),
        throwsArgumentError,
      );
    });

    test('an operation cannot be listed twice', () {
      expect(
        () => AgentRegistration(
          specs: [specOf('a.one'), specOf('a.one')],
          descriptors: [descriptorOf('a.one')],
          estimate: estimateOf,
          runner: NoopRunner(),
          roster: rosterFor('X', ['x']),
        ),
        throwsArgumentError,
      );
    });

    test('the roster needs all three languages, each complete', () {
      for (final broken in [
        {
          'en': roster('X', ['x']),
          'si': roster('X', ['x']),
        },
        {
          ...rosterFor('X', ['x']),
          'ta': roster('X', []),
        },
        {
          ...rosterFor('X', ['x']),
          'si': roster(' ', ['x']),
        },
        {
          ...rosterFor('X', ['x']),
          'en': roster('X', ['x', ' ']),
        },
      ]) {
        expect(
          () => fakeRegistration(['a.one'], roster: broken),
          throwsArgumentError,
        );
      }
    });
  });

  group('the helpers combine registrations', () {
    final first = fakeRegistration(
      ['a.one', 'a.two'],
      name: 'A',
      keywords: ['alpha'],
    );
    final second = fakeRegistration(
      ['b.one'],
      name: 'B',
      keywords: ['beta', 'bravo'],
    );

    test('catalogFrom lists every operation for the turn', () {
      final catalog = catalogFrom(
        [first, second],
        turnId: 'turn-1',
        revision: 2,
        mode: ExecutionMode.mobile,
        policyVersion: 'p1',
      );

      expect(catalog.operations.map((o) => o.id.value), [
        'a.one',
        'a.two',
        'b.one',
      ]);
      expect(catalog.turnId, 'turn-1');
      expect(catalog.revision, 2);
      expect(catalog.operation(const OperationId('b.one')), isNotNull);
    });

    test('two agents cannot declare the same operation', () {
      expect(
        () => catalogFrom(
          [
            first,
            fakeRegistration(['a.one'], name: 'C'),
          ],
          turnId: 't',
          revision: 1,
          mode: ExecutionMode.mobile,
          policyVersion: 'p',
        ),
        throwsArgumentError,
      );
    });

    test('descriptors and estimates cover every implementation', () {
      expect(descriptorsFrom([first, second]), hasLength(3));
      final estimates = estimatesFrom([first, second], now);

      expect(estimates.keys, ['a.one.local', 'a.two.local', 'b.one.local']);
      expect(estimates.values.every((e) => e.observedAt == now), isTrue);
    });

    test('an estimate for the wrong implementation is a programming error', () {
      final wrong = fakeRegistration([
        'a.one',
      ], estimate: (id, at) => estimateOf('somebody.else', at));

      expect(() => estimatesFrom([wrong], now), throwsStateError);
    });

    test('codecs, renderers and views are gathered in order', () {
      expect(codecsFrom([first, second]), isEmpty);
      expect(renderersFrom([first, second]), isEmpty);
      expect(payloadViewsFrom([first, second]), isEmpty);
    });
  });

  group('keywordFallback', () {
    final first = fakeRegistration(
      ['a.one', 'a.two'],
      name: 'A',
      keywords: ['alpha'],
    );
    final second = fakeRegistration(
      ['b.one'],
      name: 'B',
      keywords: ['beta', 'bravo'],
    );
    final both = [first, second];

    test('finds the operations of the agents the question mentions', () {
      expect(
        keywordFallback(
          both,
          'Tell me about BRAVO today',
          'en',
        ).map((o) => o.value),
        ['b.one'],
      );
      expect(
        keywordFallback(both, 'alpha and beta', 'en').map((o) => o.value),
        ['a.one', 'a.two', 'b.one'],
      );
    });

    test('uses the question language and English together', () {
      // "A-si-word" is the Sinhala keyword of agent A, and "beta" an English one.
      expect(
        keywordFallback(both, 'a-si-word and beta', 'si').map((o) => o.value),
        ['a.one', 'a.two', 'b.one'],
      );
      expect(
        keywordFallback(both, 'a-si-word', 'en'),
        isEmpty,
        reason: 'a Sinhala keyword does not count in an English question',
      );
    });

    test('returns nothing when no keyword appears', () {
      expect(keywordFallback(both, 'what is the capital', 'en'), isEmpty);
      expect(keywordFallback(both, '', 'en'), isEmpty);
    });

    test('is the same every time', () {
      expect(
        keywordFallback(both, 'alpha beta', 'en'),
        keywordFallback(both, 'alpha beta', 'en'),
      );
    });
  });
}
