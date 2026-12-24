package org.croptimum.croptimum_mobile;

import android.app.Activity;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Local debug-only substitute used when -PincludePestBundle=false. */
final class PestChannel {
    private final MethodChannel channel;

    PestChannel(Activity activity, BinaryMessenger messenger, PhotoChannel photos) {
        channel = new MethodChannel(messenger, "croptimum/pest");
        channel.setMethodCallHandler((call, reply) -> {
            if ("available".equals(call.method)) {
                reply.success(false);
            } else {
                reply.error("unavailable", "Pest analysis is disabled in this debug build.", null);
            }
        });
    }

    void close() {
        channel.setMethodCallHandler(null);
    }
}
