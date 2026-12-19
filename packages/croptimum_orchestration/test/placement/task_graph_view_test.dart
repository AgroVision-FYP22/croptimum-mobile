import 'package:test/test.dart';

import '../support/placement_samples.dart';

void main() {
  group('InMemoryTaskGraphView', () {
    test('a fresh graph has ready roots and the rest pending', () {
      final graph = threeTaskGraph();
      expect(graph.taskIds, ['t1', 't2', 't3']);
      expect(graph.readyTaskIds, {'t1', 't2'});
      expect(graph.remainingTaskIds, {'t1', 't2', 't3'});
      expect(graph.fixedTaskIds, isEmpty);
      expect(graph.op('t3'), 'synthesis.compose');
      expect(graph.dependencies('t3'), {'t1'});
      expect(graph.dependencies('t1'), isEmpty);
    });

    test('a completed dependency makes its consumer ready', () {
      final graph = threeTaskGraph(completed: {'t1'});
      expect(graph.readyTaskIds, {'t2', 't3'});
      expect(graph.remainingTaskIds, {'t2', 't3'});
      expect(graph.fixedTaskIds, {'t1'});
    });

    test('a running dependency does not make its consumer ready', () {
      final graph = threeTaskGraph(running: {'t1'});
      expect(graph.readyTaskIds, {'t2'});
      expect(graph.remainingTaskIds, {'t2', 't3'});
      expect(graph.fixedTaskIds, {'t1'});
    });

    test('rejects an unknown id in an operation lookup', () {
      final graph = threeTaskGraph();
      expect(() => graph.op('t9'), throwsArgumentError);
      expect(() => graph.dependencies('t9'), throwsArgumentError);
    });

    test('rejects a malformed graph', () {
      const ops = {'t1': 'disease.lookup', 't2': 'soil.profile'};
      expect(() => graphOf({}), throwsArgumentError);
      expect(
        () => graphOf(
          ops,
          dependencies: {
            't1': {'t9'},
          },
        ),
        throwsArgumentError,
        reason: 'unknown dependency',
      );
      expect(
        () => graphOf(
          ops,
          dependencies: {
            't9': {'t1'},
          },
        ),
        throwsArgumentError,
        reason: 'unknown task in the dependency map',
      );
      expect(
        () => graphOf(
          ops,
          dependencies: {
            't1': {'t1'},
          },
        ),
        throwsArgumentError,
        reason: 'self dependency',
      );
      expect(
        () => graphOf(
          ops,
          dependencies: {
            't1': {'t2'},
            't2': {'t1'},
          },
        ),
        throwsArgumentError,
        reason: 'cycle',
      );
      expect(() => graphOf(ops, completed: {'t9'}), throwsArgumentError);
      expect(
        () => graphOf(ops, completed: {'t1'}, running: {'t1'}),
        throwsArgumentError,
      );
    });

    test('returned sets cannot be changed', () {
      final graph = threeTaskGraph();
      expect(() => graph.readyTaskIds.add('t3'), throwsUnsupportedError);
      expect(() => graph.dependencies('t3').add('t2'), throwsUnsupportedError);
    });
  });
}
