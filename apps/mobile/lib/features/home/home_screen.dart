import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    required this.openAssistant,
    required this.openPest,
    required this.openOrchestratorSimulator,
    super.key,
  });

  final Widget Function() openAssistant;
  final Widget Function() openPest;
  final Widget Function() openOrchestratorSimulator;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Croptimum')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: const Text('Orchestrator simulator'),
                subtitle: const Text(
                  'Inspect planning, validation, task execution, and state updates.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => openOrchestratorSimulator(),
                  ),
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.chat_outlined),
                title: const Text('Ask Croptimum'),
                subtitle: const Text(
                  'Ask about the weather, or send a photo of a pest.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => openAssistant()),
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.pest_control),
                title: const Text('Pest analysis'),
                subtitle: const Text(
                  'Identify a pest from a photo or search offline profiles.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => openPest())),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
