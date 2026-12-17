package org.croptimum.croptimum_mobile;

import android.content.Context;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONObject;

final class PestAssets {
    static final int CLASSES = 102;
    final record Taxon(String label, boolean group, String scientificName) {}
    final List<Taxon> taxa = new ArrayList<>();
    final int[] order = new int[CLASSES];
    private final Context app;
    private final JSONObject hashes;

    PestAssets(Context app) throws Exception {
        this.app = app;
        hashes = new JSONObject(text("hashes.json"));
        JSONArray catalog = new JSONArray(text("catalog.json"));
        String[] indices = text("order.txt").trim().split("\\s+");
        if (catalog.length() != CLASSES || indices.length != CLASSES) throw new IOException("Invalid pest catalog");
        boolean[] seen = new boolean[CLASSES];
        for (int i = 0; i < CLASSES; i++) {
            JSONObject row = catalog.getJSONObject(i);
            taxa.add(new Taxon(row.getString("label"), row.getBoolean("group"), row.getString("scientificName")));
            int id = Integer.parseInt(indices[i]);
            if (id < 0 || id >= CLASSES || seen[id]) throw new IOException("Invalid pest class order");
            seen[id] = true;
            order[i] = id;
        }
    }

    InputStream open(String name) throws IOException { return app.getAssets().open("pest/" + name); }

    String hash(String name) throws Exception {
        String hash = hashes.getString(name);
        if (!hash.matches("[a-f0-9]{64}")) throw new IOException("Invalid pest asset hash");
        return hash;
    }

    private String text(String name) throws IOException {
        try (InputStream in = open(name); java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream()) {
            byte[] bytes = new byte[4096];
            int read;
            while ((read = in.read(bytes)) != -1) out.write(bytes, 0, read);
            return out.toString(StandardCharsets.UTF_8.name());
        }
    }

    File materialize(String name) throws Exception {
        File dir = new File(app.getNoBackupFilesDir(), "pest");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Cannot create pest asset directory");
        File dest = new File(dir, name + "-" + hash(name));
        if (dest.isFile()) return dest;
        File temp = File.createTempFile(name, ".partial", dir);
        try {
            try (InputStream in = open(name); OutputStream out = Files.newOutputStream(temp.toPath())) {
                byte[] bytes = new byte[65536];
                int read;
                while ((read = in.read(bytes)) != -1) out.write(bytes, 0, read);
            }
            Files.move(temp.toPath(), dest.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(temp.toPath());
        }
        return dest;
    }

    static String normalize(String label) {
        return label.toLowerCase(Locale.ROOT).replaceAll("[^\\p{L}\\p{N}]+", " ").trim();
    }

    int identifyName(String name) {
        String normalized = normalize(name);
        if (normalized.isEmpty()) return -1;
        int match = -1;
        for (int i = 0; i < taxa.size(); i++) {
            Taxon taxon = taxa.get(i);
            if (!normalized.equals(normalize(taxon.label())) &&
                !normalized.equals(normalize(taxon.scientificName()))) continue;
            if (match >= 0) return -1;
            match = i;
        }
        return match;
    }
}
