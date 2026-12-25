import 'package:croptimum_contracts/croptimum_contracts.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/execution_settings_store.dart';
import 'account_widgets.dart';

/// What the farmer lets the app send to the cloud. All off until the farmer
/// turns them on.
class CloudSwitches extends StatefulWidget {
  const CloudSwitches({required this.store, super.key});

  final ExecutionSettingsStore store;

  @override
  State<CloudSwitches> createState() => _CloudSwitchesState();
}

class _CloudSwitchesState extends State<CloudSwitches> {
  /// Null until read.
  UserExecutionSettings? _settings;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.store.read().then((settings) {
      if (mounted) setState(() => _settings = settings);
    });
  }

  Future<void> _save({bool? cloud, bool? location, bool? photos}) async {
    final old = _settings!;
    final sharing = old.sharingPolicy;
    final next = UserExecutionSettings(
      preference: cloud ?? old.preference == ModePreference.hybrid
          ? ModePreference.hybrid
          : ModePreference.mobile,
      sharingPolicy: SharingPolicy(
        allowLocation: location ?? sharing.allowLocation,
        allowPhotoUpload: photos ?? sharing.allowPhotoUpload,
      ),
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    var saved = true;
    try {
      await widget.store.write(next);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) {
        _settings = next;
      } else {
        _error = 'The setting could not be saved. Please try again.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    if (settings == null) return const SizedBox.shrink();
    final on = settings.preference == ModePreference.hybrid;
    Widget tile({
      required String key,
      required String title,
      required String sends,
      required bool value,
      required bool enabled,
      required ValueChanged<bool> onChanged,
    }) => SwitchListTile(
      key: Key(key),
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(sends),
      value: value,
      onChanged: enabled && !_saving ? onChanged : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        tile(
          key: 'cloud-use',
          title: 'Use the cloud when online',
          sends:
              'Sends your question, crop, day and what was found to the '
              'Croptimum server, which may write the answer.',
          value: on,
          enabled: true,
          onChanged: (value) => _save(cloud: value),
        ),
        tile(
          key: 'cloud-location',
          title: 'Share my approximate location',
          sends: 'Sends where you are, to within about a kilometre.',
          value: settings.sharingPolicy.allowLocation,
          enabled: on,
          onChanged: (value) => _save(location: value),
        ),
        tile(
          key: 'cloud-photos',
          title: 'Share photos I pick',
          sends: 'Sends the photo you attach, without its hidden details.',
          value: settings.sharingPolicy.allowPhotoUpload,
          enabled: on,
          onChanged: (value) => _save(photos: value),
        ),
        if (_error != null) AccountMessage(_error!),
      ],
    );
  }
}
