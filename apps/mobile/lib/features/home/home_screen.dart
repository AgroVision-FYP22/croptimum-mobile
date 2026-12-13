import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Croptimum')),
      body: const SafeArea(
        minimum: EdgeInsets.all(24),
        child: Center(
          child: Text('Crop analysis is unavailable in this build.'),
        ),
      ),
    );
  }
}
