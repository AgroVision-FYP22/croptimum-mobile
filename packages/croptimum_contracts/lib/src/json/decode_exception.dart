/// Thrown when JSON doesn't match a contract. [path] locates the problem.
final class DecodeException implements Exception {
  /// Reports [message] about the value at [path], e.g. `$.correlation.attempt`.
  DecodeException(this.path, this.message);

  /// JSON path of the value that was rejected.
  final String path;

  /// What is wrong with it.
  final String message;

  @override
  String toString() => 'DecodeException($path): $message';
}
