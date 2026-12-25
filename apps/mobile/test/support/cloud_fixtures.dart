import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/execution_settings_store.dart';

import 'assistant_fixtures.dart';

/// Fakes for running tasks in the cloud: settings, sign-in, the server and the
/// phone's disease guide.

const cloudAddress = 'https://cloud.example.test';

const doseLine =
    'Mancozeb 75% WG. Mix in 16 litres of water: 32 g. Days to wait before '
    'harvest: 7.';

UserExecutionSettings cloudOn({bool location = true, bool photos = true}) =>
    UserExecutionSettings(
      preference: ModePreference.hybrid,
      sharingPolicy: SharingPolicy(
        allowLocation: location,
        allowPhotoUpload: photos,
      ),
    );

class MemorySettings implements ExecutionSettingsStore {
  MemorySettings([UserExecutionSettings? settings])
    : value = settings ?? UserExecutionSettings();

  UserExecutionSettings value;

  @override
  Future<UserExecutionSettings> read() async => value;

  @override
  Future<void> write(UserExecutionSettings settings) async => value = settings;
}

class MemoryTokens implements TokenStore {
  MemoryTokens([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String refreshToken) async => value = refreshToken;

  @override
  Future<void> clear() async => value = null;
}

/// A request the server received: a task, or a blackboard to write up.
class CloudCall {
  CloudCall(this.request, this.body, this.cancel);

  /// The JSON part of the request.
  final Map<String, Object?> request;

  /// Everything sent, photos included.
  final List<int> body;
  final Future<void>? cancel;

  Map<String, Object?> get correlation =>
      request['correlation']! as Map<String, Object?>;
  String get op => correlation['op']! as String;
}

typedef CloudStep = FutureOr<HttpReply> Function(CloudCall call);

/// Answers sign-in calls, each task with [onTask] and each finalization with
/// [onFinalize]. Unless told otherwise it leaves the writing to the phone.
class FakeCloud {
  FakeCloud([this.onTask = cloudOk]);

  CloudStep onTask;
  CloudStep onFinalize = (call) => cannotWrite(call, 'incompatible');

  /// Today's server has no route for plans.
  CloudStep onPlan = (_) => jsonReply(const {}, status: 404);
  final List<CloudCall> plans = [];
  final List<CloudCall> tasks = [];
  final List<CloudCall> finalizations = [];

  /// Task attempts, not counting a request sent again.
  int get attempts =>
      {for (final t in tasks) t.correlation['requestId']}.length;

  Future<HttpReply> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    Future<void>? cancel,
  }) async {
    if (uri.path.startsWith('/auth/')) {
      return jsonReply({
        'access_token': 'fake-access',
        'refresh_token': 'fake-refresh',
      });
    }
    final call = CloudCall(_json(body), body, cancel);
    if (uri.path == '/edge/finalizations') {
      finalizations.add(call);
      return onFinalize(call);
    }
    if (uri.path == '/edge/plans') {
      plans.add(call);
      return onPlan(call);
    }
    tasks.add(call);
    return onTask(call);
  }

  static Map<String, Object?> _json(List<int> body) {
    var text = latin1.decode(body);
    // The first part of a multipart body is the request.
    if (text.startsWith('--')) {
      final start = text.indexOf('\r\n\r\n') + 4;
      text = text.substring(start, text.indexOf('\r\n--', start));
    }
    return jsonDecode(utf8.decode(latin1.encode(text))) as Map<String, Object?>;
  }
}

HttpReply jsonReply(Object? body, {int status = 200}) => HttpReply(
  statusCode: status,
  body: utf8.encode(jsonEncode(body)),
  headers: const {},
);

HttpReply cloudOk(CloudCall call) => jsonReply(
  call.op == 'weather.forecast' ? weatherReply(call) : diseaseReply(call),
);

/// A reply to a finalization with the given decision or error.
HttpReply _finalized(CloudCall call, Map<String, Object?> content) =>
    jsonReply({
      'v': 1,
      'turnId': call.request['turnId'],
      'revision': call.request['revision'],
      'requestId': call.request['requestId'],
      'taskIdsToRevise': <String>[],
      'citations': <Object>[],
      'partial': false,
      'producedAt': _now(),
      'implementationVersion': 'finalizer-1',
      ...content,
    });

