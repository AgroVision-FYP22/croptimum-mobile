typedef SlmActivity = ({bool chatOpen, bool turnActive});

/// Return the delay before unloading, or null to keep weights resident.
abstract interface class SlmResidencyPolicy {
  Duration? idleDelay(SlmActivity activity);
}

final class ChatSlmResidency implements SlmResidencyPolicy {
  const ChatSlmResidency({required this.gracePeriod});

  final Duration gracePeriod;

  @override
  Duration? idleDelay(SlmActivity activity) =>
      activity.chatOpen || activity.turnActive ? null : gracePeriod;
}
