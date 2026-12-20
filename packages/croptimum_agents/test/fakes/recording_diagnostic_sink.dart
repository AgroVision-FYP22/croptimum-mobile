import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';

/// Keeps every entry so a test can look at what was reported.
final class RecordingDiagnosticSink implements DiagnosticSink {
  final List<DiagnosticEntry> entries = [];

  @override
  void report(DiagnosticEntry entry) => entries.add(entry);
}
