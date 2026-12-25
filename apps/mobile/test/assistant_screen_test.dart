import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart'
    show ExecutionSite, JudgeDecision;
import 'package:croptimum_mobile/app/answer_sites.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/croptimum_app.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_mobile/features/assistant/answer_test_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';

/// The assistant screen over the real turn service. The store is in memory,
/// and the network and the phone are fakes.
void main() {
  Future<AssistantTurnService> service({
    FakePhone? phone,
    bool choosesSites = false,
  }) async {
    final http = FakeWeatherHttp();
    final registrations = defaultRegistrations(
      weather: WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(get: http.get),
      ),
    );
    return AssistantTurnService(
      registrations: registrations,
      store: await DurableWorkflowStateStore.open(
        journal: InMemoryWorkflowJournal(),
        values: ValueCodecs.standard(extra: codecsFrom(registrations)),
      ),
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(),
        locations: TurnLocationResolver(phone: phone),
      ),
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 10),
      choosesSites: choosesSites,
    );
  }

  Future<void> open(
    WidgetTester tester, {
    required Future<AssistantTurnService> Function() factory,
    Future<String?> Function()? pickPhoto,
  }) async {
    await tester.pumpWidget(
      CroptimumApp(assistantFactory: factory, pickPhoto: pickPhoto),
    );
    await tester.tap(find.text('Ask Croptimum'));
    await tester.pumpAndSettle();
  }

  /// The service works on the real clock, so give it real time.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(finder, findsOneWidget);
  }

  Future<void> ask(WidgetTester tester, String question) async {
    await tester.enterText(
      find.byKey(const Key('assistant-question')),
      question,
    );
    await tester.tap(find.byKey(const Key('assistant-ask')));
    await tester.pump();
  }

  testWidgets('is on the home screen next to the simulator', (tester) async {
    await tester.pumpWidget(const CroptimumApp());

    expect(find.text('Orchestrator simulator'), findsOneWidget);
    expect(find.text('Ask Croptimum'), findsOneWidget);
  });

  testWidgets('a developer build chooses both sites or neither', (
    tester,
  ) async {
    // Tall enough for the list to build the card below the answer.
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    late AssistantTurnService made;
    await tester.runAsync(
      () async =>
          made = await service(phone: FakePhone(kandy), choosesSites: true),
    );
    await open(tester, factory: () async => made);
    Set<ExecutionSite?> selected(String name) => tester
        .widget<SegmentedButton<ExecutionSite?>>(find.byKey(Key('site-$name')))
        .selected;
    Finder option(String name, String label) => find.descendant(
      of: find.byKey(Key('site-$name')),
      matching: find.text(label),
    );
    expect(selected('synthesizer'), {null});

    await tester.tap(option('synthesizer', 'Cloud'));
    await tester.pump();
    expect(selected('judge'), {ExecutionSite.local});
    await tester.tap(option('judge', 'Auto'));
    await tester.pump();
    expect(selected('synthesizer'), {null});

    // There is no cloud here, so the chosen Judge cannot run.
    await tester.tap(option('synthesizer', 'Cloud'));
    await tester.pump();
    await ask(tester, 'Will it rain tomorrow?');
    await waitFor(tester, find.byKey(const Key('answer-test')));

    expect(find.textContaining('UNAVAILABLE'), findsOneWidget);
    expect(find.textContaining('Synthesizer (Cloud)'), findsOneWidget);
  });

  testWidgets('other builds have no choice of sites', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(() async => made = await service());
    await open(tester, factory: () async => made);

    expect(find.byKey(const Key('answer-sites')), findsNothing);
  });

  testWidgets('a refused draft is marked as not an answer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnswerTestCard(
            AnswerTest(
              (writer: ExecutionSite.local, judge: ExecutionSite.cloud),
              AnswerTestEnd.refusedByJudge,
              draft: 'Some words.',
              verdict: JudgeDecision.abstain,
              judgeReason: 'REJECTED: a fact is missing',
              judgeRead: 'the answer alone',
            ),
          ),
        ),
      ),
    );

    for (final text in [
      'Synthesizer: Phone   Judge: Cloud',
      'REFUSED by the Judge. Only the facts are shown.',
      "Judge's verdict: ABSTAIN",
      'Reason: REJECTED: a fact is missing',
      'Draft, NOT an approved answer',
      'Some words.',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('shows the answer first, with the tasks folded below it', (
    tester,
  ) async {
    late AssistantTurnService made;
    await tester.runAsync(
      () async => made = await service(phone: FakePhone(kandy)),
    );
    await open(tester, factory: () async => made);

    await ask(tester, 'Will it rain tomorrow?');
    await waitFor(tester, find.byKey(const Key('assistant-answer')));

    final workings = find.text('How this was worked out');
    expect(find.byKey(const Key('task-t1')), findsNothing);
    expect(find.text('Planned by keywords'), findsNothing);
    expect(
      tester.getTopLeft(workings).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('assistant-answer'))).dy,
      ),
    );

    await tester.ensureVisible(workings);
    await tester.pumpAndSettle();
    await tester.tap(workings);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-t1')), findsOneWidget);
    expect(
      find.text('weather.forecast'),
      findsNothing,
      reason: 'shown with the id',
    );
    expect(find.text('t1 · weather.forecast'), findsOneWidget);
    // Once above the facts of the answer, and once above the task.
    expect(find.text('Weather'), findsNWidgets(2));
    expect(find.text('succeeded'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(
      find.textContaining('Forecast rain for $tomorrow: 3.2 mm.'),
      findsWidgets,
    );
    expect(find.text('Planned by keywords'), findsOneWidget);
  });

  testWidgets('asks the farmer when the place is unknown', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(
      () async => made = await service(phone: FakePhone(null)),
    );
    await open(tester, factory: () async => made);

    await ask(tester, 'Will it rain tomorrow?');
    await waitFor(tester, find.byKey(const Key('assistant-answer')));

    expect(find.textContaining('Where is the field?'), findsOneWidget);
    expect(find.byKey(const Key('task-t1')), findsNothing);
  });

  testWidgets('a question can be asked in Sinhala', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(
      () async => made = await service(phone: FakePhone(kandy)),
    );
    await open(tester, factory: () async => made);

    await tester.tap(find.text('සිංහල'));
    await tester.pump();
    await ask(tester, 'හෙට වැස්සද');
    await waitFor(tester, find.byKey(const Key('assistant-answer')));

    expect(find.textContaining(tomorrow), findsWidgets);
    expect(find.textContaining('Forecast rain'), findsNothing);
  });

  testWidgets('does nothing for an empty question', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(
      () async => made = await service(phone: FakePhone(kandy)),
    );
    await open(tester, factory: () async => made);

    await tester.tap(find.byKey(const Key('assistant-ask')));
    await tester.pump();

    expect(find.byKey(const Key('assistant-answer')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('a photo can be attached and removed', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(() async => made = await service());
    await open(
      tester,
      factory: () async => made,
      pickPhoto: () async => 'file:///photos/1.jpg',
    );

    await tester.tap(find.byKey(const Key('assistant-attach')));
    await tester.pump();
    expect(find.text('Photo attached'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(find.byKey(const Key('assistant-attach')), findsOneWidget);
  });

  testWidgets('a day can be chosen on the picker', (tester) async {
    late AssistantTurnService made;
    await tester.runAsync(
      () async => made = await service(phone: FakePhone(kandy)),
    );
    await open(tester, factory: () async => made);

    await tester.tap(find.byKey(const Key('assistant-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('assistant-picked-date')), findsOneWidget);
  });

  testWidgets('shows why the assistant could not start', (tester) async {
    await open(
      tester,
      factory: () async => throw StateError('the store is locked'),
    );

    expect(find.byKey(const Key('assistant-start-error')), findsOneWidget);
    expect(find.textContaining('the store is locked'), findsOneWidget);
  });
}
