package org.croptimum.croptimum_mobile

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var resourceBridge: AndroidResourceBridge? = null
    private var pestChannel: PestChannel? = null
    private var slmChannel: SlmChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        pestChannel = PestChannel(this, messenger)
        resourceBridge = AndroidResourceBridge(applicationContext, messenger)
        slmChannel = SlmChannel(applicationContext, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        resourceBridge?.close()
        resourceBridge = null
        pestChannel?.close()
        pestChannel = null
        slmChannel?.close()
        slmChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (pestChannel?.onActivityResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
