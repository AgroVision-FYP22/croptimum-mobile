/// Where the bridge gets the bearer token from.
///
/// Signing in and keeping tokens belong to the implementation; the bridge only
/// asks for the current one and says when the server refused it.
abstract interface class AccessTokenSource {
  /// The token to send, or null when nobody is signed in.
  Future<String?> accessToken();

  /// A new token after the server refused [rejectedToken], or null when the
  /// farmer has to sign in again. [rejectedToken] lets concurrent tasks share
  /// one refresh.
  Future<String?> refreshAfterRejection(String rejectedToken);
}
