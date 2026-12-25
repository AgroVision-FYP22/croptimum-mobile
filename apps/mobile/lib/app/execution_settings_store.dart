import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';

/// Keeps what the farmer has chosen about the cloud.
abstract interface class ExecutionSettingsStore {
  /// The defaults, which keep everything on the phone, when nothing can be read.
  Future<UserExecutionSettings> read();
  Future<void> write(UserExecutionSettings settings);
}

/// The settings as a small file in the folder [directory] gives.
class FileExecutionSettingsStore implements ExecutionSettingsStore {
  const FileExecutionSettingsStore(this.directory);

  final Future<String> Function() directory;

  Future<File> _file() async => File(
    '${await directory()}${Platform.pathSeparator}execution_settings.json',
  );

  @override
  Future<UserExecutionSettings> read() async {
    try {
      final text = await (await _file()).readAsString();
      return UserExecutionSettings.fromJson(jsonDecode(text));
    } catch (_) {
      // Missing or damaged: nothing may leave the phone.
      return UserExecutionSettings();
    }
  }

  @override
  Future<void> write(UserExecutionSettings settings) async {
    await (await _file()).writeAsString(jsonEncode(settings.toJson()));
  }
}
