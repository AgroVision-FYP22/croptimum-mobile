import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_mobile/app/android_slm_backend.dart';
import 'package:croptimum_mobile/app/role_adapters.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';

/// A GGUF header with string entries, after an array and a number that a
/// reader must step over.
Uint8List gguf(Map<String, String> strings) {
  final out = BytesBuilder();
  void u32(int v) => out.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void u64(int v) => out.add(
    (ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List(),
  );
  void string(String v) {
    u64(utf8.encode(v).length);
    out.add(utf8.encode(v));
  }

  out.add(ascii.encode('GGUF'));
  u32(3);
  u64(0);
  u64(strings.length + 2);
  string('tokens');
  u32(9);
  u32(8);
  u64(2);
  string('one');
  string('two');
  string('alpha');
  u32(6);
  u32(0);
  strings.forEach((key, value) {
    string(key);
    u32(8);
    string(value);
  });
  return out.toBytes();
}

Uint8List lora(String architecture, {String name = ''}) => gguf({
  'general.architecture': architecture,
  'general.type': 'adapter',
  'adapter.type': 'lora',
  'general.name': name,
});

String hashOf(List<int> bytes) => crypto.sha256.convert(bytes).toString();

/// Answers like the native layer: it runs a role only with the adapter that
/// was loaded for it, and fails otherwise.
final class FakeNative {
  FakeNative({this.unusable = const {}});

  final Set<String> unusable;
  final loadArguments = <Object?>[];
  final generateArguments = <Map<Object?, Object?>>[];
  final ran = <(String?, String)>[];
  Map<Object?, Object?> _loaded = const {};
  Completer<void>? hold;

  Future<Object?> call(MethodCall call) async {
    final arguments = call.arguments;
    switch (call.method) {
      case 'load':
        loadArguments.add(arguments);
        _loaded = (arguments as Map?)?['adapters'] as Map? ?? const {};
      case 'prepare':
        return Int32List.fromList([1, 2, 3]);
      case 'generate':
        generateArguments.add(arguments as Map);
        final role = arguments['role'] as String?;
        final sha = (arguments['adapter'] as Map?)?['sha256'];
        if (unusable.contains(role) ||
            (_loaded[role] as Map?)?['sha256'] != sha) {
          throw PlatformException(code: 'inference');
        }
        if (hold case final gate?) await gate.future;
        ran.add((role, sha as String? ?? 'none'));
        return {
          'output': utf8.encode('ok'),
          'metrics': Int64List.fromList([1, 2, 3, 4]),
        };
    }
    return null;
  }
}

SlmRequest ask(SlmRole role, {Duration? timeout}) => SlmRequest(
  role: role,
  instructions: 'Rules.',
  input: 'Question',
  maxOutputTokens: 4,
  timeout: timeout,
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('croptimum/slm');
  void useNative(FakeNative native) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      native.call,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  LocalSlmHost hostWith(Map<SlmRole, RoleAdapter> adapters) {
    final host = LocalSlmHost(AndroidSlmBackend(adapters: adapters))
      ..updateActivity((chatOpen: true, turnActive: true));
    addTearDown(host.close);
    return host;
  }

  group('calls', () {
    final planner = RoleAdapter(sha256: 'a' * 64);
    final judge = RoleAdapter(sha256: 'b' * 64);
    final both = {SlmRole.planner: planner, SlmRole.judge: judge};

    test('each role runs with its own adapter or none', () async {
      final native = FakeNative();
      useNative(native);
      final host = hostWith(both);
      for (final role in [
        SlmRole.planner,
        SlmRole.synthesizer,
        SlmRole.judge,
        SlmRole.planner,
      ]) {
        expect(await host.infer(ask(role)), isA<SlmSuccess>());
      }
      expect(native.ran, [
        ('planner', planner.sha256),
        ('synthesizer', 'none'),
        ('judge', judge.sha256),
        ('planner', planner.sha256),
      ]);
      expect(native.loadArguments, hasLength(1));
    });

    test('an unusable adapter fails only its own role', () async {
      final native = FakeNative(unusable: {'planner'});
      useNative(native);
      final host = hostWith(both);
      expect(await host.infer(ask(SlmRole.planner)), isA<SlmFailure>());
      expect(await host.infer(ask(SlmRole.synthesizer)), isA<SlmSuccess>());
      expect(await host.infer(ask(SlmRole.judge)), isA<SlmSuccess>());
      expect(native.ran.map((call) => call.$1), ['synthesizer', 'judge']);
    });

    test('the call after a timeout names its own adapter', () async {
      final native = FakeNative()..hold = Completer();
      useNative(native);
      final host = hostWith(both);
      final late = host.infer(
        ask(SlmRole.planner, timeout: const Duration(milliseconds: 20)),
      );
      final next = host.infer(ask(SlmRole.synthesizer));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      native.hold!.complete();
      expect(((await late) as SlmFailure).reason, SlmFailureReason.timedOut);
      expect(await next, isA<SlmSuccess>());
      expect(native.ran.last, ('synthesizer', 'none'));
    });

    test('a reload sends the adapters again', () async {
      final native = FakeNative();
      useNative(native);
      final backend = AndroidSlmBackend(adapters: both);
      await backend.load(SlmCancellation());
      await backend.unload();
      await backend.load(SlmCancellation());
      expect(native.loadArguments, hasLength(2));
      expect(native.loadArguments.last, native.loadArguments.first);
    });

    test('without adapters the native calls are unchanged', () async {
      final native = FakeNative();
      useNative(native);
      await hostWith(const {}).infer(ask(SlmRole.planner));
      expect(native.loadArguments, [null]);
      expect(native.generateArguments.single.keys, ['tokens', 'limit', 'json']);
    });
  });

  group('readiness', () {
    late Directory folder;
    late File model;
    final messages = <String>[];

    setUp(() async {
      messages.clear();
      folder = await Directory.systemTemp.createTemp('adapters');
      model = File('${folder.path}/model.gguf');
      await model.writeAsBytes(gguf({'general.architecture': 'qwen3'}));
    });
    tearDown(() => folder.delete(recursive: true));

    Future<String> put(SlmRole role, List<int> bytes) async {
      await roleAdapterFile(model.path, role).writeAsBytes(bytes);
      return hashOf(bytes);
    }

    Future<Map<SlmRole, RoleAdapter>> usable({
      bool trainedPlanner = true,
      String planner = '',
      String synthesizer = '',
      String judge = '',
    }) => usableRoleAdapters(
      model.path,
      trainedPlanner: trainedPlanner,
      plannerSha256: planner,
      synthesizerSha256: synthesizer,
      judgeSha256: judge,
      onUnusable: messages.add,
    );

    test('accepts matching adapters for the Planner and the Judge', () async {
      final planner = await put(SlmRole.planner, lora('qwen3', name: 'p'));
      final judge = await put(SlmRole.judge, lora('qwen3', name: 'j'));
      final ready = await usable(planner: planner, judge: judge);
      expect(ready[SlmRole.planner]!.sha256, planner);
      expect(ready[SlmRole.judge]!.sha256, judge);
      expect(ready.keys, isNot(contains(SlmRole.synthesizer)));
      expect(messages, isEmpty);
    });

    test('accepts a Synthesizer adapter only when one is configured', () async {
      final hash = await put(SlmRole.synthesizer, lora('qwen3'));
      expect(await usable(trainedPlanner: false), isEmpty);
      final ready = await usable(trainedPlanner: false, synthesizer: hash);
      expect(ready.keys, [SlmRole.synthesizer]);
      expect(messages, isEmpty);
      await put(SlmRole.synthesizer, lora('lfm2'));
      expect(await usable(trainedPlanner: false, synthesizer: hash), isEmpty);
      expect(messages.single, 'synthesizer adapter not used: corrupt');
    });

    test('nothing configured means no adapters and nothing reported', () async {
      expect(await usable(trainedPlanner: false), isEmpty);
      expect(messages, isEmpty);
    });

    test('the Planner adapter is used only with its prompt', () async {
      final planner = await put(SlmRole.planner, lora('qwen3'));
      expect(await usable(trainedPlanner: false, planner: planner), isEmpty);
      // And the prompt is not used without an adapter.
      expect(await usable(), isEmpty);
      expect(messages.single, contains('no adapter is configured'));
    });

    test('reports why an adapter is not ready', () async {
      final right = lora('qwen3');
      Future<void> expectNotReady(String hash, String reason) async {
        messages.clear();
        expect(await usable(planner: hash), isEmpty);
        expect(messages.single, contains(reason));
      }

      await expectNotReady(hashOf(right), 'missing');
      await put(SlmRole.planner, right.sublist(0, right.length - 1));
      await expectNotReady(hashOf(right), 'corrupt');
      await expectNotReady('not a hash', '64 hex digits');
      for (final wrong in [
        lora('lfm2'),
        gguf({'general.architecture': 'qwen3', 'general.type': 'model'}),
        utf8.encode('not a gguf file'),
        right.sublist(0, 60),
      ]) {
        await expectNotReady(await put(SlmRole.planner, wrong), 'incompatible');
      }
      final hash = await put(SlmRole.planner, right);
      await model.delete();
      await expectNotReady(hash, 'missing');
    });
  });
}
