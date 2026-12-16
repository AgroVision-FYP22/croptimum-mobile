final class LocalOperation<I, O> {
  const LocalOperation(this.id);

  final String id;
  Type get inputType => I;
  Type get outputType => O;
}

/// Dispatch for structured app actions and a boundary for later workflow wiring.
final class LocalOperationRegistry {
  final _operations =
      <String, (Type, Type, Future<Object?> Function(Object?))>{};

  void register<I, O>(
    LocalOperation<I, O> operation,
    Future<O> Function(I) handle,
  ) {
    if (_operations.containsKey(operation.id)) {
      throw StateError('Duplicate local operation ${operation.id}');
    }
    _operations[operation.id] = (
      operation.inputType,
      operation.outputType,
      (input) => handle(input as I),
    );
  }

  Future<O> run<I, O>(LocalOperation<I, O> operation, I input) async {
    final registered = _operations[operation.id];
    if (registered == null ||
        registered.$1 != operation.inputType ||
        registered.$2 != operation.outputType) {
      throw StateError('Incompatible local operation ${operation.id}');
    }
    return await registered.$3(input) as O;
  }
}
