import 'dart:async';

import 'access_token_source.dart';
import 'auth_client.dart';

/// Keeps one refresh token on the phone, in storage the app chooses. It should
/// be encrypted and left out of backups.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String refreshToken);
  Future<void> clear();
}

enum AccountState {
  signedOut,
  signedIn,

  /// Signed in, but the server wants the consents before it will help.
  needsConsent,
}

/// The farmer's sign-in on this phone.
///
/// Only the refresh token is stored; the access token lives in memory. The
/// server replaces the refresh token at every use, so there is never more than
/// one refresh at a time and the new token is saved before it is relied on.
class AccountSession implements AccessTokenSource {
  AccountSession({required this._auth, required this._store});

  final AuthClient _auth;
  final TokenStore _store;
  final _changes = StreamController<AccountState>.broadcast();

  AccountState _state = AccountState.signedOut;
  AccountProfile? _profile;
  String? _access;
  Future<String?>? _refreshing;

  /// A refresh token the phone failed to save, newer than the stored one.
  String? _unsaved;

  /// Changes at every sign-in and sign-out, so that work begun before one
  /// cannot undo it.
  int _generation = 0;
  bool _signedOutHere = false;

  /// Store writes and clears, one after the other.
  Future<void> _storing = Future.value();

  AccountState get state => _state;

  /// Null until loaded.
  AccountProfile? get profile => _profile;

  /// The state, sent whenever it or the profile changes.
  Stream<AccountState> get changes => _changes.stream;

  /// Picks up a sign-in saved earlier. It uses no network.
  Future<void> restore() async {
    final generation = _generation;
    final stored = await _read();
    if (generation != _generation || stored == null) return;
    if (_state == AccountState.signedOut) _set(AccountState.signedIn);
  }

  /// Throws [AuthFailure].
  Future<void> signIn({required String email, required String password}) async {
    final started = _generation;
    final tokens = await _auth.login(email: email, password: password);
    if (started != _generation) return;
    final generation = ++_generation;
    _refreshing = null;
    _unsaved = null;
    _signedOutHere = false;
    try {
      await _save(tokens.refreshToken, generation);
    } on AuthFailure {
      _discard(tokens.refreshToken);
      rethrow;
    }
    if (generation != _generation) return;
    _access = tokens.accessToken;
    _profile = null;
    _set(AccountState.signedIn);
    try {
      await loadProfile();
    } on AuthFailure {
      // Signed in all the same; the profile is loaded again when shown.
    }
  }

  /// Creates the account; [signIn] is a separate step. Throws [AuthFailure].
  Future<void> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required Consents consents,
    String? phone,
  }) => _auth.register(
    firstName: firstName,
    lastName: lastName,
    email: email,
    password: password,
    consents: consents,
    phone: phone,
  );

  /// Signs this phone out, with or without a connection. Telling the server is
  /// best effort and is not awaited.
  Future<void> signOut() async {
    _generation++;
    _signedOutHere = true;
    _access = null;
    _refreshing = null;
    _profile = null;
    final unsaved = _unsaved;
    _unsaved = null;
    _set(AccountState.signedOut);
    String? stored;
    await _queued(() async {
      stored = await _read();
      try {
        await _store.clear();
      } catch (_) {
        throw const AuthFailure(AuthError.storage);
      } finally {
        final token = unsaved ?? stored;
        if (token != null) _discard(token);
      }
    });
  }

  /// Loads the profile, which also says whether the terms are accepted.
  /// Throws [AuthFailure].
  Future<void> loadProfile() async {
    final generation = _generation;
    final profile = await _authorized(_auth.profile);
    if (generation != _generation) return;
    _profile = profile;
    // A consent the server asked for is not visible in the profile, so only
    // accepting it ends needsConsent.
    _set(profile.termsCurrent ? _state : AccountState.needsConsent);
  }

  /// Call only for consents the farmer has just given. Throws [AuthFailure].
  Future<void> acceptConsents(Consents consents) async {
    final generation = _generation;
    final profile = await _authorized(
      (token) => _auth.acceptConsents(token, consents),
    );
    if (generation != _generation) return;
    _profile = profile;
    _set(AccountState.signedIn);
  }

  /// The server refused a request for want of consent.
  void reportConsentNeeded() {
    if (_state == AccountState.signedIn) _set(AccountState.needsConsent);
  }

  /// Null when nobody is signed in. Throws [AuthFailure] when there is a
  /// sign-in but no token can be had now, such as when offline.
  @override
  Future<String?> accessToken() async {
    if (_signedOutHere) return null;
    return _access ?? await _refresh();
  }

  @override
  Future<String?> refreshAfterRejection(String rejectedToken) async {
    if (_signedOutHere) return null;
    if (_access != null && _access != rejectedToken) return _access;
    _access = null;
    return _refresh();
  }

  Future<String?> _refresh() {
    final running = _refreshing;
    if (running != null) return running;
    late final Future<String?> started;
    started = _exchange().whenComplete(() {
      if (identical(_refreshing, started)) _refreshing = null;
    });
    return _refreshing = started;
  }

  Future<String?> _exchange() async {
    final generation = _generation;
    final current = _unsaved ?? await _read();
    if (generation != _generation) return null;
    if (current == null) {
      _set(AccountState.signedOut);
      return null;
    }
    final AuthTokens tokens;
    try {
      tokens = await _auth.refresh(current);
    } on AuthFailure catch (failure) {
      if (generation != _generation) return null;
      // Only the server saying so ends the sign-in. Anything else, the stored
      // token is kept and tried again at the next need.
      if (failure.error != AuthError.sessionOver) rethrow;
      await signOut();
      return null;
    }
    if (generation != _generation) {
      // Signed out while waiting: end the session the server just renewed.
      _discard(tokens.refreshToken);
      return null;
    }
    try {
      await _save(tokens.refreshToken, generation);
    } on AuthFailure {
      _unsaved = tokens.refreshToken;
      rethrow;
    }
    if (generation != _generation) return null;
    _unsaved = null;
    _access = tokens.accessToken;
    if (_state == AccountState.signedOut) _set(AccountState.signedIn);
    return _access;
  }

  /// Runs [call] with a token, once more with a new one if it is refused.
  Future<T> _authorized<T>(Future<T> Function(String token) call) async {
    const over = AuthFailure(AuthError.sessionOver);
    final token = await accessToken();
    if (token == null) throw over;
    try {
      return await call(token);
    } on AuthFailure catch (failure) {
      if (failure.error != AuthError.sessionOver) rethrow;
      final renewed = await refreshAfterRejection(token);
      if (renewed == null) rethrow;
      return call(renewed);
    }
  }

  /// An unreadable store is the same as an empty one.
  Future<String?> _read() async {
    try {
      final token = await _store.read();
      return token == null || token.isEmpty ? null : token;
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(String token, int generation) => _queued(() async {
    if (generation != _generation) return;
    try {
      await _store.write(token);
    } catch (_) {
      throw const AuthFailure(AuthError.storage);
    }
  });

  Future<void> _queued(Future<void> Function() action) {
    final result = _storing.then((_) => action());
    _storing = result.catchError((Object _) {});
    return result;
  }

  void _discard(String refreshToken) {
    unawaited(_auth.logout(refreshToken).catchError((Object _) {}));
  }

  void _set(AccountState state) {
    _state = state;
    _changes.add(state);
  }
}
