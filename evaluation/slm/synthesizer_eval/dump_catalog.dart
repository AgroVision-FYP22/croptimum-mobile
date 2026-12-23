import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/src/synthesis/message_catalog.dart';

/// Prints the shipped English messages as JSON, so that the examples are
/// worded by the app's own templates.
void main() => stdout.write(jsonEncode(messageCatalogs['en']!.messages));
