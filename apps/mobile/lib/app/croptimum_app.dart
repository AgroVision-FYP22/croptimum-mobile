import 'package:flutter/material.dart';

import '../features/home/home_screen.dart';

class CroptimumApp extends StatelessWidget {
  const CroptimumApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Croptimum',
      theme: ThemeData(colorSchemeSeed: Colors.green),
      home: const HomeScreen(),
    );
  }
}
