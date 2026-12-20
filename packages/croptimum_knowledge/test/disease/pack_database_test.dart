import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/src/disease/pack_database.dart';
import 'package:test/test.dart';

import '../support/test_pack.dart';

void main() {
  late PackDatabase database;

  setUp(() {
    final files = TestPack.build();
    addTearDown(files.delete);
    database = PackDatabase.open(files.packPath);
    addTearDown(database.close);
  });

  test('is opened read-only', () {
    expect(
      () => database.select('DELETE FROM passage', const [], (row) => row),
      throwsPort(PortErrorCode.unavailable),
    );
  });

  test('keeps bound values out of query errors', () {
    expect(
      () => database.select('SELECT ? FROM no_such_table', [
        'what the user typed',
      ], (row) => row),
      throwsA(
        isA<PortException>().having(
          (e) => e.toString(),
          'text',
          isNot(contains('what the user typed')),
        ),
      ),
    );
  });

  test('lets an error in the mapping pass through', () {
    expect(
      () => database.select(
        'SELECT 1',
        const [],
        (row) => throw ArgumentError('a bug'),
      ),
      throwsArgumentError,
    );
    expect(
      () => database.select(
        'SELECT 1',
        const [],
        (row) => row.values.single as String,
      ),
      throwsA(isA<TypeError>()),
    );
  });

  test('cannot be read once closed, and can be closed twice', () {
    database
      ..close()
      ..close();

    expect(
      () => database.select('SELECT 1', const [], (row) => row),
      throwsPort(PortErrorCode.unavailable),
    );
  });
}
