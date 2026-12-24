import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'pest_support.dart';

void main() {
  group('the section the farmer asks about', () {
    for (final (question, words) in [
      ('How do I control brown plant hopper in paddy?', 'control cultural'),
      ('fall armyworm in maize, what now', 'control cultural'),
      ('', 'control cultural'),
      ('What do I spray against thrips?', 'control chemical'),
      ('Can I beat mealybug without poison?', 'control biological'),
      ('What damage does it do?', 'damage symptoms'),
      ('How do I stop the damage?', 'control cultural'),
      ('Where does it lay its eggs?', 'lifecycle'),
      ('How do I recognise it?', 'identity description'),
      ('Which crops does it attack?', 'host crops'),
    ]) {
      test('"$question"', () => expect(pestSearchWords(question), words));
    }
  });

  group('on the real profiles', () {
    final db = sqlite3.open(
      '../../knowledge_packs/pest/documents.sqlite',
      mode: OpenMode.readOnly,
    );
    tearDownAll(db.close);
    final pests = [
      for (final row in db.select('SELECT id FROM documents')) row['id'] as int,
    ];

    // The query of PestKnowledge.java.
    List<Row> search(int id, String words) => db.select(
      'SELECT heading, body FROM passages WHERE passages MATCH ? '
      'ORDER BY bm25(passages,0.0,6.0,1.0),rowid LIMIT 2',
      [
        'pest : "pest$id" AND {heading body} : '
            '(${words.split(' ').map((w) => '"$w"').join(' OR ')})',
      ],
    ).toList();

    /// The section quoted for each pest, after the safety check.
    Map<int, String> quoted(String question) => {
      for (final id in pests)
        id:
            search(id, pestSearchWords(question))
                    .where(
                      (r) => !namesRestrictedPesticide(r['body'] as String),
                    )
                    .firstOrNull?['heading']
                as String? ??
            'nothing',
    };

    test('asking how to stop a pest quotes its control advice', () {
      expect(pests, hasLength(99));
      expect(quoted('How do I stop it?').values.toSet(), {'Control'});
    });

    test('so does asking what to spray, except for one pest', () {
      final other = quoted('What do I spray?')
        ..removeWhere((_, section) => section == 'Control');
      expect(other, {51: 'Damage & Symptoms'});
    });
  });

  test('restricted pesticides are found as whole words', () {
    expect(namesRestrictedPesticide('Spray Endosulfan (Thiodan).'), isTrue);
    expect(namesRestrictedPesticide('methyl-parathion works'), isTrue);
    expect(namesRestrictedPesticide('Use neem oil. DDTs'), isFalse);
  });

  group('a passage that names a restricted pesticide', () {
    PestEvidence evidence(List<String> texts) => PestEvidence(
      classId: 18,
      label: 'black cutworm',
      document: 'd',
      packVersion: '1',
      retrievedAt: DateTime.utc(2026),
      passages: [
        for (final (i, text) in texts.indexed)
          PestPassage(id: i + 1, section: 'Control', text: text),
      ],
    );
    Future<PestResult> lookup(List<String> texts) => agentWith(
      confident(),
      FakeKnowledge(
        byNameResult: PestNamedEvidence(
          nameFound: true,
          evidence: evidence(texts),
        ),
      ),
    ).lookup(PestLookupRequest(name: 'black cutworm', question: 'spray'));

    test('is left out, and the next one is used', () async {
      final result = await lookup(['Chlorpyrifos is used.', 'Pick by hand.']);
      expect(result.status, PestStatus.guidance);
      expect(result.evidence!.passages.single.text, 'Pick by hand.');
    });

    test('leaves a plain gap when nothing else is there', () async {
      final result = await lookup(['Chlorpyrifos is used.']);
      expect(result.status, PestStatus.evidenceMissing);
    });

    test('is also left out for a photo', () async {
      final result =
          await agentWith(
            confident(),
            FakeKnowledge(byClassResult: evidence(['Use carbaryl.', 'Hoe.'])),
          ).identify(
            PestIdentifyRequest(photo: const PestPhoto('p'), question: ''),
          );
      expect(result.evidence!.passages.single.text, 'Hoe.');
    });
  });
}
