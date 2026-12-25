import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    required this.openAssistant,
    this.openOrchestratorSimulator,
    this.openAccount,
    super.key,
  });

  final Widget Function() openAssistant;

  /// Debug/profile-only developer tool. `null` hides the tile (release
  /// builds), so the scripted-backend simulator is never offered to users.
  final Widget Function()? openOrchestratorSimulator;

  /// Null hides the account button, as when the app has no backend.
  final Widget Function()? openAccount;

  @override
  Widget build(BuildContext context) {
    final openSimulator = openOrchestratorSimulator;
    final account = openAccount;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Croptimum'),
        actions: [
          if (account != null)
            IconButton(
              icon: const Icon(Icons.account_circle_outlined),
              tooltip: 'Account',
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => account())),
            ),
        ],
      ),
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
                leading: const Icon(Icons.chat_outlined),
                title: const Text('Ask Croptimum'),
                subtitle: const Text(
                  'Ask about the weather, or send a photo of a leaf.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => openAssistant()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
