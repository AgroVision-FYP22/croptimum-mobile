import 'dart:convert';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:test/test.dart';

import 'account_support.dart';
import 'support.dart';

Matcher fails(AuthError error) =>
    throwsA(isA<AuthFailure>().having((f) => f.error, 'error', error));

void main() {
  late FakeAuthServer server;
  setUp(() => server = FakeAuthServer());

  test('login is a form with the email as username', () async {
    final tokens = await server.client.login(email: email, password: password);

    expect(tokens.accessToken, 'access-1');
    final sent = server.sent.single;
    expect(sent.uri.toString(), 'https://cloud.example.test/auth/login');
    expect(sent.headers['content-type'], 'application/x-www-form-urlencoded');
    final body = utf8.decode(sent.body);
    expect(
      body,
      'username=farmer%40example.test&password=fake+%2B%26%25%3D+pass',
    );
    expect(Uri.splitQueryString(body)['password'], password);
  });

  test('the other routes are JSON', () async {
    await server.client.register(
      firstName: 'Test',
      lastName: 'Farmer',
      email: email,
      password: password,
      consents: allConsents,
    );
    expect(bodyJson(server.sent.last), {
      'first_name': 'Test',
      'last_name': 'Farmer',
      'email': email,
      'password': password,
      'accept_terms': true,
      'confirm_age': true,
      'consent_ai_processing': true,
    });

    await server.client.refresh('refresh-0');
    expect(bodyJson(server.sent.last), {'refresh_token': 'refresh-0'});
    await server.client.logout('refresh-0');
    expect(server.sent.last.uri.path, '/auth/logout');

    final profile = await server.client.profile('access-1');
    expect(profile.name, 'Test Farmer');
    expect(server.sent.last.method, 'GET');
    expect(server.sent.last.headers['authorization'], 'Bearer access-1');

    await server.client.acceptConsents('access-1', allConsents);
    expect(server.sent.last.uri.path, '/auth/me/consents');
  });

  test('each failure has its type', () async {
    Future<void> login() =>
        server.client.login(email: email, password: password);
    for (final MapEntry(key: status, value: error) in {
      401: AuthError.wrongCredentials,
      422: AuthError.invalidInput,
      429: AuthError.unavailable,
      503: AuthError.unavailable,
    }.entries) {
      server.overrides['login'] = (_) => reply('', status: status);
      await expectLater(login(), fails(error));
    }
    server.overrides['login'] = (_) => throw const SocketException('down');
    await expectLater(login(), fails(AuthError.offline));
    server.overrides['login'] = (_) => reply({'access_token': 3});
    await expectLater(login(), fails(AuthError.unavailable));

    server.overrides['register'] = (_) => reply('', status: 409);
    await expectLater(
      server.client.register(
        firstName: 'Test',
        lastName: 'Farmer',
        email: email,
        password: password,
        consents: allConsents,
      ),
      fails(AuthError.emailInUse),
    );
    server.overrides['refresh'] = (_) => reply('', status: 401);
    await expectLater(
      server.client.refresh('refresh-0'),
      fails(AuthError.sessionOver),
    );
  });

  test('a failure holds no email, password or token', () async {
    server.overrides['login'] = (_) => throw StateError('unused');
    server.overrides['refresh'] = (_) =>
        reply({'access_token': 'secret', 'refresh_token': 7});
    try {
      await server.client.refresh('refresh-secret');
      fail('expected a failure');
    } on AuthFailure catch (failure) {
      expect('$failure', 'AuthFailure(unavailable)');
    }
  });

  test('refuses an unsafe address', () {
    expect(
      () => AuthClient(
        transport: server.send,
        baseAddress: Uri.parse('http://cloud.example.test'),
      ),
      throwsArgumentError,
    );
    expect(parseBackendAddress('not an address'), isNull);
    expect(parseBackendAddress('http://[bad'), isNull);
    expect(parseBackendAddress('https://cloud.example.test'), isNotNull);
  });
}
