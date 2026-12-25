import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'base_address.dart';
import 'http_transport.dart';

/// Why an account request failed.
enum AuthError {
  wrongCredentials,
  emailInUse,
  invalidInput,

  /// The server could not be reached.
  offline,

  /// The server answered, but not with a usable reply.
  unavailable,

  /// The server no longer accepts this sign-in.
  sessionOver,

  /// The sign-in could not be saved on, or removed from, the phone.
  storage,
}

/// A typed account failure. It carries no email, password or token, and no
/// server text, so it is safe to log.
class AuthFailure implements Exception {
  const AuthFailure(this.error);

  final AuthError error;

  @override
  String toString() => 'AuthFailure(${error.name})';
}

typedef AuthTokens = ({String accessToken, String refreshToken});

/// The parts of the farmer's profile the app shows.
class AccountProfile {
  const AccountProfile({
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.termsCurrent,
    this.displayName,
  });

  final String firstName;
  final String lastName;
  final String? displayName;
  final String email;

  /// False until the terms now in force are accepted.
  final bool termsCurrent;

  String get name => displayName ?? '$firstName $lastName';
}

/// The three statements the server requires, each made by the farmer. They
/// are never filled in by the app.
class Consents {
  const Consents({
    required this.acceptTerms,
    required this.confirmAge,
    required this.aiProcessing,
  });

  final bool acceptTerms;
  final bool confirmAge;
  final bool aiProcessing;

  Map<String, Object?> toJson() => {
    'accept_terms': acceptTerms,
    'confirm_age': confirmAge,
    'consent_ai_processing': aiProcessing,
  };
}

/// The backend's `/auth` routes.
class AuthClient {
  /// Throws [ArgumentError] unless [baseAddress] is safe, as
  /// [parseBackendAddress] defines it.
  AuthClient({
    required this._transport,
    required Uri baseAddress,
    this.timeout = const Duration(seconds: 15),
  }) : _base = baseAddress {
    backendEndpoint(_base, const []);
  }

  final Duration timeout;
  final HttpSend _transport;
  final Uri _base;

  /// The login route is an OAuth2 form, with the email as `username`.
  Future<AuthTokens> login({
    required String email,
    required String password,
  }) async {
    final reply = await _send(
      'POST',
      const ['auth', 'login'],
      contentType: 'application/x-www-form-urlencoded',
      body:
          'username=${Uri.encodeQueryComponent(email)}'
          '&password=${Uri.encodeQueryComponent(password)}',
    );
    return _tokens(_expect(reply, on401: AuthError.wrongCredentials));
  }

  /// Creates a farmer account. The app offers no other role.
  Future<void> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required Consents consents,
    String? phone,
  }) async {
    final reply = await _sendJson(
      const ['auth', 'register'],
      {
        'first_name': firstName,
        'last_name': lastName,
        'email': email,
        'password': password,
        'phone': ?phone,
        ...consents.toJson(),
      },
    );
    _expect(reply, status: 201, on409: AuthError.emailInUse);
  }

  /// Exchanges [refreshToken], which stops working, for a new pair.
  Future<AuthTokens> refresh(String refreshToken) async {
    final reply = await _sendJson(
      const ['auth', 'refresh'],
      {'refresh_token': refreshToken},
    );
    return _tokens(_expect(reply, on401: AuthError.sessionOver));
  }

  Future<void> logout(String refreshToken) async {
    final reply = await _sendJson(
      const ['auth', 'logout'],
      {'refresh_token': refreshToken},
    );
    _expect(reply, status: 204);
  }

  Future<AccountProfile> profile(String accessToken) async {
    final reply = await _send('GET', const [
      'auth',
      'me',
    ], accessToken: accessToken);
    return _profile(_expect(reply, on401: AuthError.sessionOver));
  }

  Future<AccountProfile> acceptConsents(
    String accessToken,
    Consents consents,
  ) async {
    final reply = await _sendJson(
      const ['auth', 'me', 'consents'],
      consents.toJson(),
      accessToken: accessToken,
    );
    return _profile(_expect(reply, on401: AuthError.sessionOver));
  }

  Future<HttpReply> _sendJson(
    List<String> path,
    Map<String, Object?> body, {
    String? accessToken,
  }) => _send(
    'POST',
    path,
    contentType: 'application/json',
    body: jsonEncode(body),
    accessToken: accessToken,
  );

  Future<HttpReply> _send(
    String method,
    List<String> path, {
    String? contentType,
    String body = '',
    String? accessToken,
  }) async {
    try {
      return await _transport(
        method,
        backendEndpoint(_base, path),
        headers: {
          'accept': 'application/json',
          'content-type': ?contentType,
          if (accessToken != null) 'authorization': 'Bearer $accessToken',
        },
        body: utf8.encode(body),
        timeout: timeout,
      ).timeout(timeout);
    } on TimeoutException {
      throw const AuthFailure(AuthError.offline);
    } on IOException {
      throw const AuthFailure(AuthError.offline);
    } on Exception {
      throw const AuthFailure(AuthError.unavailable);
    }
  }

  /// [reply] when it has [status]; otherwise the failure it stands for.
  static HttpReply _expect(
    HttpReply reply, {
    int status = 200,
    AuthError? on401,
    AuthError? on409,
  }) {
    if (reply.statusCode == status) return reply;
    throw AuthFailure(switch (reply.statusCode) {
      401 => on401 ?? AuthError.unavailable,
      409 => on409 ?? AuthError.unavailable,
      400 || 422 => AuthError.invalidInput,
      _ => AuthError.unavailable,
    });
  }

  static Map<String, Object?> _json(HttpReply reply) =>
      jsonDecode(utf8.decode(reply.body)) as Map<String, Object?>;

  static AuthTokens _tokens(HttpReply reply) {
    try {
      final json = _json(reply);
      final access = json['access_token'] as String;
      final refresh = json['refresh_token'] as String;
      if (access.isEmpty || refresh.isEmpty) throw const FormatException();
      return (accessToken: access, refreshToken: refresh);
    } catch (_) {
      // A wrong shape arrives as a cast Error, which could quote the value.
      throw const AuthFailure(AuthError.unavailable);
    }
  }

  static AccountProfile _profile(HttpReply reply) {
    try {
      final json = _json(reply);
      return AccountProfile(
        firstName: json['first_name'] as String,
        lastName: json['last_name'] as String,
        displayName: json['display_name'] as String?,
        email: json['email'] as String,
        termsCurrent: json['terms_current'] as bool,
      );
    } catch (_) {
      throw const AuthFailure(AuthError.unavailable);
    }
  }
}
