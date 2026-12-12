import 'package:flutter/material.dart';

import '../models/choice_group.dart';
import '../services/api.dart';
import '../widgets/eye_photo.dart';
import '../widgets/venn_diagram.dart';

/// The quiz's choice groups: who can be offered as a wrong choice for whom.
/// Edited as cards (a person can be in several), shown as a Venn diagram
/// when there are 3 groups or fewer.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({
    super.key,
    required this.api,
    required this.quizId,
    required this.people,
    this.eyes = const {},
  });

  final Api api;
  final int quizId;

  /// Everyone in the quiz (the right names, and the names typed as choices).
  final List<String> people;

  /// Each right name's cropped eyes (photo id), to show people by their eyes.
  final Map<String, String> eyes;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _EditableGroup {
  _EditableGroup(String name, Iterable<String> members)
      : name = TextEditingController(text: name),
        members = {...members};

  final TextEditingController name;
  final Set<String> members;
}

const _groupColors = [
  Color(0xFFE53935),
  Color(0xFF42A5F5),
  Color(0xFF66BB6A),
  Color(0xFFFFCA28),
  Color(0xFFAB47BC),
  Color(0xFF26C6DA),
  Color(0xFFFF7043),
  Color(0xFFEC407A),
];

class _GroupsScreenState extends State<GroupsScreen> {
  List<_EditableGroup>? _groups;
  bool _dirty = false;
  bool _saving = false;

  /// The groups drawn in the diagram (at most 3), in the order picked.
  final List<_EditableGroup> _shown = [];

