/// How work is coordinated for a turn.
enum ExecutionMode {
  /// The phone coordinates and runs the turn on the device.
  mobile,

  /// The backend owns the turn.
  cloud,

  /// The phone coordinates and may delegate tasks.
  hybrid,
}
