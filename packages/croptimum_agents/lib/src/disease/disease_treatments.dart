import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../safety/restricted_pesticides.dart';
import 'disease_finding.dart';

/// Most products one answer shows; the answer says how many there are.
const diseaseMaxProducts = 3;

/// Room for the products and the book's note together, in characters. The note
/// holds limits on use, so it is never cut: a long one leaves room for fewer
/// products instead.
const diseaseTreatmentRoom = 700;

/// The first of [rows] as an answer shows them, in the order of the book, or
/// null when there are none.
///
/// A row that names a banned or severely restricted pesticide is left out
/// whole. The cloud already leaves these out; this holds even for a pack that
/// was built wrongly.
DiseaseTreatments? showTreatments(
  List<Treatment> rows, {
  required String evidenceId,
}) {
  final allowed = [
    for (final row in rows)
      if (![
        row.product,
        ...row.actives,
        ?row.remarks,
      ].any(namesRestrictedPesticide))
        row,
  ];
  if (allowed.isEmpty) return null;
  final source = allowed.first.source;
  // The book prints one note for a whole table; its first row carries it.
  final note = allowed.map((row) => row.remarks).nonNulls.firstOrNull;
  final lines = <String>[];
  var room = diseaseTreatmentRoom - (note?.length ?? 0);
  for (final row in allowed.take(diseaseMaxProducts)) {
    final line = _line(row);
    room -= line.length;
    if (room < 0 && lines.isNotEmpty) break;
    lines.add(line);
  }
  return DiseaseTreatments(
    evidenceId: evidenceId,
    lines: lines,
    total: allowed.length,
    note: note,
    forVector: allowed.any((row) => row.vectorOf != null),
    sourceTitle: source.title,
    sourceDate: source.retrievedAt.toIso8601String().split('T').first,
  );
}

/// One product with its amount and waiting times, each value as in the book.
String _line(Treatment row) {
  final parts = [
    ?row.dilutionOrTreatment,
    if (row.dilutionPer16L case final amount?) '$amount in 16 litres of water',
    ?row.rate,
    if (row.intervalDays case final days?) 'repeat after $days days',
    if (row.preHarvestDays case final days?) 'wait $days days before harvest',
  ];
  return '${row.product}: ${parts.join('; ')}.';
}
