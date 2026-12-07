import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/question.dart';
import '../services/api.dart';
import '../services/photo_prep.dart';
import '../widgets/eye_photo.dart';

/// Adds or edits one question: the eye photo, the right name, and up to 3
/// other names to offer. Names are typed freely (with suggestions from the
/// other questions); there's no separate guest list.
class QuestionEditorScreen extends StatefulWidget {
  const QuestionEditorScreen({
    super.key,
    required this.api,
    required this.knownNames,
    this.question,
  });

  final Api api;

  /// Names used in the other questions, offered as suggestions.
  final List<String> knownNames;

  /// Null for a new question.
  final Question? question;

  @override
  State<QuestionEditorScreen> createState() => _QuestionEditorScreenState();
}

class _QuestionEditorScreenState extends State<QuestionEditorScreen> {
  static const _otherCount = 3;

  late final _answer = TextEditingController(text: widget.question?.answer);
  late final _others = List.generate(
    _otherCount,
    (i) => TextEditingController(
      text: i < (widget.question?.choices.length ?? 0) ? widget.question!.choices[i] : '',
    ),
  );
  final _focusNodes = List.generate(_otherCount + 1, (_) => FocusNode());
  Uint8List? _newPhoto;
  bool _preparing = false;
  bool _busy = false;

  bool get _isNew => widget.question == null;

  @override
  void dispose() {
    _answer.dispose();
    for (final c in _others) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  // TODO: crop to the eyes in-app (e.g. crop_your_image). For now, crop in
  // the phone's gallery first.
  Future<void> _pickPhoto() async {
    // No maxWidth here: see prepareEyePhoto() for why we resize ourselves.
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    setState(() => _preparing = true);
    try {
      final bytes = await prepareEyePhoto(await file.readAsBytes());
      if (mounted) setState(() => _newPhoto = bytes);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  void _showError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
  }

  Future<void> _save() async {
    final answer = _answer.text.trim();
    if (answer.isEmpty) {
      _showError('Écris la bonne réponse.');
      return;
    }
    if (_isNew && _newPhoto == null) {
      _showError('Choisis la photo des yeux.');
      return;
    }
    final choices = [
      for (final c in _others)
        if (c.text.trim().isNotEmpty) c.text.trim(),
    ];
    setState(() => _busy = true);
    try {
      final saved = _isNew
          ? await widget.api.addQuestion(answer: answer, choices: choices)
          : await widget.api.updateQuestion(widget.question!.id, answer: answer, choices: choices);
      if (_newPhoto != null) await widget.api.uploadQuestionPhoto(saved.id, _newPhoto!);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cette question?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.deleteQuestion(widget.question!.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingPhoto = widget.question?.photoId;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Nouvelle question' : 'Question'),
        actions: [
          if (!_isNew)
            IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              InkWell(
                onTap: _pickPhoto,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 160,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white38),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: _preparing
                      ? const Center(child: CircularProgressIndicator())
                      : _newPhoto != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(_newPhoto!, fit: BoxFit.contain),
                        )
                      : existingPhoto != null
                          ? EyePhoto(photoId: existingPhoto)
                          : const Center(
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.add_a_photo, size: 40),
                                SizedBox(height: 8),
                                Text('Choisir la photo des yeux'),
                              ]),
                            ),
                ),
              ),
              if (existingPhoto != null || _newPhoto != null)
                TextButton(onPressed: _pickPhoto, child: const Text('Changer la photo')),
              const SizedBox(height: 16),
              _NameField(
                controller: _answer,
                focusNode: _focusNodes[0],
                label: 'Bonne réponse',
                icon: Icons.check_circle,
                knownNames: widget.knownNames,
              ),
              const SizedBox(height: 24),
              const Text('Autres choix'),
              const Text(
                'Laisse vide pour que le jeu choisisse au hasard parmi les noms de tes autres questions.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              for (var i = 0; i < _otherCount; i++) ...[
                const SizedBox(height: 8),
                _NameField(
                  controller: _others[i],
                  focusNode: _focusNodes[i + 1],
                  label: 'Autre nom ${i + 1}',
                  icon: Icons.close,
                  knownNames: widget.knownNames,
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy || _preparing ? null : _save,
                child: Text(_busy ? '...' : 'Enregistrer'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A name field that suggests names already used in other questions, so
/// "Mamie" is spelled the same everywhere.
class _NameField extends StatelessWidget {
  const _NameField({
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.knownNames,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final IconData icon;
  final List<String> knownNames;

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: controller,
      focusNode: focusNode,
      optionsBuilder: (value) {
        final typed = value.text.trim().toLowerCase();
        if (typed.isEmpty) return const Iterable<String>.empty();
        return knownNames.where((n) => n.toLowerCase().contains(typed) && n.toLowerCase() != typed);
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmitted) => TextField(
        controller: controller,
        focusNode: focusNode,
        maxLength: 40,
        decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), counterText: ''),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220, maxWidth: 488),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final option in options) ListTile(title: Text(option), onTap: () => onSelected(option)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
