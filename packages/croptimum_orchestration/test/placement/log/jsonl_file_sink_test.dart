import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'dart:convert';
import 'dart:io';

import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:croptimum_orchestration/jsonl_log_sink.dart';
import 'package:test/test.dart';

import '../../support/log_samples.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('jsonl_sink_test_');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  File fileIn(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  List<Map<String, Object?>> linesOf(File file) => [
    for (final line in const LineSplitter().convert(file.readAsStringSync()))
      jsonDecode(line) as Map<String, Object?>,
  ];

  TaskOutcomeRecord outcome(int latencyMs) => TaskOutcomeRecord(
    at: sampleAt,
    runId: sampleRunId,
    correlation: sampleOutcomeRecord().correlation,
    status: TaskStatus.ok,
    latencyMs: latencyMs,
  );

  group('JsonlFileSink', () {
    test('writes nothing until flushed, then one line per record', () async {
      final file = fileIn('a.jsonl');
      final sink = JsonlFileSink(file);
      sink.write(sampleModeRecord());
      sink.write(sampleOutcomeRecord());
      expect(file.existsSync(), isFalse);

      await sink.flush();
      final lines = linesOf(file);
      expect(
        [for (final l in lines) l['type']],
        ['mode_decision', 'task_outcome'],
      );
      expect(file.readAsStringSync(), endsWith('\n'));
      await sink.close();
    });

    test('flush with nothing buffered completes and writes nothing', () async {
      final file = fileIn('a.jsonl');
      final sink = JsonlFileSink(file);
      await sink.flush();
      expect(file.existsSync(), isFalse);
      await sink.close();
    });

    test('starts writing by itself when the buffer is full', () async {
      final file = fileIn('a.jsonl');
      final sink = JsonlFileSink(file, bufferSize: 3);
      for (var i = 0; i < 3; i++) {
        sink.write(outcome(i));
      }
      // No flush: the full buffer must reach the file on its own.
      for (
        var i = 0;
        i < 200 && !(file.existsSync() && file.lengthSync() > 0);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(linesOf(file), hasLength(3));
      await sink.close();
    });

    test('keeps records in order across many batches', () async {
      final file = fileIn('a.jsonl');
      final sink = JsonlFileSink(file);
      const count = JsonlFileSink.defaultBufferSize * 2 + 10;
      for (var i = 0; i < count; i++) {
        sink.write(outcome(i));
      }
      await sink.flush();
      expect(
        [for (final l in linesOf(file)) l['latencyMs']],
        [for (var i = 0; i < count; i++) i],
      );
      await sink.close();
    });

    test('appends to what an earlier sink wrote', () async {
      final file = fileIn('a.jsonl');
      final first = JsonlFileSink(file)..write(outcome(1));
      await first.close();
      final second = JsonlFileSink(file)..write(outcome(2));
      await second.close();
      expect([for (final l in linesOf(file)) l['latencyMs']], [1, 2]);
    });

    test(
      'forRun names the file after the run and creates its folder',
      () async {
        final nested = Directory(
          '${directory.path}${Platform.pathSeparator}logs',
        );
        final sink = JsonlFileSink.forRun(nested, 'abc');
        sink.write(outcome(1));
        await sink.close();
        final file = File(
          '${nested.path}${Platform.pathSeparator}run-abc.jsonl',
        );
        expect(file.existsSync(), isTrue);
        expect(linesOf(file), hasLength(1));
        expect(() => JsonlFileSink.forRun(nested, ''), throwsArgumentError);
      },
    );

    File unwritable() {
      // The parent of the log file is a regular file, so it cannot be created.
      final blocker = fileIn('blocker')..writeAsStringSync('x');
      return File(
        '${blocker.path}${Platform.pathSeparator}sub${Platform.pathSeparator}run.jsonl',
      );
    }

    test('reports a write failure to a listener and counts it; flush still completes', () async {
      final sink = JsonlFileSink(unwritable());
      final seen = <Object>[];
      sink.errors.listen(seen.add);
      sink.write(outcome(1));
      await sink.flush();
      await pumpEventQueue();
      expect(seen, hasLength(1));
      expect(seen.single, isA<FileSystemException>());
      expect(sink.errorCount, 1);
      await sink.close();
    });

    test(
      'with no listener a failure is dropped from the stream but still counted',
      () async {
        final sink = JsonlFileSink(unwritable());
        sink.write(outcome(1));
        await sink.flush();
        expect(sink.errorCount, 1);
        final late = <Object>[];
        sink.errors.listen(late.add);
        await pumpEventQueue();
        expect(late, isEmpty);
        await sink.close();
      },
    );

    test(
      'a failed batch does not stop later batches from being reported',
      () async {
        final sink = JsonlFileSink(unwritable());
        final seen = <Object>[];
        sink.errors.listen(seen.add);
        sink.write(outcome(1));
        await sink.flush();
        sink.write(outcome(2));
        await sink.flush();
        await pumpEventQueue();
        expect(seen, hasLength(2));
        expect(sink.errorCount, 2);
        await sink.close();
      },
    );

    test('a healthy sink has no errors', () async {
      final sink = JsonlFileSink(fileIn('a.jsonl'))..write(outcome(1));
      await sink.close();
      expect(sink.errorCount, 0);
    });

    test(
      'close flushes, ends the error stream and refuses later records',
      () async {
        final file = fileIn('a.jsonl');
        final sink = JsonlFileSink(file);
        final done = sink.errors.toList();
        sink.write(outcome(1));
        await sink.close();
        expect(linesOf(file), hasLength(1));
        expect(await done, isEmpty);
        expect(() => sink.write(outcome(2)), throwsStateError);
        await sink.close();
      },
    );

    test(
      'a second close, even at the same time, returns the same future',
      () async {
        final file = fileIn('a.jsonl');
        final sink = JsonlFileSink(file)..write(outcome(1));
        final first = sink.close();
        final second = sink.close();
        expect(identical(first, second), isTrue);
        await Future.wait([first, second]);
        expect(linesOf(file), hasLength(1));
        expect(identical(sink.close(), first), isTrue);
      },
    );

    test('write is refused as soon as close has been called', () async {
      final sink = JsonlFileSink(fileIn('a.jsonl'));
      final closing = sink.close();
      expect(() => sink.write(outcome(1)), throwsStateError);
      await closing;
    });

    test('rejects a buffer size below 1', () {
      expect(
        () => JsonlFileSink(fileIn('a'), bufferSize: 0),
        throwsArgumentError,
      );
    });
  });
}
