import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:flutter/material.dart';

import '../features/home/home_screen.dart';
import '../features/pest/android_pest_services.dart';
import '../features/pest/pest_controller.dart';
import '../features/pest/pest_screen.dart';

class CroptimumApp extends StatelessWidget {
  const CroptimumApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Croptimum',
      theme: ThemeData(colorSchemeSeed: Colors.green),
      home: HomeScreen(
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
