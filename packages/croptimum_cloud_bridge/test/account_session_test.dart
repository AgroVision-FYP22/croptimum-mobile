import 'dart:async';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import 'account_support.dart';
import 'support.dart';

/// Lets the unawaited calls run.
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeAuthServer server;
  late MemoryStore store;
  late AccountSession session;

  setUp(() {
    server = FakeAuthServer();
    store = MemoryStore('refresh-0');
    session = AccountSession(auth: server.client, store: store);
  });

  int refreshes() => server.calls.where((c) => c == 'refresh').length;

  test('signs in, keeping only the refresh token', () async {
    store.value = null;
    final states = <AccountState>[];
    session.changes.listen(states.add);

    await session.signIn(email: email, password: password);
    await settle();

    expect(session.state, AccountState.signedIn);
    expect(session.profile!.email, email);
    expect(store.value, 'refresh-1');
    expect(await session.accessToken(), 'access-1');
    expect(states, contains(AccountState.signedIn));
  });

  test('restores without using the network', () async {
    await session.restore();
    expect(session.state, AccountState.signedIn);
    expect(server.calls, isEmpty);
  });

  test('an unreadable or empty store is signed out', () async {
    store.broken = true;
    await session.restore();
    expect(session.state, AccountState.signedOut);
    expect(await session.accessToken(), isNull);
    expect(server.calls, isEmpty);
  });

  test('concurrent callers share one refresh', () async {
    final tokens = await Future.wait([
      session.accessToken(),
      session.accessToken(),
      session.refreshAfterRejection('old'),
    ]);
    expect(tokens, ['access-1', 'access-1', 'access-1']);
    expect(refreshes(), 1);
  });

  test('a token that is already replaced is not refreshed again', () async {
    await session.accessToken();
    expect(await session.refreshAfterRejection('access-0'), 'access-1');
    expect(refreshes(), 1);
    expect(await session.refreshAfterRejection('access-1'), 'access-2');
    expect(refreshes(), 2);
  });

  test('the new refresh token is saved before the token is used', () async {
    final token = await session.accessToken().then((token) {
      store.log.add('got $token');
      return token;
    });
    expect(token, 'access-1');
    expect(store.log, ['write refresh-1', 'got access-1']);
  });

  test('a token that cannot be saved is not handed out', () async {
    store.failWrites = true;
    await expectLater(session.accessToken(), throwsA(isA<AuthFailure>()));
    store.failWrites = false;
    expect(await session.accessToken(), 'access-2');
    expect(bodyJson(server.sent.last), {'refresh_token': 'refresh-1'});
  });

  for (final (name, step) in <(String, Step)>[
    ('offline', (_) => throw const SocketException('down')),
    ('a server error', (_) => reply('', status: 500)),
  ]) {
    test('$name keeps the sign-in and does not resend', () async {
      await session.restore();
      server.overrides['refresh'] = step;
      await expectLater(session.accessToken(), throwsA(isA<AuthFailure>()));
      expect(session.state, AccountState.signedIn);
      expect(store.value, 'refresh-0');
      expect(refreshes(), 1);

      server.overrides.clear();
      expect(await session.accessToken(), 'access-1');
    });
  }

  test('a refused refresh signs out', () async {
    await session.restore();
    server.overrides['refresh'] = (_) => reply('', status: 401);
    expect(await session.accessToken(), isNull);
    expect(session.state, AccountState.signedOut);
    expect(store.value, isNull);
  });

  test('sign-out clears the phone without a connection', () async {
    await session.restore();
    server.overrides['logout'] = (_) => throw const SocketException('down');
    await session.signOut();
    await settle();
    expect(store.value, isNull);
    expect(session.state, AccountState.signedOut);
    expect(await session.accessToken(), isNull);
  });

  test('sign-out beats a refresh that is still running', () async {
    await session.restore();
    final answer = Completer<HttpReply>();
    server.overrides['refresh'] = (_) => answer.future;
    final pending = session.accessToken();
    await settle();

    await session.signOut();
    answer.complete(server.tokens());

    expect(await pending, isNull);
    await settle();
    expect(store.value, isNull);
    expect(store.log, ['clear']);
    expect(session.state, AccountState.signedOut);
    // Both the old session and the one the late reply renewed are ended.
    expect(server.calls.where((c) => c == 'logout'), hasLength(2));
  });

  test('terms not accepted ask for consent, and only that ends it', () async {
    server.termsCurrent = false;
    await session.signIn(email: email, password: password);
    expect(session.state, AccountState.needsConsent);
    expect(server.calls, isNot(contains('me/consents')));

    await session.acceptConsents(allConsents);
    expect(session.state, AccountState.signedIn);
  });

  test('a task refused for consent is reported, and stays denied', () async {
    await session.restore();
    final transport = FakeTransport([
      (_) => reply({'detail': 'x', 'code': 'consent_required'}, status: 403),
    ]);
    final outcome = await CloudTaskRunner(
      transport: transport.send,
      baseAddress: Uri.parse('https://cloud.example.test'),
      tokens: session,
      codecs: const [LocationCodec()],
      implementationVersion: 'edge-1',
      onConsentRequired: session.reportConsentNeeded,
      clock: () => now,
    ).run(task());

    expect(outcome.failure!.code, TaskFailureCode.denied);
    expect(session.state, AccountState.needsConsent);
    // The profile does not show this consent, so it does not clear the state.
    await session.loadProfile();
    expect(session.state, AccountState.needsConsent);
    expect(server.calls, isNot(contains('me/consents')));
  });

  test('another 403 does not ask for consent', () async {
    var asked = false;
    await runner(
      FakeTransport([
        (_) => reply({'detail': 'x'}, status: 403),
      ]),
      onConsentRequired: () => asked = true,
    ).run(task());
    expect(asked, isFalse);
  });

  test('a task while offline fails as network, not as sign-in', () async {
    server.overrides['refresh'] = (_) => throw const SocketException('down');
    final transport = FakeTransport([]);
    final outcome = await CloudTaskRunner(
      transport: transport.send,
      baseAddress: Uri.parse('https://cloud.example.test'),
      tokens: session,
      codecs: const [LocationCodec()],
      implementationVersion: 'edge-1',
      clock: () => now,
    ).run(task());
    expect(outcome.failure!.code, TaskFailureCode.network);
    expect(transport.sent, isEmpty);
  });
}
