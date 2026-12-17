package org.croptimum.croptimum_mobile;

import android.database.Cursor;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.sqlite.database.sqlite.SQLiteDatabase;

final class PestKnowledge {
    private static final Pattern WORD = Pattern.compile("[a-z0-9]{3,32}");
    private static final String STOP = " what which how and can does this pest insect from the about are for ";

    static Map<String, Object> search(PestAssets assets, int id, String question) throws Exception {
        System.loadLibrary("sqliteX");
        SQLiteDatabase db = SQLiteDatabase.openDatabase(
                assets.materialize("documents.sqlite").getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try {
            return retrieve(db, assets, id, question);
        } finally {
            db.close();
        }
    }

    private static Map<String, Object> retrieve(SQLiteDatabase db, PestAssets assets, int id, String question)
            throws Exception {
        String label = assets.taxa.get(id).label();
        String source;
        String markdown;
        try (Cursor row = db.rawQuery("SELECT label,source,markdown FROM documents WHERE id=?",
                new String[]{Integer.toString(id)})) {
            if (!row.moveToFirst()) return null;
            if (!label.equals(row.getString(0))) throw new IOException("Pest document ID mismatch");
            source = row.getString(1);
            markdown = row.getString(2);
        }
        String expression = expression(id, question);
        List<Map<String, Object>> passages = new ArrayList<>();
        if (expression != null) {
            String sql = "SELECT rowid, pest, heading, body FROM passages WHERE passages MATCH ? "
                    + "ORDER BY bm25(passages,0.0,6.0,1.0),rowid LIMIT 2";
            try (Cursor rows = db.rawQuery(sql, new String[]{expression})) {
                while (rows.moveToNext()) {
                    String heading = rows.getString(2);
                    String body = rows.getString(3);
                    if (!rows.getString(1).equals("pest" + id) || !markdown.contains("## " + heading))
                        throw new IOException("Passage outside selected pest document");
                    int end = body.offsetByCodePoints(0, Math.min(420, body.codePointCount(0, body.length())));
                    Map<String, Object> passage = new HashMap<>();
                    passage.put("id", rows.getInt(0));
                    passage.put("section", heading);
                    passage.put("text", body.substring(0, end));
                    passages.add(passage);
                }
            }
        }
        Map<String, Object> result = new HashMap<>();
        result.put("classId", id);
        result.put("label", label);
        result.put("document", source);
        result.put("packVersion", assets.hash("documents.sqlite"));
        result.put("passages", passages);
        return result;
    }

    private static String expression(int id, String question) {
        if (question.trim().isEmpty()) question = "identity description";
        LinkedHashSet<String> terms = new LinkedHashSet<>();
        Matcher matcher = WORD.matcher(question.toLowerCase(Locale.ROOT));
        while (terms.size() < 12 && matcher.find()) {
            String word = matcher.group();
            if (!STOP.contains(" " + word + " ")) terms.add("\"" + word + "\"");
        }
        if (terms.isEmpty()) return null;
        return "pest : \"pest" + id + "\" AND {heading body} : (" + String.join(" OR ", terms) + ")";
    }
}
