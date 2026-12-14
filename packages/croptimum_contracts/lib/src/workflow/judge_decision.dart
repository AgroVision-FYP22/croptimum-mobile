/// The Judge reports a decision for the workflow executor to act on.
enum JudgeDecision {
  /// The draft may be delivered.
  pass,

  /// The draft needs another attempt.
  revise,

  /// No supported answer can be given.
  abstain,
}
