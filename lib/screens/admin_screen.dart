import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/person.dart';
import '../services/admin_auth.dart';
import '../services/api.dart';
import '../widgets/eye_photo.dart';

/// The host's setup, before the party: the guest list, each guest's eye
/// photo, and the "Start a game" button. Behind the passphrase.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuth>();
    if (auth.isLoading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return auth.isSignedIn ? const _GuestsScreen() : const _PassphraseScreen();
  }
}

class _PassphraseScreen extends StatefulWidget {
  const _PassphraseScreen();

  @override
  State<_PassphraseScreen> createState() => _PassphraseScreenState();
}

class _PassphraseScreenState extends State<_PassphraseScreen> {
  final _controller = TextEditingController();
  bool _busy = false;
  bool _failed = false;

  Future<void> _submit() async {
    setState(() => _busy = true);
    // trim(): a password manager or a paste can add a trailing newline/space.
    final ok = await context.read<AdminAuth>().signIn(_controller.text.trim());
    // Tells the browser/password manager the login worked, so it offers to
    // save the passphrase (and keeps it filled next time).
    if (ok) TextInput.finishAutofillContext();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hôte')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // AutofillGroup + autofillHints is what makes Flutter web
              // expose this as a real password field to the browser's
              // autofill and to password managers (Bitwarden...) - same
              // fix as Frawly/Imprimur's connect screen. Without both,
              // Flutter's canvas-rendered field is invisible to them.
              AutofillGroup(
                child: TextField(
                  controller: _controller,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  keyboardType: TextInputType.visiblePassword,
                  decoration: InputDecoration(
                    labelText: 'Phrase secrète',
                    errorText: _failed ? 'Mauvaise phrase secrète (ou serveur injoignable).' : null,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _busy ? null : _submit, child: const Text('Entrer')),
            ]),
          ),
        ),
      ),
    );
  }
}

class _GuestsScreen extends StatefulWidget {
  const _GuestsScreen();

  @override
  State<_GuestsScreen> createState() => _GuestsScreenState();
}

class _GuestsScreenState extends State<_GuestsScreen> {
  final _newName = TextEditingController();
  List<Person>? _people;
  int _questionSeconds = 20;

  Api get _api => context.read<AdminAuth>().api;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final people = await _guard(() => _api.people());
    if (people != null && mounted) setState(() => _people = people);
  }

  /// Runs [action], showing any API error in a snackbar.
  Future<T?> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return null;
    }
  }

  Future<void> _add() async {
    final name = _newName.text.trim();
    if (name.isEmpty) return;
    if (await _guard(() => _api.addPerson(name)) != null) {
      _newName.clear();
      _reload();
    }
  }

  // TODO: crop to the eyes in-app (e.g. crop_your_image) before upload. For
  // now, crop on the phone's gallery first.
  Future<void> _pickPhoto(Person person) async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (await _guard(() => _api.uploadPhoto(person.id, bytes)) != null) _reload();
  }

  Future<void> _delete(Person person) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Retirer ${person.name}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok == true && await _guard(() => _api.deletePerson(person.id)) != null) _reload();
  }

  Future<void> _startGame() async {
    final game = await _guard(() => _api.createGame(questionSeconds: _questionSeconds));
    if (game == null || !mounted) return;
    await context.read<AdminAuth>().saveHostKey(game.code, game.hostKey);
    if (mounted) Navigator.pushNamed(context, '/host/${game.code}');
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    final withPhoto = people?.where((p) => p.hasPhoto).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Invités'),
        actions: [
          IconButton(
            tooltip: 'Se déconnecter',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AdminAuth>().signOut(),
          ),
        ],
      ),
      body: people == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _newName,
                      decoration: const InputDecoration(labelText: 'Ajouter un invité'),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.add), onPressed: _add),
                ]),
                const SizedBox(height: 8),
                for (final person in people)
                  ListTile(
                    leading: SizedBox(
                      width: 96,
                      height: 48,
                      child: person.photoId == null
                          ? const Icon(Icons.add_a_photo)
                          : EyePhoto(photoId: person.photoId!, radius: 8),
                    ),
                    title: Text(person.name),
                    subtitle: Text(person.hasPhoto ? 'Yeux ✔' : 'Pas encore de photo'),
                    onTap: () => _pickPhoto(person),
                    trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _delete(person)),
                  ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            DropdownButton<int>(
              value: _questionSeconds,
              items: [for (final s in [10, 15, 20, 30]) DropdownMenuItem(value: s, child: Text('$s s'))],
              onChanged: (s) => setState(() => _questionSeconds = s!),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text('Lancer ($withPhoto questions)'),
                onPressed: withPhoto == 0 || people!.length < 2 ? null : _startGame,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
