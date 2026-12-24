/// A result with text that must reach the farmer exactly as it is, such as a
/// product and its dose.
///
/// A language model never rewords an answer that holds any, and the Judge
/// refuses one in which a line is changed or missing.
abstract interface class VerbatimPayload {
  /// The lines, or none when the result has no such text.
  List<String> get verbatimLines;
}