HttpReply writes(
  CloudCall call,
  String text, {
  List<Map<String, Object?>> citations = const [],
  bool partial = false,
}) => _finalized(call, {
  'decision': 'pass',
  'finalText': text,
  'citations': citations,
  'partial': partial,
});

HttpReply revises(CloudCall call, List<String> taskIds) =>
    _finalized(call, {'decision': 'revise', 'taskIdsToRevise': taskIds});

HttpReply abstains(CloudCall call, String reason) =>
    _finalized(call, {'decision': 'abstain', 'safeReason': reason});

/// A reply to a request for a draft only.
HttpReply drafts(CloudCall call, String text, {String? cited}) => _finalized(
  call,
  {'unjudgedDraft': text, 'unjudgedDraftCited': cited ?? text},
);

/// A reply to a request for a ruling only.
HttpReply rules(CloudCall call, {required bool pass, String? text}) =>
    _finalized(call, {
      if (pass) ...{
        'decision': 'pass',
        'finalText': text ?? call.request['draft'],
      } else ...{
        'decision': 'abstain',
        'safeReason': 'No answer could be approved.',
      },
      'judgeNote': pass ? 'APPROVED: ok' : 'REJECTED: a fact is missing',
    });

HttpReply cannotWrite(CloudCall call, String code, [String? field]) =>
    _finalized(call, {
      'error': {'code': code, 'field': ?field},
    });

/// A reply to a request for a plan, with what the server made of it.
HttpReply plansReply(CloudCall call, Map<String, Object?> content) =>
    jsonReply({
      'v': 1,
      'turnId': call.request['turnId'],
      'revision': call.request['revision'],
      'requestId': call.request['requestId'],
      'producedAt': _now(),
      'implementationVersion': 'planner-1',
      ...content,
    });

Map<String, Object?> planTask(
  String id,
  String op,
  String question, {
  List<String> dependsOn = const [],
}) => {'id': id, 'op': op, 'question': question, 'dependsOn': dependsOn};

/// The server writes times to the millisecond.
String _now() => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().millisecondsSinceEpoch,
  isUtc: true,
).toIso8601String();

Map<String, Object?> _reply(
  CloudCall call, {
  required List<Map<String, Object?>> findings,
  required List<Map<String, Object?>> evidence,
}) => {
  'correlation': call.correlation,
  'status': 'ok',
  'findings': findings,
  'evidence': evidence,
  'gaps': <String>[],
  'producedAt': _now(),
  'implementationVersion': 'server-1',
};

Map<String, Object?> weatherReply(CloudCall call) {
  final date = tomorrow;
  final now = _now();
  return {
    ..._reply(
      call,
      findings: [
        _finding(
          'F1',
          'forecast',
          'Weather',
          'Forecast for $date: rain 12.3 mm, chance of rain 80%, strongest '
              'wind 9 km/h.',
        ),
      ],
      evidence: [
        {
          'id': 'E1',
          'sourceId': 'open-meteo',
          'sourceVersion': 'v1',
          'kind': 'forecast',
          'locator': 'forecast $date',
          'retrievedAt': now,
          'issuedAt': now,
          'validUntil': '${date}T18:30:00.000Z',
          'freshness': 'dated',
        },
      ],
    ),
    'payloadType': 'Forecast',
    'payload': {
      'date': date,
      'utcOffsetSeconds': 19800,
      'rainTenthsMm': 123,
      'minTenthsC': 220,
      'maxTenthsC': 301,
    },
  };
}

/// Findings only, as the server answers for a disease.
Map<String, Object?> diseaseReply(CloudCall call) => _reply(
  call,
  findings: [
    _finding(
      'F1',
      'control',
      'early blight',
      'Remove the lower leaves that touch the soil.',
    ),
    _finding(
      'F2',
      'chemical_control',
      'early blight',
      doseLine,
      safety: 'dose',
    ),
  ],
  evidence: [
    {
      'id': 'E1',
      'sourceId': 'cloud-diseases',
      'sourceVersion': 'cloud-1',
      'kind': 'document',
      'locator': 'early blight',
      'retrievedAt': _now(),
      'freshness': 'unknown',
    },
  ],
);

