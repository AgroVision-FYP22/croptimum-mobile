import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('the SQLite library has FTS5', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.close);

    database.execute('CREATE VIRTUAL TABLE probe USING fts5(body)');
    database.execute("INSERT INTO probe VALUES ('late blight')");

    final rows = database.select(
      "SELECT body FROM probe WHERE probe MATCH 'blight'",
    );
    expect(rows.single['body'], 'late blight');
  });
}
