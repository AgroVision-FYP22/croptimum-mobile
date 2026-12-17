package org.croptimum.croptimum_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var resourceBridge: AndroidResourceBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        resourceBridge = AndroidResourceBridge(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        resourceBridge?.close()
        resourceBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
