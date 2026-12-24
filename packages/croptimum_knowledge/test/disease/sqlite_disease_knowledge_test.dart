import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:test/test.dart';

import '../support/test_pack.dart';

Matcher _resolvesTo(String subjectId) =>
    isA<Resolved>().having((r) => r.subject.subjectId, 'subjectId', subjectId);

List<String> _ids(SubjectResolution resolution) => [
  for (final subject in (resolution as Ambiguous).subjects) subject.subjectId,
];

void main() {
  late TestPack files;
  late DiseasePack pack;
  late DiseaseKnowledge knowledge;

  Future<void> openPack({List<String> sql = const []}) async {
    files = TestPack.build(sql: sql);
    addTearDown(files.delete);
    pack = await files.open();
    addTearDown(pack.close);
    knowledge = SqliteDiseaseKnowledge(pack);
  }

  Future<SubjectResolution> resolveTomato(String topic) =>
      knowledge.resolve(topic, Crop.tomato);

  test('treatments are the rows of the book, in its order', () async {
    await openPack();
    final rows = await knowledge.treatments(
      subjectId: 'TOM_EARLY_BLIGHT',
      crop: Crop.tomato,
    );

    expect(rows, hasLength(2));
    expect(rows.first.product, 'Testazole 10% + Testacin 5% WP');
    expect(rows.first.actives, ['Testazole', 'Testacin']);
    expect(rows.first.dilutionPer16L, '5 g');
    expect(rows.first.intervalDays, '7-10');
    expect(rows.first.preHarvestDays, '05');
    expect(rows.first.remarks, 'At most three times.');
    expect(rows.first.source.sourceId, 'page');
    expect(rows.last.vectorOf, 'Test virus');
    expect(rows.last.dilutionPer16L, isNull);
    expect(
      await knowledge.treatments(
        subjectId: 'TOM_EARLY_BLIGHT',
        crop: Crop.potato,
      ),
      isEmpty,
    );
  });

  test('a damaged list of ingredients is refused', () async {
    await openPack(sql: ["UPDATE treatment SET actives = '[]'"]);
    await expectLater(
      knowledge.treatments(subjectId: 'TOM_EARLY_BLIGHT', crop: Crop.tomato),
      throwsPort(PortErrorCode.corrupt),
    );
  });

  group('resolve', () {
    setUp(openPack);

    test('matches an exact alias', () async {
      expect(
        await resolveTomato('early blight'),
        _resolvesTo('TOM_EARLY_BLIGHT'),
      );
    });

    test('matches a display name, whatever its case and spacing', () async {
      expect(
        await resolveTomato('  Tomato   EARLY\tBlight '),
        _resolvesTo('TOM_EARLY_BLIGHT'),
      );
    });

    test('returns the whole subject', () async {
      final subject = (await resolveTomato('mites') as Resolved).subject;

      expect(subject.crop, Crop.tomato);
      expect(subject.displayName, 'Spider mite');
      expect(subject.isPest, isTrue);
      expect(subject.isHealthy, isFalse);
      expect(subject.hasVisualClass, isTrue);
    });

    test('matches some of an alias\'s words', () async {
      expect(
        await resolveTomato('ring disease'),
        _resolvesTo('TOM_EARLY_BLIGHT'),
      );
    });

    test('is ambiguous for an alias two subjects share', () async {
      expect(_ids(await resolveTomato('shared wilt')), [
        'TOM_WILT_A',
        'TOM_WILT_B',
      ]);
    });

    test('offers at most five subjects', () async {
      // Exact and full-text matches are both cut.
      expect(_ids(await resolveTomato('common spot')), hasLength(5));
      expect(_ids(await resolveTomato('number')), hasLength(5));
    });

    test('does not let one subject\'s aliases hide another', () async {
      expect(_ids(await resolveTomato('rot')), [
        'TOM_ROT_MANY',
        'TOM_ROT_OTHER',
      ]);
    });

    test('returns only the requested crop\'s subjects', () async {
      expect(
        await knowledge.resolve('late blight', Crop.potato),
        _resolvesTo('POT_LATE_BLIGHT'),
      );
      expect(
        await resolveTomato('late blight'),
        _resolvesTo('TOM_LATE_BLIGHT'),
      );
      expect(
        await knowledge.resolve('early blight', Crop.potato),
        isA<NotFound>(),
      );
      expect(
        await knowledge.resolve('early blight', Crop.capsicum),
        isA<NotFound>(),
      );
    });

    test('finds nothing for empty or overlong text', () async {
      expect(await resolveTomato(''), isA<NotFound>());
      expect(await resolveTomato('   '), isA<NotFound>());
      expect(await resolveTomato('blight ' * 40), isA<NotFound>());
    });

    test('counts the length limit in code points', () async {
      // U+10428 is one code point and two UTF-16 units.
      final longest = '\u{10428}' * 256;
      final tooLong = '\u{10428}' * 257;
      await openPack(
        sql: [
          "INSERT INTO subject_alias VALUES ('TOM_EARLY_BLIGHT', '$longest')",
          "INSERT INTO subject_alias VALUES ('TOM_LATE_BLIGHT', '$tooLong')",
        ],
      );

      expect(await resolveTomato(longest), _resolvesTo('TOM_EARLY_BLIGHT'));
      expect(await resolveTomato(tooLong), isA<NotFound>());
    });

    test('reads query syntax as plain text', () async {
      for (final topic in [
        'late-blight',
        'late * blight',
        '(late) blight',
        'late "blight"',
      ]) {
        expect(
          await resolveTomato(topic),
          _resolvesTo('TOM_LATE_BLIGHT'),
          reason: topic,
        );
      }
      for (final topic in [
        '"',
        '*',
        '-',
        '***',
        'late NEAR blight',
        'late" OR "early',
        'alias_norm:late',
        'late\u0000blight',
        "'; DROP TABLE subject; --",
      ]) {
        expect(await resolveTomato(topic), isA<NotFound>(), reason: topic);
      }
      expect(
        await resolveTomato('early blight'),
        _resolvesTo('TOM_EARLY_BLIGHT'),
      );
    });
  });

  group('subjectForVisualLabel', () {
    setUp(openPack);

    test('returns the subject a label maps to', () async {
      final subject = await knowledge.subjectForVisualLabel(
        'Potato___Late_blight',
      );

      expect(subject?.subjectId, 'POT_LATE_BLIGHT');
      expect(subject?.crop, Crop.potato);
    });

    test('returns null for an unmapped label', () async {
      expect(await knowledge.subjectForVisualLabel('Potato___Scab'), isNull);
      expect(await knowledge.subjectForVisualLabel(''), isNull);
    });
  });

  group('passages', () {
    setUp(openPack);

    Future<List<Passage>> early(
      List<GuidanceSection> sections, {
      int limit = 10,
      Crop crop = Crop.tomato,
    }) => knowledge.passages(
      subjectId: 'TOM_EARLY_BLIGHT',
      crop: crop,
      sections: sections,
      limit: limit,
    );

    List<String> ids(List<Passage> passages) => [
      for (final passage in passages) passage.passageId,
    ];

    test('follows the section order, then the order in the pack', () async {
      expect(
        ids(
          await early([
            GuidanceSection.culturalControl,
            GuidanceSection.symptoms,
          ]),
        ),
        ['control', 'symptoms-a', 'symptoms-b', 'symptoms-late'],
      );
      expect(
        ids(
          await early([
            GuidanceSection.symptoms,
            GuidanceSection.culturalControl,
            GuidanceSection.symptoms,
          ]),
        ),
        ['symptoms-a', 'symptoms-b', 'symptoms-late', 'control'],
      );
    });

    test('returns at most the limit', () async {
      expect(ids(await early([GuidanceSection.symptoms], limit: 2)), [
        'symptoms-a',
        'symptoms-b',
      ]);
    });

    test('cannot reach chemical control', () async {
      final all = ids(await early(GuidanceSection.values));

      expect(all, hasLength(5));
      expect(all, isNot(contains('chemical')));
    });

    test('carries the text and its source', () async {
      final passage = (await early([GuidanceSection.prevention])).single;

      expect(passage.subjectId, 'TOM_EARLY_BLIGHT');
      expect(passage.crop, Crop.tomato);
      expect(passage.section, GuidanceSection.prevention);
      expect(passage.body, 'Synthetic text of prevention.');
      final source = passage.source;
      expect(source.sourceId, 'page');
      expect(source.title, 'Test page');
      expect(source.publisher, 'Test publisher');
      expect(source.url, 'https://example.test/page');
      expect(source.version, 'v1');
      expect(source.sha256, 'a' * 64);
      expect(source.retrievedAt, DateTime.utc(2026, 8, 25));
    });

    test('is empty for a section or crop without passages', () async {
      expect(await early([GuidanceSection.cause]), isEmpty);
      expect(
        await early([GuidanceSection.symptoms], crop: Crop.potato),
        isEmpty,
      );
    });

    test('rejects no sections and a limit below one', () {
      expect(early(const []), throwsPort(PortErrorCode.invalidArgument));
      expect(
        early([GuidanceSection.symptoms], limit: 0),
        throwsPort(PortErrorCode.invalidArgument),
      );
      expect(
        early([GuidanceSection.symptoms], limit: -1),
        throwsPort(PortErrorCode.invalidArgument),
      );
    });
  });

  group('distinction', () {
    setUp(openPack);

    test('is found in either order, as stored', () async {
      for (final (a, b) in [
        ('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT'),
        ('TOM_LATE_BLIGHT', 'TOM_EARLY_BLIGHT'),
      ]) {
        final distinction = await knowledge.distinction(a, b);

        expect(distinction?.subjectA, 'TOM_EARLY_BLIGHT');
        expect(distinction?.subjectB, 'TOM_LATE_BLIGHT');
        expect(distinction?.text, 'Synthetic difference.');
        expect(distinction?.source.url, 'urn:test:ontology');
      }
    });

    test('is null when none is written', () async {
      expect(
        await knowledge.distinction('TOM_EARLY_BLIGHT', 'TOM_MITES'),
        isNull,
      );
      expect(
        await knowledge.distinction('TOM_EARLY_BLIGHT', 'TOM_EARLY_BLIGHT'),
        isNull,
      );
    });
  });

  group('a bad stored value', () {
    Future<List<Passage>> symptoms() => knowledge.passages(
      subjectId: 'TOM_EARLY_BLIGHT',
      crop: Crop.tomato,
      sections: [GuidanceSection.symptoms],
      limit: 3,
    );

    final badPassages = <String, String>{
      'a missing source': "UPDATE passage SET source_id = 'gone'",
      'an empty body': "UPDATE passage SET body = ''",
      'a date that is not one': "UPDATE source SET retrieved_at = 'yesterday'",
      'a date without a zone':
          "UPDATE source SET retrieved_at = '2026-08-25T00:00:00'",
      'a bad source hash': "UPDATE source SET sha256 = 'abc'",
    };
    for (final MapEntry(key: name, value: sql) in badPassages.entries) {
      test('such as $name makes passages corrupt', () async {
        await openPack(sql: [sql]);

        expect(symptoms(), throwsPort(PortErrorCode.corrupt));
      });
    }

    final badSubjects = <String, String>{
      'a flag that is not 0 or 1': 'UPDATE subject SET is_pest = 2',
      'an unknown crop': "UPDATE subject SET crop = 'rice'",
      'a name that is not text': "UPDATE subject SET display_name = X'00'",
      'a name that is not UTF-8':
          "UPDATE subject SET display_name = CAST(X'ff' AS TEXT)",
      'a name that is too long':
          "UPDATE subject SET display_name = '${'x' * 4097}'",
    };
    for (final MapEntry(key: name, value: sql) in badSubjects.entries) {
      test('such as $name makes a subject corrupt', () async {
        await openPack(sql: [sql]);

        expect(
          knowledge.subjectForVisualLabel('Tomato___Early_blight'),
          throwsPort(PortErrorCode.corrupt),
        );
      });
    }

    test('such as a self-distinction makes it corrupt', () async {
      await openPack(
        sql: [
          'INSERT INTO distinction VALUES '
              "('TOM_MITES', 'TOM_MITES', 'Synthetic.', 'ontology')",
        ],
      );

      expect(
        knowledge.distinction('TOM_MITES', 'TOM_MITES'),
        throwsPort(PortErrorCode.corrupt),
      );
    });
  });

  test('a query the pack cannot run is unavailable', () async {
    await openPack(sql: ['ALTER TABLE distinction RENAME text TO other']);

    expect(
      knowledge.distinction('TOM_EARLY_BLIGHT', 'TOM_LATE_BLIGHT'),
      throwsPort(PortErrorCode.unavailable),
    );
  });

  test('every method is unavailable once the pack is closed', () async {
    await openPack();
    pack.close();

    final unavailable = throwsPort(PortErrorCode.unavailable);
    expect(knowledge.packInfo(), unavailable);
    expect(resolveTomato(''), unavailable);
    expect(resolveTomato('early blight'), unavailable);
    expect(
      knowledge.subjectForVisualLabel('Tomato___Early_blight'),
      unavailable,
    );
    expect(
      knowledge.passages(
        subjectId: 'TOM_EARLY_BLIGHT',
        crop: Crop.tomato,
        sections: [GuidanceSection.symptoms],
        limit: 1,
      ),
      unavailable,
    );
    expect(knowledge.distinction('a', 'b'), unavailable);
  });

  test('reports the pack it reads', () async {
    await openPack();

    expect((await knowledge.packInfo()).packVersion, '0.0.1');
  });
}
