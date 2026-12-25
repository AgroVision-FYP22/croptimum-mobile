import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/execution_settings_store.dart';
import 'account_text.dart';
import 'account_widgets.dart';
import 'cloud_switches.dart';

/// The signed-in farmer, and the consents when the server asks for them.
class SignedInView extends StatefulWidget {
  const SignedInView({required this.session, this.settings, super.key});

  final AccountSession session;
  final ExecutionSettingsStore? settings;

  @override
  State<SignedInView> createState() => _SignedInViewState();
}

class _SignedInViewState extends State<SignedInView> {
  final _consents = [false, false, false];
  bool _busy = false;
  String? _error;

  AccountSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    if (session.profile == null) _run(session.loadProfile);
  }

  Future<void> _run(Future<void> Function() request) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await request();
    } on AuthFailure catch (failure) {
      error = accountErrorText(failure.error);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _agree() async {
    if (_consents.contains(false)) {
      setState(() => _error = 'Tick all three boxes to continue.');
      return;
    }
    await _run(
      () => session.acceptConsents(
        Consents(
          acceptTerms: _consents[0],
          confirmAge: _consents[1],
          aiProcessing: _consents[2],
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    // Kept: signing out replaces this view before the call ends.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await session.signOut();
    } on AuthFailure catch (failure) {
      messenger.showSnackBar(
        SnackBar(content: Text(accountErrorText(failure.error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = session.profile;
    final needsConsent = session.state == AccountState.needsConsent;
    final settings = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Signed in', style: Theme.of(context).textTheme.titleLarge),
        if (profile != null) ...[
          const SizedBox(height: 8),
          Text(profile.name),
          Text(profile.email),
        ],
        if (needsConsent) ...[
          const AccountMessage(
            'Online help needs your agreement. Offline help works without it.',
          ),
          ConsentBoxes(
            values: _consents,
            enabled: !_busy,
            onChanged: (i, v) => setState(() => _consents[i] = v),
          ),
          BusyButton(
            key: const Key('account-agree'),
            label: 'Agree',
            busy: _busy,
            onPressed: _agree,
          ),
        ] else if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        if (_error != null) AccountMessage(_error!),
        if (!needsConsent && settings != null) CloudSwitches(store: settings),
        const SizedBox(height: 16),
        OutlinedButton(
          key: const Key('account-sign-out'),
          onPressed: _busy ? null : _signOut,
          child: const Text('Sign out'),
        ),
      ],
    );
  }
}
