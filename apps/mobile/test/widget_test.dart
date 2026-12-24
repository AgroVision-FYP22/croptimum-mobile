import 'package:croptimum_agents/croptimum_agents.dart' show PestAgent;
import 'package:croptimum_mobile/app/croptimum_app.dart';
import 'package:croptimum_mobile/features/home/home_screen.dart';
import 'package:croptimum_mobile/features/pest/android_pest_services.dart';
import 'package:croptimum_mobile/features/pest/pest_controller.dart';
import 'package:croptimum_mobile/features/pest/pest_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _pestChannel = MethodChannel('croptimum/pest');
const _photoChannel = MethodChannel('croptimum/photo');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    for (final channel in [_pestChannel, _photoChannel]) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('reports an unsupported Android device', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _pestChannel,
      (call) async => false,
    );
    await tester.pumpWidget(_pestApp());
    await tester.pumpAndSettle();

    expect(
      find.text('Offline pest analysis is unavailable on this device.'),
      findsOneWidget,
    );
  });

  testWidgets('hides the simulator tile when no simulator is offered', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(openAssistant: () => const SizedBox())),
    );

    expect(find.text('Orchestrator simulator'), findsNothing);
    expect(find.text('Pest analysis'), findsNothing);
  });

  testWidgets('offers the simulator tile in non-release builds', (
    tester,
  ) async {
    await tester.pumpWidget(const CroptimumApp());

    expect(find.text('Orchestrator simulator'), findsOneWidget);
  });

  testWidgets('opens and runs the orchestrator simulator', (tester) async {
    await tester.pumpWidget(const CroptimumApp());
    await tester.tap(find.text('Orchestrator simulator'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text(
        'Edge (phone-owned) • Scripted Planner • Simulated local workers',
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.textContaining('2 GB RSS'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('2 GB RSS'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Run simulation'),
      -300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Run simulation'));
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.pump(const Duration(milliseconds: 250));
      if (find.text('Workflow completed').evaluate().isNotEmpty ||
          find.text('Run did not complete').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.scrollUntilVisible(
      find.text('Workflow completed'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Workflow completed'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('SIMULATED RESULT'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('SIMULATED RESULT'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Live Planner output'),
      -300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('weather.forecast'), findsWidgets);
  });

  testWidgets('photo and named lookup reach the pest agent', (tester) async {
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_pestChannel, (
      call,
    ) async {
      calls.add(call.method);
      switch (call.method) {
        case 'available':
          return true;
        case 'classify':
          expect(call.arguments['reference'], 'local-photo');
          return _prediction();
        case 'findByClass':
          expect(call.arguments, {'id': 18, 'question': 'seedling damage'});
          return _evidence();
        case 'findByName':
          expect(call.arguments['name'], 'black cutworm');
          return {'nameFound': true, 'evidence': _evidence()};
      }
      throw MissingPluginException();
    });
    _pickPhotos(binding);
    await tester.pumpWidget(_pestApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a local photo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'seedling damage');
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(find.text('Likely pest'), findsOneWidget);
    expect(find.text('black cutworm'), findsOneWidget);
    expect(find.text('Damage & Symptoms'), findsOneWidget);
    expect(find.text('Offline profile'), findsOneWidget);

    await tester.tap(find.text('Pest name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'black cutworm');
    await tester.tap(find.text('Search offline profiles'));
    await tester.pumpAndSettle();
    expect(find.text('Damage & Symptoms'), findsOneWidget);
    expect(calls, ['available', 'classify', 'findByClass', 'findByName']);
  });

  testWidgets('an uncertain photo does not request profile evidence', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_pestChannel, (
      call,
    ) async {
      switch (call.method) {
        case 'available':
          return true;
        case 'classify':
          return _prediction(votes: 5);
      }
      fail('Unexpected call ${call.method}');
    });
    _pickPhotos(binding);
    await tester.pumpWidget(_pestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Choose a local photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Identification uncertain'), findsOneWidget);
    expect(find.textContaining('Possible matches'), findsOneWidget);
  });
}

/// The pest screen on its own: the app no longer opens it.
Widget _pestApp() {
  const device = AndroidPestServices();
  return MaterialApp(
    home: PestScreen(
      controller: PestController(device, const PestAgent(device, device)),
    ),
  );
}

void _pickPhotos(TestWidgetsFlutterBinding binding) =>
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _photoChannel,
      (call) async => call.method == 'pick' ? 'local-photo' : null,
    );

Map<String, Object> _prediction({int votes = 7}) => {
  'candidates': [
    {'id': 18, 'label': 'black cutworm', 'groupOnly': false, 'score': .89},
    {'id': 20, 'label': 'yellow cutworm', 'groupOnly': false, 'score': .06},
    {
      'id': 1,
      'label': 'rice leaf caterpillar',
      'groupOnly': false,
      'score': .04,
    },
  ],
  'closestClassId': 18,
  'similarity': .60,
  'agreement': votes,
};

Map<String, Object> _evidence() => {
  'classId': 18,
  'label': 'black cutworm',
  'document': 'black_cutworm.md',
  'packVersion': List.filled(64, 'a').join(),
  'passages': [
    {
      'id': 14,
      'section': 'Damage & Symptoms',
      'text': 'Look for clipped seedlings.',
    },
  ],
};
