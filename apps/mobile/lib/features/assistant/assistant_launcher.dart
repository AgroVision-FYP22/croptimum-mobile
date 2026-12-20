import 'package:flutter/material.dart';

import '../../app/assistant_turn.dart';
import 'assistant_controller.dart';
import 'assistant_screen.dart';

/// Opens the assistant once its service (store, agents) is ready, and shows
/// why if it cannot be opened.
class AssistantLauncher extends StatefulWidget {
  const AssistantLauncher({required this.service, this.pickPhoto, super.key});

  final Future<AssistantTurnService> service;
  final PhotoPicker? pickPhoto;

  @override
  State<AssistantLauncher> createState() => _AssistantLauncherState();
}

class _AssistantLauncherState extends State<AssistantLauncher> {
  AssistantController? _controller;

  @override
  void dispose() {
    _controller?.service.setChatOpen(false);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AssistantTurnService>(
      future: widget.service,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Ask Croptimum')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'The assistant could not be started (${snapshot.error}).',
                  key: const Key('assistant-start-error'),
                ),
              ),
            ),
          );
        }
        final service = snapshot.data;
        if (service == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Ask Croptimum')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        final controller = _controller ??= AssistantController(
          service: service..setChatOpen(true),
          pickPhoto: widget.pickPhoto,
        );
        return AssistantScreen(controller: controller);
      },
    );
  }
}
