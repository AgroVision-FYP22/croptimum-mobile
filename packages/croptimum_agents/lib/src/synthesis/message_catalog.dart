import 'catalog_en.dart';
import 'catalog_si.dart';
import 'catalog_ta.dart';
import 'constants.dart';

/// The wording for one language: message keys with `{name}` placeholders.
class MessageCatalog {
  const MessageCatalog({
    required this.language,
    required this.reviewed,
    required this.messages,
  });

  final String language;

  /// False until a native speaker has checked the wording.
  final bool reviewed;
  final Map<String, String> messages;

  /// Fills in the message for [key].
  ///
  /// Throws [StateError] for an unknown key or a placeholder with no value:
  /// both are programming errors, never data errors.
  String render(String key, Map<String, String> args) {
    final template = messages[key];
    if (template == null) {
      throw StateError('No "$key" message in the $language catalog.');
    }
    return template.replaceAllMapped(_placeholder, (match) {
      final value = args[match.group(1)!];
      if (value == null) {
        throw StateError('"$key" needs a value for {${match.group(1)}}.');
      }
      return value;
    });
  }

  /// The placeholder names in the message for [key].
  Set<String> placeholders(String key) => {
    for (final match in _placeholder.allMatches(messages[key] ?? ''))
      match.group(1)!,
  };
}

final _placeholder = RegExp(r'\{([a-zA-Z]+)\}');

const messageCatalogs = <String, MessageCatalog>{
  'en': englishCatalog,
  'si': sinhalaCatalog,
  'ta': tamilCatalog,
};

/// The catalog language for a locale tag such as `si-LK`, and whether English
/// had to stand in because the language has no catalog.
({String language, bool fellBack}) languageOf(String locale) {
  final tag = locale.split(RegExp('[-_]')).first.toLowerCase();
  return messageCatalogs.containsKey(tag)
      ? (language: tag, fellBack: false)
      : (language: defaultLanguage, fellBack: true);
}
