import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:web/web.dart' as web;

import '../models/question.dart';
import '../models/quiz.dart';
import '../services/admin_auth.dart';
import '../services/api.dart';
import '../services/face_cutout.dart';
import '../services/photo_prep.dart';
import '../widgets/characters.dart';
import '../widgets/eye_photo.dart';
import 'groups_screen.dart';
import 'question_editor_screen.dart';

/// The host's setup, before the party: the questions (an eye photo, the
/// right name, the other names to offer) and the "Start a game" button.
/// Behind the passphrase.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AdminAuth>();
    if (auth.isLoading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return auth.isSignedIn ? const _QuestionsScreen() : const _PassphraseScreen();
  }
}

class _PassphraseScreen extends StatefulWidget {
  const _PassphraseScreen();

  @override
  State<_PassphraseScreen> createState() => _PassphraseScreenState();
}

class _PassphraseScreenState extends State<_PassphraseScreen> {
  web.HTMLInputElement? _input;
  // Built once and reused as the same instance, so setState() (busy, error
  // message) never rebuilds the platform view - rebuilding it showed
  // Flutter's gray error box in its place.
  late final Widget _inputView = _PassphraseInput(
    onCreated: (input) => _input = input,
    onEnter: _submit,
  );
  bool _busy = false;
  bool _failed = false;

  Future<void> _submit() async {
    final passphrase = (_input?.value ?? '').trim();
    if (passphrase.isEmpty || _busy) return;
    setState(() => _busy = true);
    final ok = await context.read<AdminAuth>().signIn(passphrase);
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
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Phrase secrète'),
              const SizedBox(height: 8),
              SizedBox(height: 52, child: _inputView),
              if (_failed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Mauvaise phrase secrète (ou serveur injoignable).',
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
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

/// A real HTML `<input type="password">` instead of a Flutter TextField.
///
/// Flutter web draws its text fields on a canvas and only puts a hidden
/// DOM input on the page while the field has focus. Opening Bitwarden's
/// popup takes the focus away, Flutter removes that input, and the fill
/// lands nowhere. (AutofillGroup + autofillHints, as in Frawly/Imprimur,
/// only helps the inline menu / Ctrl+Shift+L, not the popup.) This input
/// is always in the page, so every way of filling it works.
class _PassphraseInput extends StatelessWidget {
  const _PassphraseInput({required this.onCreated, required this.onEnter});

  final void Function(web.HTMLInputElement input) onCreated;
  final VoidCallback onEnter;

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      tagName: 'input',
      onElementCreated: (Object element) {
        final input = element as web.HTMLInputElement;
        input
          ..type = 'password'
          ..name = 'password'
          ..id = 'zyeux-passphrase'
          ..autocomplete = 'current-password'
          ..placeholder = 'Phrase secrète';
        input.style
          ..width = '100%'
          ..height = '100%'
          ..boxSizing = 'border-box'
          ..padding = '0 12px'
          ..fontSize = '18px'
          ..color = '#FAFAF7'
          ..backgroundColor = 'rgba(255, 255, 255, 0.08)'
          ..border = '1px solid rgba(255, 255, 255, 0.4)'
          ..borderRadius = '8px'
          ..outline = 'none';
        input.onKeyDown.listen((event) {
          if (event.key == 'Enter') onEnter();
        });
        onCreated(input);
      },
    );
  }
}

class _QuestionsScreen extends StatefulWidget {
  const _QuestionsScreen();

  @override
  State<_QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<_QuestionsScreen> {
  // Prefixed: every app on allapcallapc.github.io shares one localStorage.
  static const _quizKey = 'zyeux_quiz_id';

  List<Quiz>? _quizzes;

  /// The quiz shown (and played by "Lancer"), remembered in this browser.
  int? _quizId = int.tryParse(web.window.localStorage.getItem(_quizKey) ?? '');

  List<Question>? _questions;

  Quiz? get _quiz => _quizzes?.where((q) => q.id == _quizId).firstOrNull;

  Api get _api => context.read<AdminAuth>().api;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final quizzes = await _api.quizzes();
      if (!mounted) return;
      setState(() {
        _quizzes = quizzes;
        if (!quizzes.any((q) => q.id == _quizId)) _quizId = quizzes.firstOrNull?.id;
      });
      final questions = await _api.questions(quizId: _quizId);
      if (mounted) setState(() => _questions = questions);
      _recordFaceProportions(questions);
    } catch (e) {
      _showError(e);
    }
  }

