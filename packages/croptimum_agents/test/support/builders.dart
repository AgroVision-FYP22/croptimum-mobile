import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/fake_clock.dart';

final DateTime snapshotDate = DateTime.utc(2025, 6, 30);

PackInfo makePack({
  ReviewStatus reviewStatus = ReviewStatus.reviewed,
  String packVersion = '0.1.0',
  String kbVersion = 'kb-2025-06',
}) => PackInfo(
  packId: 'croptimum.disease',
  packVersion: packVersion,
  kbVersion: kbVersion,
  reviewStatus: reviewStatus,
);

Subject subject({
  String id = 'TOM_EARLY_BLIGHT',
  Crop crop = Crop.tomato,
  String name = 'Early blight',
  bool isPest = false,
  bool isHealthy = false,
}) => Subject(
  subjectId: id,
  crop: crop,
  displayName: name,
  isPest: isPest,
  isHealthy: isHealthy,
  hasVisualClass: true,
);

Source source({String id = 'doa-tomato'}) => Source(
  sourceId: id,
  title: 'Tomato guide',
  publisher: 'Test publisher',
  url: 'https://example.test/tomato',
  version: '2025',
  sha256: 'a' * 64,
  retrievedAt: snapshotDate,
);

Passage passage(
  String id, {
  GuidanceSection section = GuidanceSection.symptoms,
  String? body,
  String subjectId = 'TOM_EARLY_BLIGHT',
  Crop crop = Crop.tomato,
}) => Passage(
  passageId: id,
  subjectId: subjectId,
  crop: crop,
  section: section,
  body: body ?? 'Text of $id.',
  source: source(),
);

/// A lookup request; pass `null` for a port to leave it out.
TaskRequest lookupRequest({
  String? topic = 'early blight',
  String? crop = 'tomato',
  String? aspect,
  String op = 'disease.lookup',
  Map<String, TaskInput> extra = const {},
}) => TaskRequest(
  correlation: Correlation(
    turnId: 'turn-1',
    revision: 1,
    taskId: 't1',
    attempt: 1,
    requestId: 'req-1',
    op: op,
    site: ExecutionSite.local,
    implId: 'disease.lookup.local.v1',
  ),
  inputs: {
    if (topic != null) 'topic': TextInput(topic),
    if (crop != null) 'crop': TextInput(crop),
    if (aspect != null) 'aspect': TextInput(aspect),
    ...extra,
  },
  deadlineAt: DateTime.utc(2026, 12, 15, 10),
  locale: 'en',
);

/// An execution context a test can cancel and whose clock it controls.
final class TestContext {
  TestContext({Duration budget = const Duration(seconds: 5)})
    : clock = FakeClock() {
    context = ExecutionContext(
      deadline: Deadline.after(budget, clock),
      cancellation: _cancellation.token,
      clock: clock,
    );
  }

  final FakeClock clock;
  final CancellationSource _cancellation = CancellationSource();
  late final ExecutionContext context;

  void cancel() => _cancellation.cancel();
}

/// Fails unless [result] survives a trip through JSON, which re-runs the
/// contract rules, including that every claim cites evidence in the result.
TaskResult expectContractValid(TaskResult result) {
  final decoded = TaskResult.fromJson(result.toJson(), diseasePayloadDecoders);
  expect(decoded.toJson(), result.toJson());
  return decoded;
}

/// The wire names of a result's gaps and error, for short assertions.
String summary(TaskResult result) =>
    '${result.status.wireName}/${result.error?.code.wireName ?? '-'}';
