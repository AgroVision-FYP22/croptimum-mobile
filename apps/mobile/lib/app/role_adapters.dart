import 'dart:convert';
import 'dart:io';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// SHA-256 of an adapter supplied by hand, set at build time. Empty, the
/// default, means the downloaded `plannerAdapter` for the Planner, and no
/// adapter for the other roles.
const customPlannerAdapter = String.fromEnvironment(
  'CROPTIMUM_PLANNER_ADAPTER_SHA256',
);
const _synthesizerAdapter = String.fromEnvironment(
  'CROPTIMUM_SYNTHESIZER_ADAPTER_SHA256',
);
const _judgeAdapter = String.fromEnvironment('CROPTIMUM_JUDGE_ADAPTER_SHA256');

/// The configured adapters that can be used now; a role is a key exactly when
/// its adapter is ready. Any other is reported and left out.
///
/// The Planner's adapter and [trainedPlanner], which selects the prompt it was
/// trained on, only work together, so without the prompt it is not used.
Future<Map<SlmRole, RoleAdapter>> usableRoleAdapters(
  String modelPath, {
  required bool trainedPlanner,
  required String plannerSha256,
  String synthesizerSha256 = _synthesizerAdapter,
  String judgeSha256 = _judgeAdapter,
  void Function(String message)? onUnusable,
}) async {
  final report = onUnusable ?? debugPrint;
  final usable = <SlmRole, RoleAdapter>{};
  for (final (role, hash) in [
    if (trainedPlanner) (SlmRole.planner, plannerSha256),
    (SlmRole.synthesizer, synthesizerSha256),
    (SlmRole.judge, judgeSha256),
  ]) {
    if (hash.isEmpty) {
      if (role == SlmRole.planner) {
        report('Trained planner prompt not used: no adapter is configured');
      }
      continue;
    }
    final RoleAdapter adapter;
    try {
      adapter = RoleAdapter(sha256: hash);
    } on ArgumentError catch (error) {
      report('${role.name} adapter not used: ${error.message}');
      continue;
    }
    final state = await checkRoleAdapter(
      roleAdapterFile(modelPath, role),
      adapter,
      model: File(modelPath),
    );
    if (state == RoleAdapterState.ready) {
      usable[role] = adapter;
    } else {
      report('${role.name} adapter not used: ${state.name}');
    }
  }
  return usable;
}

/// Adapters sit beside the model. The native side builds the same name.
File roleAdapterFile(String modelPath, SlmRole role) =>
    File('${File(modelPath).parent.path}/${role.name}-adapter.gguf');

/// Checks [file] without loading the model: its content, that it is a LoRA
/// adapter, and that it was made for [model]'s architecture. The native load
/// repeats the hash and also compares every tensor's shape.
Future<RoleAdapterState> checkRoleAdapter(
  File file,
  RoleAdapter adapter, {
  required File model,
}) async {
  if (!await file.exists() || !await model.exists()) {
    return RoleAdapterState.missing;
  }
  try {
    final digest = await sha256.bind(file.openRead()).single;
    if (digest.toString() != adapter.sha256) return RoleAdapterState.corrupt;
    final header = await _ggufStrings(file, const {
      'general.type',
      'adapter.type',
      'general.architecture',
    });
    final base = await _ggufStrings(model, const {'general.architecture'});
    final architecture = header['general.architecture'];
    return header['general.type'] == 'adapter' &&
            header['adapter.type'] == 'lora' &&
            architecture != null &&
            architecture == base['general.architecture']
        ? RoleAdapterState.ready
        : RoleAdapterState.incompatible;
  } on FileSystemException {
    return RoleAdapterState.corrupt;
  } on FormatException {
    return RoleAdapterState.incompatible;
  }
}

/// Reads the [wanted] string values from a GGUF header, stopping once it has
/// them all. Throws [FormatException] if this is not a readable GGUF file.
Future<Map<String, String>> _ggufStrings(File file, Set<String> wanted) async {
  final input = await file.open();
  try {
    final size = await input.length();
    Future<ByteData> read(int count) async {
      if (count < 0 || count > _maxHeaderString) {
        throw const FormatException('Unreasonable GGUF length.');
      }
      final bytes = await input.read(count);
      if (bytes.length != count) {
        throw const FormatException('Truncated GGUF header.');
      }
      return ByteData.sublistView(bytes);
    }

    Future<int> u32() async => (await read(4)).getUint32(0, Endian.little);
    Future<int> u64() async => (await read(8)).getUint64(0, Endian.little);
    Future<String> string() async => utf8.decode(
      Uint8List.sublistView(await read(await u64())),
      allowMalformed: true,
    );
    Future<void> skip(int count) async {
      final target = await input.position() + count;
      if (count < 0 || target > size) {
        throw const FormatException('Truncated GGUF header.');
      }
      await input.setPosition(target);
    }

    if (await u32() != 0x46554747) throw const FormatException('Not GGUF.');
    final version = await u32();
    if (version < 2 || version > 3) {
      throw const FormatException('Unsupported GGUF version.');
    }
    await u64(); // tensor count
    final entries = await u64();
    final found = <String, String>{};
    for (var i = 0; i < entries && found.length < wanted.length; i++) {
      final key = await string();
      final type = await u32();
      if (type == _ggufString) {
        final value = await string();
        if (wanted.contains(key)) found[key] = value;
      } else if (type == _ggufArray) {
        final element = await u32();
        final count = await u64();
        if (element == _ggufString) {
          for (var j = 0; j < count; j++) {
            await skip(await u64());
          }
        } else {
          await skip(_ggufSize(element) * count);
        }
      } else {
        await skip(_ggufSize(type));
      }
    }
    return found;
  } finally {
    await input.close();
  }
}

const _maxHeaderString = 1 << 20;
const _ggufString = 8;
const _ggufArray = 9;

int _ggufSize(int type) => switch (type) {
  0 || 1 || 7 => 1,
  2 || 3 => 2,
  4 || 5 || 6 => 4,
  10 || 11 || 12 => 8,
  _ => throw const FormatException('Unknown GGUF value type.'),
};
