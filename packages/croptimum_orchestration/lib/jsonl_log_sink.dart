/// The file-backed run log. It is a separate entry point because it needs
/// `dart:io`, which the main library avoids.
library;

export 'src/placement/log/jsonl_file_sink.dart';
