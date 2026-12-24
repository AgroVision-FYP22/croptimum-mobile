package org.croptimum.croptimum_mobile;

import android.app.Activity;
import android.net.Uri;
import android.os.Build;
import android.util.Log;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

final class PestChannel {
    private final Activity activity;
    private final PhotoChannel photos;
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private boolean running;
    private PestAssets assets;

    PestChannel(Activity activity, BinaryMessenger messenger, PhotoChannel photos) {
        this.activity = activity;
        this.photos = photos;
        channel = new MethodChannel(messenger, "croptimum/pest");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result reply) {
        if ("available".equals(call.method)) {
            reply.success(Build.VERSION.SDK_INT >= 28);
            return;
        }
        if (Build.VERSION.SDK_INT < 28) {
            reply.error("unavailable", "Pest analysis requires Android 9 or later", null);
            return;
        }
        if (running) {
            reply.error("busy", "A pest operation is already running", null);
            return;
        }
        Uri selected = "classify".equals(call.method) ? photos.find(call.argument("reference")) : null;
        if ("classify".equals(call.method) && selected == null) {
            reply.error("unsuitable_photo", "Select a photo again", null);
            return;
        }
        running = true;
        worker.execute(() -> {
            try {
                if (assets == null) assets = new PestAssets(activity.getApplicationContext());
                Object result = run(call, selected);
                activity.runOnUiThread(() -> {
                    running = false;
                    reply.success(result);
                });
            } catch (PestVision.UnsuitablePhoto e) {
                fail(reply, "unsuitable_photo");
            } catch (Exception | LinkageError | OutOfMemoryError e) {
                Log.w("CroptimumPest", "Pest operation failed: " + e.getClass().getSimpleName());
                fail(reply, "failed");
            }
        });
    }

    private Object run(MethodCall call, Uri selected) throws Exception {
        if ("classify".equals(call.method)) {
            return PestVision.classify(activity.getContentResolver(), selected, assets);
        }
        String question = call.argument("question");
        if (question == null || question.length() > 240) throw new IllegalArgumentException("Question length");
        if ("findByClass".equals(call.method)) {
            Integer id = call.argument("id");
            if (id == null || id < 0 || id >= PestAssets.CLASSES) throw new IllegalArgumentException("Class ID");
            return PestKnowledge.search(assets, id, question);
        }
        if ("findByName".equals(call.method)) {
            String name = call.argument("name");
            if (name == null || name.length() > 100) throw new IllegalArgumentException("Pest name");
            int id = assets.identifyName(name);
            Map<String, Object> result = new HashMap<>();
            result.put("nameFound", id >= 0);
            result.put("evidence", id >= 0 ? PestKnowledge.search(assets, id, question) : null);
            return result;
        }
        throw new IllegalArgumentException("Unknown pest operation");
    }

    private void fail(MethodChannel.Result reply, String code) {
        activity.runOnUiThread(() -> {
            running = false;
            reply.error(code, null, null);
        });
    }

    void close() {
        channel.setMethodCallHandler(null);
        worker.shutdown();
    }
}
