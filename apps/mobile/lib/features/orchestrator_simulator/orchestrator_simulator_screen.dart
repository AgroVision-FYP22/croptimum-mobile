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
                      'Mobile/Edge mode • Scripted SLM • Simulated local workers',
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
                              : _controller.run,
                          icon: Icon(running ? Icons.stop : Icons.play_arrow),
                          label: Text(
                            running ? 'Cancel run' : 'Run simulation',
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
                        'Simulated response',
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
                  subtitle: Text(error),
                ),
              ),
            Text(
              'Execution trace',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (_controller.trace.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('Ready to simulate'),
                  subtitle: Text(
                    'The model output and worker results are scripted.',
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

  Widget _memoryCard(BuildContext context) {
    final budget = simulatorMemoryBudgetBytes;
    final rss = _controller.currentRssBytes;
    final peak = _controller.peakRssBytes;
    final progress = rss == null ? null : (rss / budget).clamp(0.0, 1.0);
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
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 8),
            Text(
              'Target: 1 GB RSS • Current: ${_formatBytes(rss)} • Peak this run: ${_formatBytes(peak)}',
            ),
            const SizedBox(height: 4),
            const Text(
              'Soft app budget measured from Android process RSS; the operating system does not enforce this as a hard per-app cap.',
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
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _time(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
}
