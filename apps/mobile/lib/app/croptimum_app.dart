import 'dart:async';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../features/account/account_screen.dart';
import '../features/assistant/assistant_launcher.dart';
import '../features/home/home_screen.dart';
import '../features/orchestrator_simulator/orchestrator_simulator_screen.dart';
import 'android_photos.dart';
import 'assistant_composition.dart';
import 'assistant_turn.dart';
import 'cloud_access.dart';

class CroptimumApp extends StatefulWidget {
  const CroptimumApp({
    super.key,
    this.resourceMonitor,
    this.assistantFactory,
    this.pickPhoto,
    this.account,
    this.cloud,
  });

  final DeviceResourceMonitor? resourceMonitor;

  /// Builds the assistant's service. The default opens the durable store in
  /// the app's documents folder; tests give their own.
  final Future<AssistantTurnService> Function()? assistantFactory;

  /// Picks a photo for the assistant. The default uses the Android picker.
  final Future<String?> Function()? pickPhoto;

  /// The farmer's sign-in, or null when the app has no backend.
  final AccountSession? account;

  /// The cloud tasks may run in, or null when the app has no backend.
  final CloudAccess? cloud;

  @override
  State<CroptimumApp> createState() => _CroptimumAppState();
}

class _CroptimumAppState extends State<CroptimumApp> {
  AppLifecycleListener? _resourceLifecycle;

  /// Created on first use and kept, so the store is opened only once.
  late final Future<AssistantTurnService> _assistant =
      (widget.assistantFactory ??
      () => createAssistantService(
        monitor: widget.resourceMonitor,
        cloud: widget.cloud,
      ))();

  @override
  void initState() {
    super.initState();
    final account = widget.account;
    if (account != null) unawaited(account.restore());
    if (widget.resourceMonitor != null) {
      _resourceLifecycle = AppLifecycleListener(onResume: _sampleResources);
      _sampleResources();
    }
  }

  void _sampleResources() {
    final monitor = widget.resourceMonitor;
    if (monitor == null) return;
    unawaited(
      monitor.refresh({
        ResourceSignal.memory,
        ResourceSignal.power,
        ResourceSignal.thermal,
        ResourceSignal.connectivity,
        ResourceSignal.storage,
      }, maxAge: Duration.zero),
    );
  }

  @override
  void dispose() {
    _resourceLifecycle?.dispose();
    unawaited(widget.resourceMonitor?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return MaterialApp(
      title: 'Croptimum',
      theme: ThemeData(colorSchemeSeed: Colors.green),
      home: HomeScreen(
        openAccount: account == null
            ? null
            : () => AccountScreen(
                session: account,
                settings: widget.cloud?.settings,
              ),
        openAssistant: () => AssistantLauncher(
          service: _assistant,
          pickPhoto: widget.pickPhoto ?? AndroidPhotos().pick,
        ),
        // The simulator uses a scripted test backend: offer it only outside
        // release builds. `kReleaseMode` is a compile-time constant, so the
        // closure (and the simulator code it references) is tree-shaken.
        openOrchestratorSimulator: kReleaseMode
            ? null
            : () => OrchestratorSimulatorScreen(
                resourceMonitor: widget.resourceMonitor,
              ),
      ),
    );
  }
}
