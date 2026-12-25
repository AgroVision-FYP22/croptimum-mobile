import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'account_text.dart';
import 'account_widgets.dart';

class SignInForm extends StatefulWidget {
  const SignInForm({
    required this.session,
    required this.onCreateAccount,
    this.initialEmail = '',
    this.note,
    super.key,
  });

  final AccountSession session;
  final VoidCallback onCreateAccount;
  final String initialEmail;
  final String? note;

  @override
  State<SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends State<SignInForm> {
  late final _email = TextEditingController(text: widget.initialEmail);
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    _password.clear();
    String? error;
    try {
      await widget.session.signIn(email: email, password: password);
    } on AuthFailure catch (failure) {
      error = accountErrorText(failure.error);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('You can ask questions without signing in.'),
        if (widget.note != null) AccountMessage(widget.note!),
        const SizedBox(height: 16),
        TextField(
          key: const Key('account-email'),
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Email',
          ),
        ),
        const SizedBox(height: 12),
        PasswordField(
          key: const Key('account-password'),
          controller: _password,
          enabled: !_busy,
        ),
        const SizedBox(height: 12),
        BusyButton(
          key: const Key('account-sign-in'),
          label: 'Sign in',
          busy: _busy,
          onPressed: _submit,
        ),
        if (_error != null) AccountMessage(_error!),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : widget.onCreateAccount,
          child: const Text('Create an account'),
        ),
      ],
    );
  }
}
