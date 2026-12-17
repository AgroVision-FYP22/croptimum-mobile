import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({required this.openPest, super.key});

  final Widget Function() openPest;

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
