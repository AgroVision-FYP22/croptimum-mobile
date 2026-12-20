/// A read-only view of the validated task graph of one turn.
///
/// The Dependency Engine will implement it; placement never changes the graph.
abstract interface class TaskGraphView {
  /// Every task of the turn, in a stable order.
  List<String> get taskIds;

  /// The operation of [taskId]; throws [ArgumentError] for an unknown task.
  String op(String taskId);

  /// Tasks whose results [taskId] needs; throws for an unknown task.
  Set<String> dependencies(String taskId);

  /// Remaining tasks whose dependencies have all completed.
  Set<String> get readyTaskIds;

  /// Tasks that are running or completed; placement cannot change them.
  Set<String> get fixedTaskIds;

  /// Tasks not yet started: pending or ready.
  Set<String> get remainingTaskIds;
}

/// A [TaskGraphView] over plain maps, for tests and simple callers.
final class InMemoryTaskGraphView implements TaskGraphView {
  /// Builds a view and checks that the graph is well formed.
  ///
  /// [ops] maps each task to its operation. [dependencies] maps a task to the
  /// tasks it needs. [completed] and [running] are task states.
  InMemoryTaskGraphView({
    required Map<String, String> ops,
    Map<String, Set<String>> dependencies = const {},
    Set<String> completed = const {},
    Set<String> running = const {},
  }) : _ops = Map.unmodifiable(ops),
       _dependencies = Map.unmodifiable({
         for (final id in ops.keys)
           id: Set<String>.unmodifiable(dependencies[id] ?? const {}),
       }),
       _completed = Set.unmodifiable(completed),
       _running = Set.unmodifiable(running) {
    if (_ops.isEmpty) throw ArgumentError('a graph needs at least one task');
    for (final id in dependencies.keys) {
      if (!_ops.containsKey(id)) {
        throw ArgumentError('dependencies name an unknown task: $id');
      }
    }
    for (final MapEntry(:key, :value) in _dependencies.entries) {
      for (final dependency in value) {
        if (dependency == key) {
          throw ArgumentError('$key depends on itself');
        }
        if (!_ops.containsKey(dependency)) {
          throw ArgumentError('$key depends on an unknown task: $dependency');
        }
      }
    }
    for (final id in [..._completed, ..._running]) {
      if (!_ops.containsKey(id)) throw ArgumentError('unknown task: $id');
    }
    if (_completed.intersection(_running).isNotEmpty) {
      throw ArgumentError('a task cannot be both completed and running');
    }
    _checkAcyclic();
  }

  final Map<String, String> _ops;
  final Map<String, Set<String>> _dependencies;
  final Set<String> _completed;
  final Set<String> _running;

  void _checkAcyclic() {
    final done = <String>{};
    final path = <String>{};
    void visit(String id) {
      if (done.contains(id)) return;
      if (!path.add(id)) throw ArgumentError('the graph has a cycle at $id');
      for (final dependency in _dependencies[id]!) {
        visit(dependency);
      }
      path.remove(id);
      done.add(id);
    }

    _ops.keys.forEach(visit);
  }

  @override
  List<String> get taskIds => List.unmodifiable(_ops.keys.toList()..sort());

  @override
  String op(String taskId) =>
      _ops[taskId] ?? (throw ArgumentError('unknown task: $taskId'));

  @override
  Set<String> dependencies(String taskId) =>
      _dependencies[taskId] ?? (throw ArgumentError('unknown task: $taskId'));

  @override
  Set<String> get fixedTaskIds =>
      Set.unmodifiable({..._completed, ..._running});

  @override
  Set<String> get remainingTaskIds => Set.unmodifiable({
    for (final id in taskIds)
      if (!_completed.contains(id) && !_running.contains(id)) id,
  });

  @override
  Set<String> get readyTaskIds => Set.unmodifiable({
    for (final id in remainingTaskIds)
      if (_completed.containsAll(_dependencies[id]!)) id,
  });
}
