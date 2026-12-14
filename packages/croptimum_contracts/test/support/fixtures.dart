import 'dart:convert';
import 'dart:io';

/// A golden fixture, freshly parsed so a test may change it.
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name.json').readAsStringSync())
        as Map<String, Object?>;

/// What [json] looks like after being sent as text.
Map<String, Object?> wire(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

/// The object nested under [key].
Map<String, Object?> child(Map<String, Object?> json, String key) =>
    json[key]! as Map<String, Object?>;
