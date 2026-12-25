import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/disease_files.dart';
import 'package:croptimum_mobile/app/placement_observations.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/crop_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';
import 'support/cloud_fixtures.dart';

/// One question against a real backend: one cloud weather task and one cloud
/// finalization. It is skipped unless the address is in the environment.
///
///     CROPTIMUM_LIVE_BACKEND=http://127.0.0.1:8000 \
///     CROPTIMUM_LIVE_EMAIL=... CROPTIMUM_LIVE_PASSWORD=... \
///     flutter test test/live_backend_test.dart
///
/// `CROPTIMUM_LIVE_QUESTION` asks another question. Use a throwaway account that has accepted the terms and AI processing. The
/// place is the middle of Kandy, not anyone's own.
void main() {
  final environment = Platform.environment;
  final address = environment['CROPTIMUM_LIVE_BACKEND'] ?? '';

  test(
    'a real backend runs a forecast and writes the answer',
    () async {
      final email = environment['CROPTIMUM_LIVE_EMAIL'];
      final password = environment['CROPTIMUM_LIVE_PASSWORD'];
      if (email == null || password == null) {
        fail('Set CROPTIMUM_LIVE_EMAIL and CROPTIMUM_LIVE_PASSWORD.');
      }
      final cloud = createCloudAccess(
        address,
        store: MemoryTokens(),
        settings: MemorySettings(cloudOn(photos: false)),
      );
      if (cloud == null) fail('The address must be https or on this machine.');
      await cloud.session.signIn(email: email, password: password);
      await cloud.session.loadProfile();
      expect(
        cloud.session.state,
        AccountState.signedIn,
        reason: 'the account must have accepted the current terms',
      );

      final directory = Directory.systemTemp.createTempSync('croptimum_live_');
      final weather = FakeWeatherHttp();
      final registrations = appRegistrations(
        disease: DiseaseServices(
          knowledge: OnePageGuide(),
          diagnostics: const NoDiagnostics(),
        ),
        httpGet: weather.get,
      );
      final store = await openWorkflowStore(
        path: '${directory.path}${Platform.pathSeparator}workflow.db',
        registrations: registrations,
      );
      addTearDown(() async {
        await store.close();
        directory.deleteSync(recursive: true);
        await cloud.session.signOut();
      });
      final service = AssistantTurnService(
        registrations: registrations,
        store: store,
        inputBuilder: TurnInputBuilder(
          dates: TurnDateReader(),
          locations: TurnLocationResolver(phone: FakePhone(kandy)),
          cropNames: diseaseCropNames,
        ),
        cloud: cloud,
        observations: const FixedPlacementObservations(networkConnected: true),
      );

      final answer = await service.ask(
        AssistantRequest(
          question:
              environment['CROPTIMUM_LIVE_QUESTION'] ??
              'Will it rain tomorrow?',
        ),
      );

      final tasks = [
        for (final task in answer.tasks)
          '${task.operation} ${task.site?.name}: ${task.summary}',
      ];
      final why = '${answer.status.name} ${answer.notice} $tasks';
      // The reply is what a person wants to read after a live run.
      debugPrint('$why\n${answer.text}');
      expect(answer.tasks, isNotEmpty, reason: why);
      expect(
        answer.tasks.map((task) => task.site),
        everyElement(ExecutionSite.cloud),
        reason: why,
      );
      expect(answer.answeredBy, ExecutionSite.cloud, reason: why);
      expect(answer.text, isNotEmpty, reason: why);
    },
    skip: address.isEmpty ? 'CROPTIMUM_LIVE_BACKEND is not set' : false,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