  /// Brings questions saved by older versions up to date, silently and
  /// best-effort (each runs once per question):
  /// - crops saved without the face photo's proportions get them;
  /// - questions without a cut-out face get one.
  Future<void> _recordFaceProportions(List<Question> questions) async {
    var changed = false;
    for (final q in questions) {
      final faceId = q.facePhotoId;
      if (faceId == null || q.eyeRect == null || q.faceAspect != null) continue;
      try {
        final image = await decodeImageFromList(await _api.downloadPhoto(faceId));
        await _api.updateQuestion(
          q.id,
          QuestionInput(
            answer: q.answer,
            choices: q.choices,
            eyeRect: q.eyeRect,
            eyeAngle: q.eyeAngle,
            eyeShape: q.eyeShape ?? 'pill',
            eyeSpacing: q.eyeSpacing,
            faceAspect: image.width / image.height,
            cutoutAspect: q.cutoutAspect,
            noseAt: q.noseAt,
            lipAt: q.lipAt,
            character: q.character,
          ),
        );
        image.dispose();
        changed = true;
      } catch (_) {
        // Try again next time the list loads.
      }
    }
    // Questions without a cut-out face, or whose cut-out predates the
    // nose/lip positions: (re)make it and save where its nose and lip are.
    for (final q in questions) {
      final faceId = q.facePhotoId;
      final rect = q.eyeRect;
      if (faceId == null || rect == null || (q.cutoutPhotoId != null && q.noseAt != null)) continue;
      try {
        final face = await prepareFacePhoto(await _api.downloadPhoto(faceId));
        final marks = await detectFace(face.bytes) ?? fallbackLandmarks(rect, q.eyeAngle, face.width / face.height);
        final cutout = await cutOutFace(face, marks);
        await _api.updateQuestion(
          q.id,
          QuestionInput(
            answer: q.answer,
            choices: q.choices,
            eyeRect: rect,
            eyeAngle: q.eyeAngle,
            eyeShape: q.eyeShape ?? 'pill',
            eyeSpacing: q.eyeSpacing,
            faceAspect: face.width / face.height,
            cutoutAspect: cutout.aspect,
            noseAt: cutout.nose,
            lipAt: cutout.lip,
            character: q.character,
          ),
        );
        await _api.uploadCutout(q.id, cutout.bytes);
        changed = true;
      } catch (_) {
        // Try again next time the list loads.
      }
    }
    if (changed && mounted) {
      final fresh = await _api.questions(quizId: _quizId);
      if (mounted) setState(() => _questions = fresh);
    }
  }

