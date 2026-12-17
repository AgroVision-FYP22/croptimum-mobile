package org.croptimum.croptimum_mobile;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtSession;
import android.content.ContentResolver;
import android.graphics.Bitmap;
import android.graphics.ColorSpace;
import android.graphics.ImageDecoder;
import android.net.Uri;
import android.util.Half;
import java.io.DataInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

final class PestVision {
    private static final int SIZE = 224;
    private static final int DIMENSION = 768;
    private static final int REFERENCES_PER_CLASS = 15;
    private static final int REFERENCES = PestAssets.CLASSES * REFERENCES_PER_CLASS;
    private static final float[] MEAN = {.485f, .456f, .406f};
    private static final float[] STD = {.229f, .224f, .225f};

    static final class UnsuitablePhoto extends IOException {}

    static Map<String, Object> classify(ContentResolver resolver, Uri uri, PestAssets assets) throws Exception {
        FloatBuffer input = preprocess(resolver, uri);
        OrtEnvironment env = OrtEnvironment.getEnvironment();
        float[] logits;
        float[] embedding;
        try (OrtSession.SessionOptions options = new OrtSession.SessionOptions()) {
            options.setIntraOpNumThreads(2);
            options.setInterOpNumThreads(1);
            options.addConfigEntry("session.intra_op.allow_spinning", "0");
            try (OrtSession model = env.createSession(assets.materialize("vision.onnx").getPath(), options);
                 OnnxTensor tensor = OnnxTensor.createTensor(env, input, new long[]{1, 3, SIZE, SIZE});
                 OrtSession.Result output = model.run(Collections.singletonMap("image", tensor))) {
                logits = ((float[][]) output.get("logits").get().getValue())[0];
                embedding = ((float[][]) output.get("embedding").get().getValue())[0];
            }
        }
        // The model session can be released before searching or loading knowledge.
        return verify(assets, logits, embedding);
    }

    private static FloatBuffer preprocess(ContentResolver resolver, Uri uri) throws IOException {
        Bitmap bitmap;
        try {
            bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri), (decoder, info, source) -> {
                if (Math.min(info.getSize().getWidth(), info.getSize().getHeight()) < 48)
                    throw new IllegalArgumentException("Image too small");
                decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
                decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB));
                decoder.setTargetSize(SIZE, SIZE);
            });
        } catch (ImageDecoder.DecodeException | IllegalArgumentException e) {
            throw new UnsuitablePhoto();
        }
        int[] pixels = new int[SIZE * SIZE];
        try {
            bitmap.getPixels(pixels, 0, SIZE, 0, 0, SIZE, SIZE);
        } finally {
            bitmap.recycle();
        }
        double sum = 0;
        double squares = 0;
        for (int pixel : pixels) {
            int green = (pixel >>> 8) & 255;
            sum += green;
            squares += green * green;
        }
        double average = sum / pixels.length;
        if (squares / pixels.length - average * average < 4) throw new UnsuitablePhoto();
        FloatBuffer input = ByteBuffer.allocateDirect(pixels.length * 3 * Float.BYTES)
                .order(ByteOrder.nativeOrder()).asFloatBuffer();
        for (int channel = 0; channel < 3; channel++) {
            for (int pixel : pixels) {
                int value = (pixel >>> (16 - 8 * channel)) & 255;
                input.put((value / 255f - MEAN[channel]) / STD[channel]);
            }
        }
        input.flip();
        return input;
    }

    private static Map<String, Object> verify(PestAssets assets, float[] logits, float[] embedding) throws Exception {
        if (logits.length != PestAssets.CLASSES || embedding.length != DIMENSION)
            throw new IOException("Unexpected model shape");
        float[] scores = new float[3];
        int[] ids = new int[3];
        Arrays.fill(scores, Float.NEGATIVE_INFINITY);
        for (int i = 0; i < logits.length; i++) insert(scores, ids, logits[i], assets.order[i]);

        double total = 0;
        double length = 0;
        for (float logit : logits) total += Math.exp(logit - scores[0]);
        for (float value : embedding) length += value * value;
        if (!(length > 0) || !Double.isFinite(total + length)) throw new IOException("Invalid vision output");
        float scale = (float) (1 / Math.sqrt(length));
        for (int i = 0; i < embedding.length; i++) embedding[i] *= scale;

        byte[] bank = new byte[REFERENCES * DIMENSION * Short.BYTES];
        try (DataInputStream in = new DataInputStream(assets.open("references.f16"))) {
            in.readFully(bank);
            if (in.read() != -1) throw new IOException("Invalid reference bank size");
        }
        ByteBuffer buffer = ByteBuffer.wrap(bank).order(ByteOrder.LITTLE_ENDIAN);
        float[] similarities = new float[10];
        int[] nearest = new int[10];
        Arrays.fill(similarities, Float.NEGATIVE_INFINITY);
        for (int row = 0; row < REFERENCES; row++) {
            float dot = 0;
            float norm = 0;
            for (float component : embedding) {
                float point = Half.toFloat(buffer.getShort());
                dot += component * point;
                norm += point * point;
            }
            if (!(norm > 0) || !Float.isFinite(norm)) throw new IOException("Invalid reference vector");
            insert(similarities, nearest, (float) (dot / Math.sqrt(norm)), row / REFERENCES_PER_CLASS);
        }
        int agreement = 0;
        for (int id : nearest) if (id == ids[0]) agreement++;
        List<Map<String, Object>> candidates = new ArrayList<>();
        for (int i = 0; i < ids.length; i++) {
            PestAssets.Taxon taxon = assets.taxa.get(ids[i]);
            Map<String, Object> candidate = new HashMap<>();
            candidate.put("id", ids[i]);
            candidate.put("label", taxon.label());
            candidate.put("groupOnly", taxon.group());
            candidate.put("score", Math.exp(scores[i] - scores[0]) / total);
            candidates.add(candidate);
        }
        Map<String, Object> result = new HashMap<>();
        result.put("candidates", candidates);
        result.put("closestClassId", nearest[0]);
        result.put("similarity", (double) similarities[0]);
        result.put("agreement", agreement);
        return result;
    }

    private static void insert(float[] values, int[] ids, float value, int id) {
        int index = values.length - 1;
        if (value <= values[index]) return;
        while (index > 0 && value > values[index - 1]) {
            values[index] = values[index - 1];
            ids[index] = ids[index - 1];
            index--;
        }
        values[index] = value;
        ids[index] = id;
    }
}
