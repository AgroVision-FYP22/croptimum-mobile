import 'workflow_events.dart';

/// Where the app and its screens learn that a turn has changed.
///
/// Events are published only after the change is durable, so a listener never
/// sees something that a restart could take back.
abstract interface class WorkflowEventSource {
  /// Events of [turnId] after the position ([afterRevision], [afterSequence]),
  /// oldest first, then new events as they happen.
  ///
  /// A new revision restarts the sequence, so a position is a revision and a
  /// sequence together. Pass the last position already seen to resume without
  /// a gap or a repeat.
  Stream<WorkflowEvent> watch(
    String turnId, {
    int afterRevision = 0,
    int afterSequence = 0,
  });
}
