/// Why placement is being asked again (methodology A6.1).
enum ReplanTrigger {
  /// The plan was accepted or a dependency completed.
  tasksReady('tasks_ready'),

  /// A task completed, failed, timed out or was abandoned.
  taskOutcome('task_outcome'),

  /// Connectivity or link quality changed.
  linkChange('link_change'),

  /// Heat, battery, charger or memory changed meaningfully.
  deviceChange('device_change'),

  /// The Judge asked for a revision.
  judgeRevise('judge_revise'),

  /// A local result's confidence was too low.
  escalation('escalation');

  const ReplanTrigger(this.wireName);

  /// Name used in JSON.
  final String wireName;
}
