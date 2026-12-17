import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pest_controller.dart';

class PestScreen extends StatefulWidget {
  const PestScreen({required this.controller, super.key});

  final PestController controller;

  @override
  State<PestScreen> createState() => _PestScreenState();
}

class _PestScreenState extends State<PestScreen> {
  final _name = TextEditingController();
  final _question = TextEditingController();
  late final Future<bool> _available = widget.controller.available();
  bool _byPhoto = true;
  bool _busy = false;
  PestPhoto? _photo;
  PestResult? _result;

  @override
  void dispose() {
    _name.dispose();
    _question.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final photo = await widget.controller.selectPhoto();
      if (!mounted || photo == null) return;
      setState(() {
        _photo = photo;
        _result = null;
      });
    } on PlatformException {
      if (mounted) {
        setState(() => _result = PestResult(status: PestStatus.unavailable));
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() => _result = PestResult(status: PestStatus.unavailable));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run() async {
    final photo = _photo;
    if (_byPhoto && photo == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final result = _byPhoto
          ? await widget.controller.identify(photo!, _question.text.trim())
          : await widget.controller.lookup(
              _name.text.trim(),
              _question.text.trim(),
            );
      if (mounted) setState(() => _result = result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pest analysis')),
      body: FutureBuilder<bool>(
        future: _available,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (state.data != true) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Offline pest analysis is unavailable on this device.',
                ),
              ),
            );
          }
          return SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              children: [
                Text(
                  'Identify a pest',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: true,
                      label: Text('Photo'),
                      icon: Icon(Icons.photo_outlined),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text('Pest name'),
                      icon: Icon(Icons.search),
                    ),
                  ],
                  selected: {_byPhoto},
                  onSelectionChanged: _busy
                      ? null
                      : (selection) => setState(() {
                          _byPhoto = selection.single;
                          _result = null;
                        }),
                ),
                const SizedBox(height: 20),
                if (_byPhoto)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pick,
                    icon: const Icon(Icons.image_outlined),
                    label: Text(
                      _photo == null
                          ? 'Choose a local photo'
                          : 'Photo selected · Change',
                    ),
                  )
                else
                  TextField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: PestAgent.maxNameLength,
                    decoration: const InputDecoration(
                      labelText: 'Pest name',
                      hintText: 'Black cutworm',
                    ),
                  ),
                TextField(
                  controller: _question,
                  enabled: !_busy,
                  maxLength: PestAgent.maxQuestionLength,
                  decoration: const InputDecoration(
                    labelText: 'Question in English (optional)',
                    hintText: 'What damage does it cause?',
                  ),
                ),
                FilledButton(
                  onPressed: _busy || (_byPhoto && _photo == null)
                      ? null
                      : _run,
                  child: Text(
                    _byPhoto ? 'Analyze photo' : 'Search offline profiles',
                  ),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_result case final result?) ...[
                  const SizedBox(height: 16),
                  _PestResultCard(result),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PestResultCard extends StatelessWidget {
  const _PestResultCard(this.result);

  final PestResult result;

  @override
  Widget build(BuildContext context) {
    final evidence = result.evidence;
    final candidates = result.candidates;
    final gap = switch (result.evidenceGap) {
      PestEvidenceGap.missingProfile =>
        'No offline profile is available for this pest.',
      PestEvidenceGap.noPassages =>
        'No offline passages matched this question.',
      PestEvidenceGap.retrievalFailed =>
        'Could not read the offline pest evidence.',
      null => null,
    };
    final heading = switch (result.status) {
      PestStatus.identified when candidates.first.groupOnly =>
        'Likely pest group',
      PestStatus.identified => 'Likely pest',
      PestStatus.guidance => evidence!.label,
      PestStatus.uncertain => 'Identification uncertain. Try a closer photo.',
      PestStatus.noCloseMatch =>
        'No close match among the offline reference images.',
      PestStatus.unsuitablePhoto =>
        'Choose a clearer, larger photo with the pest visible.',
      PestStatus.nameNotFound =>
        'No unique match. Try the full common or scientific name.',
      PestStatus.evidenceMissing => gap ?? 'No offline evidence is available.',
      PestStatus.invalidInput =>
        'Enter a pest name or choose a photo to continue.',
      PestStatus.unavailable => 'Offline pest analysis is unavailable.',
      PestStatus.failed => 'Pest analysis failed. Please try again.',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading, style: Theme.of(context).textTheme.titleLarge),
            if (result.status == PestStatus.identified)
              Text(candidates.first.label)
            else if (result.status == PestStatus.uncertain)
              Text(
                'Possible matches \n${candidates.map((candidate) => candidate.label).join(', ')}',
              ),
            if (result.status == PestStatus.identified && gap != null)
              Text(gap),
            if (evidence != null && evidence.passages.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('Offline profile'),
              for (final passage in evidence.passages)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        passage.section,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(passage.text),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                'Profile source  ${evidence.document}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
