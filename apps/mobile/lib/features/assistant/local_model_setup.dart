import 'package:flutter/material.dart';

import '../../app/android_local_model.dart';
import '../../app/local_models.dart';

class LocalModelSetup extends StatefulWidget {
  const LocalModelSetup({
    required this.model,
    required this.enabled,
    super.key,
  });

  final AndroidLocalModel model;
  final bool enabled;

  @override
  State<LocalModelSetup> createState() => _LocalModelSetupState();
}

class _LocalModelSetupState extends State<LocalModelSetup> {
  late final _installed = widget.model.isInstalled();
  bool _ready = false;
  bool _downloading = false;
  bool _failed = false;
  bool _unpublished = false;
  int _percent = 0;

  Future<void> _install() async {
    setState(() {
      _downloading = true;
      _failed = false;
      _unpublished = false;
      _percent = 0;
    });
    try {
      await widget.model.install((bytes) {
        final progress = bytes * 100 ~/ widget.model.sizeBytes;
        if (mounted && progress != _percent) {
          setState(() => _percent = progress);
        }
      });
      if (mounted) setState(() => _ready = true);
    } on UnpublishedFile {
      if (mounted) setState(() => _unpublished = true);
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _installed,
    builder: (context, snapshot) {
      if (_ready) {
        // Which adapters are ready is decided when the Assistant is created.
        return const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Offline assistant downloaded. Restart the app to use it.',
          ),
        );
      }
      if (snapshot.data == true) return const SizedBox.shrink();
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton(
            onPressed: widget.enabled && !_downloading ? _install : null,
            child: Text(
              _downloading
                  ? 'Downloading offline assistant ($_percent%)'
                  : 'Download offline assistant '
                        '(${(widget.model.sizeBytes / 1e6).round()} MB)',
            ),
          ),
          if (_failed)
            const Text('Model download failed. Keyword planning is available.'),
          if (_unpublished)
            const Text(
              'Some model files are not online yet and must be copied to the '
              'phone by hand. Keyword planning is available.',
            ),
          const SizedBox(height: 12),
        ],
      );
    },
  );
}
