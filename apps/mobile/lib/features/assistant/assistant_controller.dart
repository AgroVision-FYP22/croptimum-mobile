import 'package:flutter/foundation.dart';

import '../../app/assistant_turn.dart';

/// Picks a photo and returns its stable reference, or null if none was
/// chosen. The screen never handles the photo's bytes.
typedef PhotoPicker = Future<String?> Function();

enum AssistantPhase { idle, running, done }

/// Holds the state of the assistant screen. It asks the turn service; it does
/// not run agents, models or storage itself.
class AssistantController extends ChangeNotifier {
  AssistantController({required this.service, this.pickPhoto});

  final AssistantTurnService service;

  /// Null when the device cannot pick a photo.
  final PhotoPicker? pickPhoto;

  AssistantPhase phase = AssistantPhase.idle;
  String locale = 'en-LK';
  String? photoReference;
  String? pickedDate;
  List<AssistantTask> tasks = const [];
  AssistantAnswer? answer;
  String? error;
  bool _disposed = false;

  bool get isRunning => phase == AssistantPhase.running;

  void setLocale(String value) {
    if (locale == value) return;
    locale = value;
    _notify();
  }

  void setPickedDate(String? value) {
    pickedDate = value;
    _notify();
  }

  Future<void> attachPhoto() async {
    final picker = pickPhoto;
    if (picker == null || isRunning) return;
    try {
      final reference = await picker();
      if (reference != null) {
        photoReference = reference;
        _notify();
      }
    } on Exception catch (e) {
      error = 'The photo could not be attached ($e).';
      _notify();
    }
  }

  void clearPhoto() {
    photoReference = null;
    _notify();
  }

  Future<void> ask(String question) async {
    if (isRunning) return;
    if (question.trim().isEmpty && photoReference == null) return;
    phase = AssistantPhase.running;
    tasks = const [];
    answer = null;
    error = null;
    _notify();
    try {
      final result = await service.ask(
        AssistantRequest(
          question: question,
          locale: locale,
          pickedDate: pickedDate,
          photoReference: photoReference,
        ),
        onUpdate: (update) {
          tasks = update;
          _notify();
        },
      );
      answer = result;
      if (result.tasks.isNotEmpty) tasks = result.tasks;
    } on Object catch (e) {
      // A programming or storage error is shown, never turned into an answer.
      error = 'The question could not be answered ($e).';
    } finally {
      phase = AssistantPhase.done;
      _notify();
    }
  }

  Future<void> cancel() => service.cancel();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
