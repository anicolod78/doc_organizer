import 'package:flutter/material.dart';

/// Chiede un titolo di progetto. Restituisce `null` se l'utente annulla.
Future<String?> promptProjectTitle(
  BuildContext context, {
  required String heading,
  required String actionLabel,
  String? initialValue,
}) =>
    showDialog<String>(
      context: context,
      builder: (context) => _TitleDialog(
        heading: heading,
        actionLabel: actionLabel,
        initialValue: initialValue,
      ),
    );

class _TitleDialog extends StatefulWidget {
  const _TitleDialog({
    required this.heading,
    required this.actionLabel,
    this.initialValue,
  });

  final String heading;
  final String actionLabel;
  final String? initialValue;

  @override
  State<_TitleDialog> createState() => _TitleDialogState();
}

class _TitleDialogState extends State<_TitleDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue ?? '');
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() != true) return;
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.heading),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Titolo',
            hintText: 'Es. Contratto affitto 2026',
          ),
          validator: (value) => (value == null || value.trim().isEmpty)
              ? 'Inserisci un titolo'
              : null,
          onFieldSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annulla'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.actionLabel)),
      ],
    );
  }
}