Map<String, Object?> _finding(
  String id,
  String kind,
  String subject,
  String text, {
  String safety = 'none',
}) => {
  'id': id,
  'kind': kind,
  'importance': 'essential',
  'safety': safety,
  'subject': subject,
  'text': text,
  'values': <Object>[],
  'evidenceIds': ['E1'],
};

/// A small JPEG whose EXIF block holds a place.
final photoWithPlace = Uint8List.fromList([
  0xff, 0xd8,
  0xff, 0xe1, 0, 16, ...latin1.encode('Exif\u0000\u0000GPS 7.29'), //
  0xff, 0xdb, 0, 4, 1, 2,
  0xff, 0xda, 0, 4, 3, 4,
  5, 6, 7,
  0xff, 0xd9,
]);

const guidePassage = 'Water at the base of the plant in the morning.';

final _guideDate = DateTime.utc(2026, 2, 3);

/// A photo check that sees early blight, or fails with [error].
class OneLabelAnalyzer implements LeafImageAnalyzer {
  OneLabelAnalyzer({this.error});

  final Object? error;

  static const _label = 'Tomato___Early_blight';

  @override
  Future<VisionCoverage> coverage() async => VisionCoverage(
    modelId: 'test-model',
    modelVersion: '1',
    labelsByCrop: {
      Crop.tomato: [_label],
    },
  );

  @override
  Future<ImageAssessment> assess(
    ArtifactRef photo, {
    required Duration timeout,
  }) async => ImageAssessment(quality: ImageQuality.ok);

  @override
  Future<List<LabelScore>> classify(
    ArtifactRef photo,
    Crop crop, {
    required Duration timeout,
  }) async {
    if (error case final error?) throw error;
    return [LabelScore(visualLabel: _label, score: 0.97)];
  }
}

/// A guide with one page about early blight of tomato, and a spray for it when
/// [withProduct].
class OnePageGuide implements DiseaseKnowledge {
  OnePageGuide({this.withProduct = false});

  final bool withProduct;

  static final _subject = Subject(
    subjectId: 'TOM_EARLY_BLIGHT',
    crop: Crop.tomato,
    displayName: 'Early blight',
    isPest: false,
    isHealthy: false,
    hasVisualClass: true,
  );

  @override
  Future<PackInfo> packInfo() async => PackInfo(
    packId: 'croptimum.disease',
    packVersion: '2026.12.1',
    kbVersion: 'kb-1',
    reviewStatus: ReviewStatus.reviewed,
  );

  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) async =>
      Resolved(_subject);

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) async => _subject;

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) async => [
    Passage(
      passageId: 'p1',
      subjectId: _subject.subjectId,
      crop: Crop.tomato,
      section: sections.first,
      body: guidePassage,
      source: Source(
        sourceId: 'doa-tomato',
        title: 'Tomato guide',
        publisher: 'Test publisher',
        url: 'https://example.test/tomato',
        version: '2025',
        sha256: 'a' * 64,
        retrievedAt: _guideDate,
      ),
    ),
  ];

  @override
  Future<Distinction?> distinction(String subjectA, String subjectB) async =>
      null;

  @override
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  }) async => [
    if (withProduct)
      Treatment(
        subjectId: _subject.subjectId,
        crop: Crop.tomato,
        product: 'Mancozeb 75% WG',
        actives: const ['mancozeb'],
        dilutionPer16L: '32 g',
        preHarvestDays: '7',
        source: Source(
          sourceId: 'book',
          title: 'Pesticide book',
          publisher: 'Test publisher',
          url: 'https://example.test/book',
          version: '2025',
          sha256: 'b' * 64,
          retrievedAt: _guideDate,
        ),
      ),
  ];
}

/// Thrown by a server that drops the connection.
Never dropConnection(CloudCall call) =>
    throw const SocketException('connection lost');