  void _showError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
  }

  Future<void> _edit([Question? question]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => QuestionEditorScreen(
          api: _api,
          question: question,
          quizId: _quizId,
          knownNames: _knownNames(),
        ),
      ),
    );
    if (changed == true) _reload();
  }

  Future<void> _editGroups() async {
    final quizId = _quizId;
    if (quizId == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupsScreen(
          api: _api,
          quizId: quizId,
          people: _knownNames(),
          eyes: {
            for (final q in _questions ?? const <Question>[])
              if (q.photoId != null) q.answer: q.photoId!,
          },
        ),
      ),
    );
  }

  /// Every name used so far, for the editor's suggestions.
  List<String> _knownNames() {
    final names = <String>{};
    for (final q in _questions ?? const <Question>[]) {
      names.add(q.answer);
      names.addAll(q.choices);
    }
    return names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<void> _setSeconds(int seconds) async {
    final quiz = _quiz;
    if (quiz == null || seconds == quiz.questionSeconds) return;
    try {
      final saved = await _api.setQuizSeconds(quiz.id, seconds);
      if (mounted) setState(() => _quizzes = [for (final q in _quizzes!) q.id == saved.id ? saved : q]);
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _startGame() async {
    try {
      final game = await _api.createGame(quizId: _quizId);
      if (!mounted) return;
      await context.read<AdminAuth>().saveHostKey(game.code, game.hostKey);
      if (mounted) Navigator.pushNamed(context, '/host/${game.code}');
    } catch (e) {
      _showError(e);
    }
  }

  void _showQuiz(int id) {
    web.window.localStorage.setItem(_quizKey, '$id');
    setState(() {
      _quizId = id;
      _questions = null;
    });
    _reload();
  }

  /// Asks for a quiz name; null when cancelled.
  Future<String?> _askName({required String title, String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: 'Noël 2026'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('OK')),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _newQuiz() async {
    final name = await _askName(title: 'Nouveau quiz');
    if (name == null) return;
    try {
      final quiz = await _api.addQuiz(name);
      _showQuiz(quiz.id);
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _renameQuiz() async {
    final quiz = _quiz;
    if (quiz == null) return;
    final name = await _askName(title: 'Renommer le quiz', initial: quiz.name);
    if (name == null) return;
    try {
      await _api.renameQuiz(quiz.id, name);
      _reload();
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _duplicateQuiz() async {
    final quiz = _quiz;
    if (quiz == null) return;
    final name = await _askName(title: 'Dupliquer « ${quiz.name} »', initial: '${quiz.name} (copie)');
    if (name == null) return;
    try {
      final copy = await _api.duplicateQuiz(quiz.id, name);
      _showQuiz(copy.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('« ${copy.name} » créé avec ${copy.questionCount} question${copy.questionCount == 1 ? '' : 's'}.'),
        ));
      }
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _deleteQuiz() async {
    final quiz = _quiz;
    if (quiz == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Supprimer « ${quiz.name} »?'),
        content: Text(quiz.questionCount == 0
            ? 'Ce quiz est vide.'
            : 'Ses ${quiz.questionCount} questions et leurs photos seront supprimées.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.deleteQuiz(quiz.id);
      final other = _quizzes!.firstWhere((q) => q.id != quiz.id);
      _showQuiz(other.id);
    } catch (e) {
      _showError(e);
    }
  }

  /// The quiz's name in the app bar: tap to switch quiz, make a new one,
  /// rename or delete this one.
  Widget _quizMenu() {
    final quizzes = _quizzes ?? const <Quiz>[];
    return PopupMenuButton<VoidCallback>(
      tooltip: 'Changer de quiz',
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        for (final q in quizzes)
          PopupMenuItem(
            value: () => _showQuiz(q.id),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(q.id == _quizId ? Icons.check : null),
              title: Text(q.name),
              subtitle: Text('${q.questionCount} question${q.questionCount == 1 ? '' : 's'}'),
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _newQuiz,
          child: const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.add), title: Text('Nouveau quiz')),
        ),
        PopupMenuItem(
          value: _renameQuiz,
          child: const ListTile(
              contentPadding: EdgeInsets.zero, leading: Icon(Icons.edit_outlined), title: Text('Renommer ce quiz')),
        ),
        PopupMenuItem(
          value: _editGroups,
          child: const ListTile(
              contentPadding: EdgeInsets.zero, leading: Icon(Icons.bubble_chart_outlined), title: Text('Groupes de choix')),
        ),
        PopupMenuItem(
          value: _duplicateQuiz,
          child: const ListTile(
              contentPadding: EdgeInsets.zero, leading: Icon(Icons.copy_all_outlined), title: Text('Dupliquer ce quiz')),
        ),
        if (quizzes.length > 1)
          PopupMenuItem(
            value: _deleteQuiz,
            child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline),
                title: Text('Supprimer ce quiz')),
          ),
      ],
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text(_quiz?.name ?? 'Questions', overflow: TextOverflow.ellipsis)),
        const Icon(Icons.arrow_drop_down),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final questions = _questions;
    final playable = questions?.where((q) => q.hasPhoto).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: _quizMenu(),
        actions: [
          IconButton(
            tooltip: 'Se déconnecter',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AdminAuth>().signOut(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: questions == null ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Question'),
      ),
      body: questions == null
          ? const Center(child: CircularProgressIndicator())
          : questions.isEmpty
              ? const Center(child: Text('Aucune question. Ajoute une photo d\'yeux avec « + Question ».'))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  children: [
                    for (final q in questions)
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _edit(q),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            child: Row(children: [
                              // The character's own proportions (100 x 133), so
                              // it fits the row instead of spilling out of it.
                              SizedBox(
                                width: 54,
                                height: 72,
                                child: q.photoId == null
                                    ? const Icon(Icons.add_a_photo)
                                    : CharacterFrame(
                                        character:
                                            ChristmasCharacter.fromName(q.character) ?? ChristmasCharacter.snowman,
                                        shape: EyeShape.fromName(q.eyeShape),
                                        spacing: q.eyeSpacing,
                                        eyes: EyePhoto(photoId: q.photoId!, radius: 0, fit: BoxFit.cover),
                                      ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(q.answer, style: Theme.of(context).textTheme.titleMedium),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (q.needsCrop) '⚠ Place le cadre sur les yeux',
                                      ChristmasCharacter.fromName(q.character)?.label ?? 'Personnage au hasard',
                                      q.choices.isEmpty
                                          ? 'autres choix au hasard'
                                          : 'autres choix : ${q.choices.join(', ')}',
                                    ].join(' · '),
                                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white70),
                                  ),
                                ]),
                              ),
                              const Icon(Icons.chevron_right, color: Colors.white54),
                            ]),
                          ),
                        ),
                      ),
                  ],
                ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            // The quiz's answer time, saved with the quiz.
            Tooltip(
              message: 'Temps pour répondre (enregistré avec le quiz)',
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.timer_outlined, size: 20),
                const SizedBox(width: 6),
                DropdownButton<int>(
                  value: _quiz?.questionSeconds ?? 20,
                  items: [
                    for (final s in {10, 15, 20, 30, 45, 60, _quiz?.questionSeconds ?? 20}.toList()..sort())
                      DropdownMenuItem(value: s, child: Text('$s s')),
                  ],
                  onChanged: _quiz == null ? null : (s) => _setSeconds(s!),
                ),
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text('Lancer ($playable questions)'),
                onPressed: playable == 0 ? null : _startGame,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
