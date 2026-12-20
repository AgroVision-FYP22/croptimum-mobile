import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../plan_validation/constants.dart';
import 'constants.dart';

/// Restricts compact JSON to registered operations and typed input bindings.
/// The validator still checks graph structure and whether the referenced
/// producer actually exists and provides the declared output.
String plannerOutputGrammar(PlanningRequest request) {
  final rules = <String>[];
  final tasks = <String>[];
  final operations = request.catalog.operations.toList(growable: false);
  for (final (index, operation) in operations.indexed) {
    final ports = <String>[];
    final bindings = <String>[];
    for (final (portIndex, port) in operation.inputs.indexed) {
      final sources = [
        for (final slot in request.inputs)
          if (slot.present && slot.type == port.type)
            _literal(
              jsonEncode({
                'from': 'turn',
                'id': slot.name,
                'type': port.type.value,
              }),
            ),
        if (operations.any((producer) => producer.outputType == port.type))
          '${_literal('{"from":"task","id":')} task-id ${_literal(',"type":${jsonEncode(port.type.value)}}')}',
        if (!port.required)
          _literal(jsonEncode({'from': 'absent', 'type': port.type.value})),
      ];
      if (sources.isEmpty) break;
      final rule = 'binding-$index-$portIndex';
      bindings.add('$rule ::= ${sources.join(' | ')}');
      ports.add('${_literal('${jsonEncode(port.name)}:')} $rule');
    }
    if (ports.length != operation.inputs.length) continue;
    final rule = 'operation-$index';
    tasks.add(rule);
    rules.addAll(bindings);
    rules.add(
      '$rule ::= ${_literal('{"id":')} task-id '
      '${_literal(',"op":${jsonEncode(operation.id.value)},"inputs":{')} '
      '${ports.join(' ${_literal(',')} ')} '
      '${_literal('},"optional":')} ("false" | "true") "}"',
    );
  }
  final missing = [
    for (final slot in request.inputs)
      if (!slot.present &&
          operations.any(
            (operation) => operation.inputs.any(
              (port) => port.required && port.type == slot.type,
            ),
          ))
        _literal(jsonEncode(slot.name)),
  ];
  final actions = [
    if (tasks.isNotEmpty)
      '${_literal('"dispatch","tasks":[')} task ("," task){0,${defaultMaxPlanTasks - 1}} "]"',
    if (missing.isNotEmpty)
      '${_literal('"clarify","slot":')} (${missing.join(' | ')})',
    _literal(jsonEncode(unsupportedPlannerAction)),
  ];
  return [
    'root ::= ${_literal('{"v":$plannerSchemaVersion,"action":')} (${actions.join(' | ')}) "}"',
    if (tasks.isNotEmpty) ...[
      'task ::= ${tasks.join(' | ')}',
      'task-id ::= "\\"" "t" [1-$defaultMaxPlanTasks] "\\""',
    ],
    ...rules,
  ].join('\n');
}

String _literal(String text) => jsonEncode(text);
