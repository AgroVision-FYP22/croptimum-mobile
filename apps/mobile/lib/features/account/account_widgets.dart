// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// An error or a note under a form.
class AccountMessage extends StatelessWidget {
  const AccountMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// A main button that is disabled while a request runs.
class BusyButton extends StatelessWidget {
  const BusyButton({
    required this.label,
    required this.busy,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton(onPressed: busy ? null : onPressed, child: Text(label)),
      if (busy)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: LinearProgressIndicator(),
        ),
    ],
  );
}

/// A password box that keeps the keyboard from learning what is typed.
class PasswordField extends StatelessWidget {
  const PasswordField({
    required this.controller,
    required this.enabled,
    this.label = 'Password',
    super.key,
  });

  final TextEditingController controller;
  final bool enabled;
  final String label;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      border: const OutlineInputBorder(),
      labelText: label,
    ),
  );
}

/// The three statements. They start unticked and only the farmer ticks them.
class ConsentBoxes extends StatelessWidget {
  const ConsentBoxes({
    required this.values,
    required this.enabled,
    required this.onChanged,
    super.key,
  });

  /// Terms, age and AI processing, in that order.
  final List<bool> values;
  final bool enabled;
  final void Function(int index, bool value) onChanged;

  static const _labels = [
    'I accept the terms of use and the privacy policy.',
    'I am 18 or older.',
    'I agree that AI processes my photos and questions.',
  ];

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (index, label) in _labels.indexed)
        CheckboxListTile(
          key: Key('consent-$index'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(label),
          value: values[index],
          onChanged: enabled ? (v) => onChanged(index, v ?? false) : null,
        ),
    ],
  );
}
