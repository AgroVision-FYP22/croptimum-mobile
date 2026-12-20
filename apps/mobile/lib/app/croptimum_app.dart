import 'dart:async';

import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../features/home/home_screen.dart';
import '../features/orchestrator_simulator/orchestrator_simulator_screen.dart';
import '../features/pest/android_pest_services.dart';
import '../features/pest/pest_controller.dart';
import '../features/pest/pest_screen.dart';

class CroptimumApp extends StatefulWidget {
  const CroptimumApp({super.key, this.resourceMonitor});

  final DeviceResourceMonitor? resourceMonitor;

  @override
  State<CroptimumApp> createState() => _CroptimumAppState();
}

class _CroptimumAppState extends State<CroptimumApp> {
  AppLifecycleListener? _resourceLifecycle;

  @override
  void initState() {
    super.initState();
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
    return MaterialApp(
      title: 'Croptimum',
      theme: ThemeData(colorSchemeSeed: Colors.green),
      home: HomeScreen(
        // The simulator uses a scripted test backend: offer it only outside
        // release builds. `kReleaseMode` is a compile-time constant, so the
        // closure (and the simulator code it references) is tree-shaken.
        openOrchestratorSimulator: kReleaseMode
            ? null
            : () => OrchestratorSimulatorScreen(
                resourceMonitor: widget.resourceMonitor,
              ),
        openPest: () {
          const device = AndroidPestServices();
          return PestScreen(
            controller: PestController(device, const PestAgent(device, device)),
          );
        },
      ),
    );
  }
}
