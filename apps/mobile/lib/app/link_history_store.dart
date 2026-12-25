import 'dart:convert';
import 'dart:io';

import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';

/// Keeps how often the link was lost in earlier questions.
abstract interface class LinkHistoryStore {
  /// An empty history when nothing can be read.
  Future<LinkHistory> read();
  Future<void> write(LinkHistory history);
}

/// The history as a small file in the folder [directory] gives.
class FileLinkHistoryStore implements LinkHistoryStore {
  const FileLinkHistoryStore(this.directory);

  final Future<String> Function() directory;

  Future<File> _file() async =>
      File('${await directory()}${Platform.pathSeparator}link_history.json');

  @override
  Future<LinkHistory> read() async {
    try {
      final text = await (await _file()).readAsString();
      return LinkHistory.fromJson(jsonDecode(text));
    } on IOException {
      return LinkHistory();
    } on FormatException {
      return LinkHistory();
    }
  }

  /// A history that cannot be saved is only reported: it must not fail a turn.
  @override
  Future<void> write(LinkHistory history) async {
    try {
      await (await _file()).writeAsString(jsonEncode(history.toJson()));
    } on IOException catch (error) {
      debugPrint('Link history not saved: ${error.runtimeType}');
    }
  }
}
