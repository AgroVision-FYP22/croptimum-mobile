import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';

/// What the farmer is told when an account request fails.
String accountErrorText(AuthError error) => switch (error) {
  AuthError.wrongCredentials => 'The email or password is not correct.',
  AuthError.emailInUse => 'An account with this email already exists.',
  AuthError.invalidInput =>
    'Some details were not accepted. Check them and try again.',
  AuthError.offline => 'No connection. Check your internet and try again.',
  AuthError.unavailable =>
    'The server is not available right now. Try again later.',
  AuthError.sessionOver => 'Your sign-in has ended. Sign in again.',
  AuthError.storage =>
    'The sign-in could not be saved or removed on this phone.',
};
