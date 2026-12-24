# The Pest bundle's libraries look these classes, their fields and their methods
# up by name from native code, and neither AAR ships rules of its own. Without
# Pest the rules match nothing.
-keep class ai.onnxruntime.** { *; }
-keep class org.sqlite.database.** { *; }
