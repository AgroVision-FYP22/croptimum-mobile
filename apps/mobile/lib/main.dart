import 'package:croptimum_device_runtime/croptimum_device_runtime.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app/android_resource_source.dart';
import 'app/croptimum_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final monitor = defaultTargetPlatform == TargetPlatform.android
      ? DeviceResourceMonitor(
          const AndroidResourceSource(),
          onSourceError: (error, stack) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stack,
                library: 'Croptimum device runtime',
              ),
            );
          },
        )
      : null;
  runApp(CroptimumApp(resourceMonitor: monitor));
}
