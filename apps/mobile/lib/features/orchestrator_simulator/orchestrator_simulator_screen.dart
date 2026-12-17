import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter/material.dart';

import 'simulator_controller.dart';

class OrchestratorSimulatorScreen extends StatefulWidget {
  const OrchestratorSimulatorScreen({this.resourceMonitor, super.key});

  final ResourceMonitor? resourceMonitor;

  @override
  State<OrchestratorSimulatorScreen> createState() =>
      _OrchestratorSimulatorScreenState();
}

class _OrchestratorSimulatorScreenState
    extends State<OrchestratorSimulatorScreen> {
  late final OrchestratorSimulatorController _controller;
  late final TextEditingController _questionController;

  @override
  void initState() {
    super.initState();
    _questionController = TextEditingController(
      text: 'Can I prepare my tomato field tomorrow if rain is expected?',
    );
    _controller = OrchestratorSimulatorController(
      resourceMonitor: widget.resourceMonitor,
      readProcessRssBytes: widget.resourceMonitor == null
          ? null
          : _readProcessRssBytes,
    )..addListener(_refresh);
  }

  Future<int?> _readProcessRssBytes() async {
    final monitor = widget.resourceMonitor;
    if (monitor == null) return null;
    try {
      final snapshot = await monitor.refresh({
        ResourceSignal.memory,
      }, maxAge: Duration.zero);
      return snapshot.memory.value?.processRssBytes;
    } catch (_) {
      return null;
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_refresh)
      ..dispose();
    _questionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final running = _controller.isRunning;
    return Scaffold(
      appBar: AppBar(title: const Text('Orchestrator Simulator')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Scenario',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Edge (phone-owned) • Scripted Planner • Simulated local workers',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _questionController,
                      enabled: !running,
                      onChanged: (value) => _controller.question = value,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Farmer request',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: running
                              ? _controller.cancel
                              : _controller.isWaiting
                              ? _controller.retryWaitingPlacement
                              : _controller.run,
                          icon: Icon(running ? Icons.stop : Icons.play_arrow),
                          label: Text(
                            running
                                ? 'Cancel run'
                                : _controller.isWaiting
                                ? 'Retry placement'
                                : 'Run simulation',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: running ? null : _controller.reset,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Reset'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_controller.isWaiting)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: const ListTile(
                  leading: Icon(Icons.hourglass_top),
                  title: Text('Placement is waiting for resources'),
                  subtitle: Text(
                    'The plan and Blackboard state are retained. Retry placement to refresh observations and continue when the device is ready.',
                  ),
                ),
              ),
            _runInformationCard(context),
            _plannerOutputCard(context),
            _memoryCard(context),
            if (_controller.tasks.isNotEmpty) _taskCard(context),
            if (_controller.finalAnswer != null)
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Simulated workflow answer',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(_controller.finalAnswer!),
                    ],
                  ),
                ),
              ),
            if (_controller.failure case final error?)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Run did not complete'),
                  subtitle: Text(
                    _controller.failureDetail == null
                        ? error
                        : '$error\n${_controller.failureDetail}',
                  ),
                ),
              ),
            Text(
              'Execution trace',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Newest event first · timestamps use this device’s local time.',
            ),
            const SizedBox(height: 8),
            if (_controller.trace.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('Ready to simulate'),
                  subtitle: Text(
                    'Planner output and specialist results are scripted.',
                  ),
                ),
              )
            else
              for (final item in _controller.trace.reversed)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.account_tree_outlined),
                    title: Text(item.title),
                    subtitle: Text(item.detail),
                    trailing: Text(_time(item.at)),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _runInformationCard(BuildContext context) => Card(
    child: ExpansionTile(
      leading: const Icon(Icons.info_outline),
      title: const Text('How this simulator works'),
      subtitle: const Text(
        'Deterministic orchestration with a scripted Planner',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        _informationRow(
          'Execution',
          'Phone-owned Edge run. Cloud execution is disabled in this simulator.',
        ),
        _informationRow(
          'Planner',
          'The scripted backend returns a fixed proposal for repeatable testing.',
        ),
        _informationRow(
          'Specialists',
          'Weather and soil worker results are simulated. No live forecast or field data is fetched.',
        ),
        _informationRow(
          'Orchestration',
          'Plan validation, dependency handling, task state and Blackboard flow use the mobile orchestration code.',
        ),
        _informationRow(
          'Final answer',
          'A deterministic demo finalizer is used; no Synthesis or Judge model runs.',
        ),
        const SizedBox(height: 8),
        Text(
          'Use this screen to inspect orchestration behavior. Its outputs are not agricultural advice.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );

  Widget _informationRow(String label, String description) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 104,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(description)),
      ],
    ),
  );

  Widget _plannerOutputCard(BuildContext context) {
    final output = _controller.plannerOutput;
    final status = _controller.plannerOutputStreaming
        ? output.isEmpty
              ? 'Waiting for first output…'
              : 'Generating…'
        : _controller.plannerOutputComplete
        ? 'Complete · plan validation follows separately'
        : output.isNotEmpty
        ? 'Partial output · generation stopped'
        : 'No output yet · run the simulator to begin';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Live Planner output',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Raw Planner text appears as it streams. The Plan Validator decides whether it can execute.',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (_controller.plannerOutputStreaming) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(child: Text(status)),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: output.isEmpty
                  ? const Text('Planner output will appear here.')
                  : SelectableText(
                      output,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _memoryCard(BuildContext context) {
    final budget = simulatorMemoryBudgetBytes;
    final rss = _controller.currentRssBytes;
    final peak = _controller.peakRssBytes;
    final measured = peak ?? rss;
    final progress = measured == null
        ? null
        : (measured / budget).clamp(0.0, 1.0);
    final colorScheme = Theme.of(context).colorScheme;
    final indicatorColor = measured == null
        ? null
        : measured > budget
        ? colorScheme.error
        : progress! >= 0.9
        ? Colors.orange.shade800
        : colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'App memory budget',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              valueColor: indicatorColor == null
                  ? null
                  : AlwaysStoppedAnimation<Color>(indicatorColor),
            ),
            const SizedBox(height: 8),
            Text(
              'Target: 2 GB RSS (2,048 MiB) • Current: ${_formatBytes(rss)} • Peak this run: ${_formatBytes(peak)}',
            ),
            const SizedBox(height: 8),
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text('What do these memory numbers mean?'),
              children: [
                Text(
                  'RSS is the Android app process memory, including Flutter and native memory. Current is the latest sample. Peak this run is the highest sample since this run started. Samples are taken about once per second, so short spikes may be missed.',
                ),
                SizedBox(height: 8),
                Text(
                  'The 2 GiB value is a soft measurement target, not an operating-system-enforced per-app limit.',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _taskCard(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Validated workflow',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final task in _controller.tasks)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(_taskIcon(task.state)),
              title: Text('${task.id} · ${task.operation}'),
              subtitle: Text(
                task.dependencies.isEmpty
                    ? 'No prerequisites'
                    : 'Depends on ${task.dependencies.join(', ')}',
              ),
              trailing: Text(task.state.name),
            ),
        ],
      ),
    ),
  );

  IconData _taskIcon(TaskState state) => switch (state) {
    TaskState.succeeded => Icons.check_circle_outline,
    TaskState.running || TaskState.dispatching => Icons.sync,
    TaskState.failed ||
    TaskState.timedOut ||
    TaskState.cancelled => Icons.error_outline,
    _ => Icons.pending_outlined,
  };

  String _formatBytes(int? bytes) {
    if (bytes == null) return 'unavailable';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  String _time(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
}
