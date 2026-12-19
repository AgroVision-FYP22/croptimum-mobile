import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    required this.openPest,
    this.openOrchestratorSimulator,
    super.key,
  });

  final Widget Function() openPest;

  /// Debug/profile-only developer tool. `null` hides the tile (release
  /// builds), so the scripted-backend simulator is never offered to users.
  final Widget Function()? openOrchestratorSimulator;

  @override
  Widget build(BuildContext context) {
    final openSimulator = openOrchestratorSimulator;
    return Scaffold(
      appBar: AppBar(title: const Text('Croptimum')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (openSimulator != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.account_tree_outlined),
                  title: const Text('Orchestrator simulator'),
                  subtitle: const Text(
                    'Inspect planning, validation, task execution, and state updates.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => openSimulator()),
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
