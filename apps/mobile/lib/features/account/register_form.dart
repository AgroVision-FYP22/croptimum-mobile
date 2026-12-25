import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'account_text.dart';
import 'account_widgets.dart';

/// Creates a farmer account, then signs in.
class RegisterForm extends StatefulWidget {
  const RegisterForm({
    required this.session,
    required this.onBack,
    required this.onCreatedNotSignedIn,
    super.key,
  });

  final AccountSession session;
  final VoidCallback onBack;

  /// The account exists but signing in failed; [onCreatedNotSignedIn] gets
  /// the email, so the farmer only types the password again.
  final ValueChanged<String> onCreatedNotSignedIn;

  @override
  State<RegisterForm> createState() => _RegisterFormState();
}

class _RegisterFormState extends State<RegisterForm> {
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _consents = [false, false, false];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_firstName, _lastName, _email, _phone, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Why the form cannot be sent yet, or null.
  String? _problem() {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      return 'Enter your first and last name.';
    }
    if (!_email.text.contains('@')) return 'Enter your email address.';
    if (_password.text.length < 8) {
      return 'The password needs at least 8 characters.';
    }
    if (_consents.contains(false)) {
      return 'Tick all three boxes to create an account.';
    }
    return null;
  }

  Future<void> _submit() async {
    final problem = _problem();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final session = widget.session;
    final created = widget.onCreatedNotSignedIn;
    final email = _email.text.trim();
    final phone = _phone.text.trim();
    final password = _password.text;
    setState(() {
      _busy = true;
      _error = null;
    });
    _password.clear();
    try {
      await session.register(
        firstName: _firstName.text.trim(),
        lastName: _lastName.text.trim(),
        email: email,
        phone: phone.isEmpty ? null : phone,
        password: password,
        consents: Consents(
          acceptTerms: _consents[0],
          confirmAge: _consents[1],
          aiProcessing: _consents[2],
        ),
      );
    } on AuthFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(failure.error);
      });
      return;
    }
    try {
      await session.signIn(email: email, password: password);
    } on AuthFailure {
      if (mounted) created(email);
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      key: Key(key),
      controller: controller,
      enabled: !_busy,
      keyboardType: keyboard,
      autocorrect: false,
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: label,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field('account-first-name', 'First name', _firstName),
        _field('account-last-name', 'Last name', _lastName),
        _field(
          'account-email',
          'Email',
          _email,
          keyboard: TextInputType.emailAddress,
        ),
        _field(
          'account-phone',
          'Phone (optional)',
          _phone,
          keyboard: TextInputType.phone,
        ),
        PasswordField(
          key: const Key('account-password'),
          controller: _password,
          enabled: !_busy,
          label: 'Password (8 or more)',
        ),
        const SizedBox(height: 8),
        ConsentBoxes(
          values: _consents,
          enabled: !_busy,
          onChanged: (i, v) => setState(() => _consents[i] = v),
        ),
        BusyButton(
          key: const Key('account-create'),
          label: 'Create account',
          busy: _busy,
          onPressed: _submit,
        ),
        if (_error != null) AccountMessage(_error!),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : widget.onBack,
          child: const Text('I already have an account'),
        ),
      ],
    );
  }
}
