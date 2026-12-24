import '../domain/crop.dart';
import '../domain/disease/guidance_section.dart';
import '../json/field_rules.dart';

/// Disease ontology and reference guidance. Implemented in croptimum_knowledge.
///
/// Every method throws `PortException` when the pack can't be used.
abstract interface class DiseaseKnowledge {
  /// Pack identity, for evidence and logs.
  Future<PackInfo> packInfo();

  /// Matches a disease name or alias for a crop.
  Future<SubjectResolution> resolve(String topic, Crop crop);

  /// The subject a classifier label maps to, or null if unmapped.
  Future<Subject?> subjectForVisualLabel(String visualLabel);

  /// Passages for one subject, in the order of [sections], then in the pack's
  /// order within each section; at most [limit].
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  });

  /// The written difference between two subjects, or null if none exists.
  Future<Distinction?> distinction(String subjectA, String subjectB);

  /// The spray table rows for one subject, in the order of the book; empty when
  /// the book has none.
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  });
}

/// Whether an expert has checked the pack's text.
enum ReviewStatus {
  /// Checked.
  reviewed('reviewed'),

  /// Not yet checked.
  unreviewed('unreviewed');

  const ReviewStatus(this.wireName);

  /// Name used in the pack.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ReviewStatus fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}

/// Identity of the knowledge pack in use.
final class PackInfo {
  /// Creates a pack identity.
  PackInfo({
    required this.packId,
    required this.packVersion,
    required this.kbVersion,
    required this.reviewStatus,
  }) {
    checkString(packId, 'packId');
    checkString(packVersion, 'packVersion');
    checkString(kbVersion, 'kbVersion');
  }

  /// Which pack this is.
  final String packId;

  /// Version of the pack build.
  final String packVersion;

  /// Version of the knowledge the pack was built from.
  final String kbVersion;

  /// Whether the text has been checked.
  final ReviewStatus reviewStatus;
}

/// A disease, pest or healthy class the pack knows.
final class Subject {
  /// Creates a subject.
  Subject({
    required this.subjectId,
    required this.crop,
    required this.displayName,
    required this.isPest,
    required this.isHealthy,
    required this.hasVisualClass,
  }) {
    checkString(subjectId, 'subjectId');
    checkString(displayName, 'displayName');
  }

  /// Identifies the subject.
  final String subjectId;

  /// The crop it affects.
  final Crop crop;

  /// Name to show the user.
  final String displayName;

  /// Whether it is a pest rather than a disease.
  final bool isPest;

  /// Whether it is the healthy class of its crop.
  final bool isHealthy;

  /// Whether the classifier can recognise it.
  final bool hasVisualClass;
}

/// What a name typed by the user turned out to mean.
sealed class SubjectResolution {
  const SubjectResolution();
}

/// The name means exactly one subject.
final class Resolved extends SubjectResolution {
  /// Wraps the match.
  const Resolved(this.subject);

  /// The subject meant.
  final Subject subject;
}

/// The name could mean several subjects.
final class Ambiguous extends SubjectResolution {
  /// Takes two to five different subjects, best first.
  Ambiguous(List<Subject> subjects) : subjects = List.unmodifiable(subjects) {
    checkSize(
      this.subjects.length,
      'subjects',
      min: minSubjects,
      max: maxSubjects,
    );
    if (hasRepeats([for (final subject in this.subjects) subject.subjectId])) {
      throw ArgumentError('subjects must not repeat');
    }
  }

  /// Fewest matches that are ambiguous.
  static const int minSubjects = 2;

  /// Most matches offered.
  static const int maxSubjects = 5;

  /// The possible meanings.
  final List<Subject> subjects;
}

/// No subject matches the name.
final class NotFound extends SubjectResolution {
  /// Creates the empty outcome.
  const NotFound();
}

/// Where a piece of text comes from.
final class Source {
  /// Creates a provenance record.
  Source({
    required this.sourceId,
    required this.title,
    required this.publisher,
    required this.url,
    required this.version,
    required this.sha256,
    required this.retrievedAt,
  }) {
    checkString(sourceId, 'sourceId');
    checkString(title, 'title');
    checkString(publisher, 'publisher');
    checkString(url, 'url');
    checkString(version, 'version');
    checkString(sha256, 'sha256', pattern: sha256Pattern);
    checkTimestamp(retrievedAt, 'retrievedAt');
  }

  /// Identifies the source.
  final String sourceId;

  /// Title of the document.
  final String title;

  /// Who published it.
  final String publisher;

  /// Where it was published.
  final String url;

  /// Version of the source used.
  final String version;

  /// Lowercase hexadecimal digest of the source content.
  final String sha256;

  /// When it was fetched, in UTC.
  final DateTime retrievedAt;
}

/// One piece of guidance text about a subject.
final class Passage {
  /// Creates a passage with its provenance.
  Passage({
    required this.passageId,
    required this.subjectId,
    required this.crop,
    required this.section,
    required this.body,
    required this.source,
  }) {
    checkString(passageId, 'passageId');
    checkString(subjectId, 'subjectId');
    checkNotEmpty(body, 'body');
  }

  /// Identifies the passage in the pack.
  final String passageId;

  /// The subject it is about.
  final String subjectId;

  /// The crop it applies to.
  final Crop crop;

  /// Which part of the guidance it is.
  final GuidanceSection section;

  /// The text, which may be longer than a claim allows.
  final String body;

  /// Where the text comes from.
  final Source source;
}

/// One product of an official spray table. Every value is copied word for word
/// and none is ever computed, converted or rounded.
final class Treatment {
  /// Creates a row with its provenance.
  Treatment({
    required this.subjectId,
    required this.crop,
    required this.product,
    required List<String> actives,
    required this.source,
    this.dilutionPer16L,
    this.dilutionOrTreatment,
    this.rate,
    this.intervalDays,
    this.preHarvestDays,
    this.remarks,
    this.vectorOf,
  }) : actives = List.unmodifiable(actives) {
    checkString(subjectId, 'subjectId');
    checkString(product, 'product');
    checkSize(this.actives.length, 'actives', min: 1, max: 10);
  }

  /// The subject it is listed for.
  final String subjectId;

  /// The crop it is listed for.
  final Crop crop;

  /// The product, with its strength and formulation.
  final String product;

  /// The names of its active ingredients.
  final List<String> actives;

  /// Amount for each 16 litres of water.
  final String? dilutionPer16L;

  /// How it is used when it is not sprayed, such as a seed treatment.
  final String? dilutionOrTreatment;

  /// Amount for a use that is not a spray, with its own unit.
  final String? rate;

  /// Days between two applications.
  final String? intervalDays;

  /// Days to wait between the last application and the harvest.
  final String? preHarvestDays;

  /// The book's notes, which hold limits on use.
  final String? remarks;

  /// The virus, when the product acts on the insect that spreads it.
  final String? vectorOf;

  /// Where the row comes from.
  final Source source;
}

/// How two easily confused subjects differ.
final class Distinction {
  /// Creates a distinction between two different subjects, with its provenance.
  Distinction({
    required this.subjectA,
    required this.subjectB,
    required this.text,
    required this.source,
  }) {
    checkString(subjectA, 'subjectA');
    checkString(subjectB, 'subjectB');
    if (subjectA == subjectB) {
      throw ArgumentError('subjectA and subjectB must differ');
    }
    checkNotEmpty(text, 'text');
  }

  /// One of the two subjects.
  final String subjectA;

  /// The other subject.
  final String subjectB;

  /// The difference in words.
  final String text;

  /// Where the text comes from.
  final Source source;
}