  /// People in the diagram as their eyes instead of their names.
  bool _showEyes = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await widget.api.groups(widget.quizId);
      if (mounted) {
        setState(() {
          _groups = [for (final g in groups) _EditableGroup(g.name, g.members)];
          _shown.addAll(_groups!.take(VennDiagram.maxSets));
        });
      }
    } catch (e) {
      _showError(e);
    }
  }

  @override
  void dispose() {
    for (final g in _groups ?? const <_EditableGroup>[]) {
      g.name.dispose();
    }
    super.dispose();
  }

  void _showError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
  }

  void _changed(VoidCallback change) => setState(() {
        change();
        _dirty = true;
      });

  Color _color(int i) => _groupColors[i % _groupColors.length];

  /// Names as typed in the groups, plus everyone in the quiz.
  List<String> get _everyone {
    final names = <String>{...widget.people};
    for (final g in _groups ?? const <_EditableGroup>[]) {
      names.addAll(g.members);
    }
    return names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<void> _save() async {
    final groups = _groups!;
    if (groups.any((g) => g.name.text.trim().isEmpty)) {
      _showError('Chaque groupe a besoin d\'un nom.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.api.saveGroups(widget.quizId, [
        for (final g in groups) ChoiceGroup(name: g.name.text.trim(), members: g.members.toList()),
      ]);
      if (!mounted) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Groupes enregistrés')));
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickMembers(_EditableGroup group) async {
    final picked = {...group.members};
    final everyone = _everyone;
    final done = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(group.name.text.trim().isEmpty ? 'Membres' : group.name.text.trim()),
          content: SizedBox(
            width: 360,
            child: ListView(shrinkWrap: true, children: [
              for (final name in everyone)
                CheckboxListTile(
                  dense: true,
                  value: picked.contains(name),
                  title: Text(name),
                  onChanged: (on) => setDialog(() => on == true ? picked.add(name) : picked.remove(name)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('OK')),
          ],
        ),
      ),
    );
    if (done == true) {
      _changed(() => group.members
        ..clear()
        ..addAll(picked));
    }
  }

  Future<bool> _confirmLeave() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Quitter sans enregistrer?'),
          content: const Text('Tes changements aux groupes seront perdus.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Rester')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Quitter')),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Groupes de choix'),
          actions: [
            if (groups != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  onPressed: _dirty && !_saving ? _save : null,
                  child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
                ),
              ),
          ],
        ),
        floatingActionButton: groups == null
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _changed(() => groups.add(_EditableGroup('', const []))),
                icon: const Icon(Icons.add),
                label: const Text('Groupe'),
              ),
        body: groups == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                    const Text(
                      'Les mauvais choix d\'une personne viennent des gens qui partagent un groupe avec elle. '
                      'Une personne peut être dans plusieurs groupes. Les noms tapés dans une question passent avant.',
                      style: TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    _venn(groups),
                    const SizedBox(height: 16),
                    for (final (i, g) in groups.indexed) ...[_card(i, g), const SizedBox(height: 12)],
                    _ungrouped(groups),
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _venn(List<_EditableGroup> groups) {
    if (groups.isEmpty) return const SizedBox.shrink();
    _shown.removeWhere((g) => !groups.contains(g));
    String nameOf(int i) => groups[i].name.text.trim().isEmpty ? 'Groupe ${i + 1}' : groups[i].name.text.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Which groups to draw: picking a 4th drops the oldest pick.
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, g) in groups.indexed)
              FilterChip(
                label: Text(nameOf(i)),
                selected: _shown.contains(g),
                selectedColor: _color(i).withValues(alpha: 0.35),
                side: BorderSide(color: _color(i)),
                onSelected: (on) => setState(() {
                  if (!on) {
                    _shown.remove(g);
                  } else {
                    _shown.add(g);
                    if (_shown.length > VennDiagram.maxSets) _shown.removeAt(0);
                  }
                }),
              ),
          ]),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.text_fields), label: Text('Noms')),
                ButtonSegment(value: true, icon: Icon(Icons.visibility_outlined), label: Text('Yeux')),
              ],
              selected: {_showEyes},
              onSelectionChanged: (v) => setState(() => _showEyes = v.first),
            ),
          ),
          const SizedBox(height: 28),
          if (_shown.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Text('Choisis jusqu\'à 3 groupes à afficher.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
            )
          else
            VennDiagram(
              sets: [
                for (final g in groups)
                  if (_shown.contains(g))
                    VennSet(name: nameOf(groups.indexOf(g)), members: g.members, color: _color(groups.indexOf(g))),
              ],
              person: _showEyes ? _eyes : null,
            ),
        ]),
      ),
    );
  }

  /// A person's cropped eyes, small (their name when they have no photo).
  Widget _eyes(String name) {
    final id = widget.eyes[name];
    if (id == null) return Text(name, style: const TextStyle(fontSize: 12));
    return SizedBox(width: 64, height: 27, child: EyePhoto(photoId: id, radius: 4));
  }

  Widget _card(int i, _EditableGroup group) {
    // A person's wrong choices: everyone sharing any of their groups. Those
    // with fewer than 3 get random names added by the game.
    final short = [
      for (final name in group.members)
        if (_choicesFor(name) < 3) name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: _color(i), width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: group.name,
                decoration: const InputDecoration(hintText: 'Nom du groupe (ex. : Enfants)', border: InputBorder.none),
                style: TextStyle(color: _color(i), fontWeight: FontWeight.bold, fontSize: 18),
                onChanged: (_) => _changed(() {}),
              ),
            ),
            IconButton(
              tooltip: 'Supprimer le groupe',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _changed(() => _groups!.removeAt(i).name.dispose()),
            ),
          ]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final name in group.members.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
              InputChip(label: Text(name), onDeleted: () => _changed(() => group.members.remove(name))),
            ActionChip(
              avatar: const Icon(Icons.person_add_alt, size: 18),
              label: const Text('Choisir'),
              onPressed: () => _pickMembers(group),
            ),
          ]),
          if (short.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Moins de 3 autres noms pour ${short.join(', ')} (tous groupes confondus) : '
              'le jeu complète avec des noms pris au hasard.',
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ]),
      ),
    );
  }

  /// How many other names [name] can get as wrong choices from its groups.
  int _choicesFor(String name) => {
        for (final g in _groups ?? const <_EditableGroup>[])
          if (g.members.contains(name)) ...g.members,
      }.where((n) => n != name).length;

  Widget _ungrouped(List<_EditableGroup> groups) {
    final alone = [
      for (final name in _everyone)
        if (!groups.any((g) => g.members.contains(name))) name,
    ];
    if (alone.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Sans groupe', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Leurs mauvais choix viennent de tout le monde (ou selon le réglage de leur question).',
          style: TextStyle(fontSize: 12, color: Colors.white54),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final n in alone) Chip(label: Text(n))]),
      ]),
    );
  }
}
