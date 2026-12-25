import 'dart:async';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';

import 'support.dart';

const email = 'farmer@example.test';
const password = 'fake +&%= pass';

class MemoryStore implements TokenStore {
  MemoryStore([this.value]);

  String? value;
  bool broken = false;
  bool failWrites = false;
  final List<String> log = [];

  @override
  Future<String?> read() async {
    if (broken) throw StateError('unreadable');
    return value;
  }

  @override
  Future<void> write(String refreshToken) async {
    if (failWrites) throw StateError('full');
    log.add('write $refreshToken');
    value = refreshToken;
  }

  @override
  Future<void> clear() async {
    log.add('clear');
    value = null;
  }
}

/// Answers each `/auth` route, and records what was asked.
class FakeAuthServer {
  final List<String> calls = [];
  final List<Sent> sent = [];

  /// How many refreshes have been answered; tokens are numbered by it.
  int issued = 0;

  /// Replaces the usual answer of a route.
  final Map<String, Step> overrides = {};

  bool termsCurrent = true;

  Map<String, Object?> get profile => {
    'first_name': 'Test',
    'last_name': 'Farmer',
    'display_name': null,
    'email': email,
    'terms_current': termsCurrent,
  };

  Future<HttpReply> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    Future<void>? cancel,
  }) async {
    final request = (
      method: method,
      uri: uri,
      headers: headers,
      body: body,
      timeout: timeout,
    );
    sent.add(request);
    final route = uri.path.replaceFirst('/auth/', '');
    calls.add(route);
    final override = overrides[route];
    if (override != null) return override(request);
    return switch (route) {
      'login' => tokens(),
      'refresh' => tokens(),
      'register' => reply(profile, status: 201),
      'logout' => reply('', status: 204),
      'me' => reply(profile),
      'me/consents' => _accept(),
      _ => reply('', status: 404),
    };
  }

  HttpReply tokens() {
    issued++;
    return reply({
      'access_token': 'access-$issued',
      'refresh_token': 'refresh-$issued',
      'token_type': 'bearer',
    });
  }

  HttpReply _accept() {
    termsCurrent = true;
    return reply(profile);
  }

  AuthClient get client => AuthClient(
    transport: send,
    baseAddress: Uri.parse('https://cloud.example.test'),
  );
}

const allConsents = Consents(
  acceptTerms: true,
  confirmAge: true,
  aiProcessing: true,
);
