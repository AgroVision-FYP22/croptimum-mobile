import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/execution_settings_store.dart';
import 'register_form.dart';
import 'sign_in_form.dart';
import 'signed_in_view.dart';

/// Sign in, create an account, or see who is signed in.
class AccountScreen extends StatefulWidget {
  const AccountScreen({required this.session, this.settings, super.key});

  final AccountSession session;

  /// Where the cloud switches are kept; without it none are shown.
  final ExecutionSettingsStore? settings;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _creating = false;
  String _email = '';
  String? _note;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: SafeArea(
        child: StreamBuilder<AccountState>(
          stream: session.changes,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: session.state != AccountState.signedOut
                ? SignedInView(session: session, settings: widget.settings)
                : _creating
                ? RegisterForm(
                    session: session,
                    onBack: () => setState(() => _creating = false),
                    onCreatedNotSignedIn: (email) => setState(() {
                      _creating = false;
                      _email = email;
                      _note = 'Your account was created. Sign in to continue.';
                    }),
                  )
                : SignInForm(
                    session: session,
                    initialEmail: _email,
                    note: _note,
                    onCreateAccount: () => setState(() {
                      _creating = true;
                      _note = null;
                    }),
                  ),
          ),
        ),
      ),
    );
  }
}
