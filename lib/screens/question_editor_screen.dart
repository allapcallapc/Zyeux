import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../config/backend_config.dart';
import '../models/question.dart';
import '../services/api.dart';
import '../services/face_cutout.dart';
import '../services/photo_prep.dart';
import '../widgets/characters.dart';
import '../widgets/eye_cropper.dart';

/// Adds or edits one question, in three steps:
///   1. the full face photo, and a box over the eyes
///   2. the Christmas character the eyes peek through (or random)
///   3. the right name and up to 3 other names to offer
/// A question keeps a history of face photos to compare (each with its own
/// eye box); the one shown when saving is the one played. On save each new
/// or changed photo is uploaded as is (shown at the reveal), with the eyes
/// cut out of it in the browser (shown during the question - players never
/// get the full face before the reveal) and the face alone (the reveal).
class QuestionEditorScreen extends StatefulWidget {
  const QuestionEditorScreen({
    super.key,
    required this.api,
    required this.knownNames,
    this.question,
    this.quizId,
  });

  final Api api;

  /// The quiz a new question goes into.
  final int? quizId;

  /// Names used in the other questions, offered as suggestions.
  final List<String> knownNames;

  /// Null for a new question.
  final Question? question;

  @override
  State<QuestionEditorScreen> createState() => _QuestionEditorScreenState();
}

/// One photo of the question's history, as being edited.
class _PhotoDraft {
  _PhotoDraft.fromVersion(PhotoVersion this.saved)
      : eyeRect = saved.eyeRect,
        eyeAngle = saved.eyeAngle,
        eyeShape = EyeShape.fromName(saved.eyeShape),
        eyeSpacing = saved.eyeSpacing,
        faceChanged = false,
        cropChanged = false;

  _PhotoDraft.picked({required this.eyeShape, required this.eyeSpacing})
      : saved = null,
        eyeAngle = 0,
        faceChanged = true,
        cropChanged = true;

  /// What the server has; null until first saved.
  PhotoVersion? saved;

  FacePhoto? face;
  MemoryImage? image;
  bool loading = false;

  Rect? eyeRect;
  double eyeAngle;
  EyeShape eyeShape;
  double eyeSpacing;

  /// A new (or turned) face photo: upload it on save.
  bool faceChanged;

  /// The eye box moved (or the face changed): cut and upload the eyes.
  bool cropChanged;

  /// The face's outline in the photo, found by the face detector; null
  /// when none was found (a dog...) - the cut-out is then an oval guessed
  /// from the eyes.
  FaceLandmarks? marks;
  Future<void>? detection;
  bool detecting = false;

  /// The cut-out shown in the reveal preview (made on demand).
  FaceCutout? previewCutout;

  Size? get faceSize => face == null ? null : Size(face!.width.toDouble(), face!.height.toDouble());

  /// The face the cut-out follows: the detected one, or an oval guessed
  /// from the eye box.
  FaceLandmarks get cutoutMarks => marks ?? fallbackLandmarks(eyeRect!, eyeAngle, faceSize!.aspectRatio);

  /// Whether saving must make and upload a new cut-out.
  bool get cutoutNeeded =>
      faceChanged ||
      saved?.cutoutPhotoId == null ||
      // Cut-outs from before the nose/lip were recorded.
      saved?.noseAt == null ||
      // The oval fallback follows the eye box.
      (marks == null && cropChanged);

  /// Has something to save (only photos that were opened can change).
  bool get dirty => face != null && eyeRect != null && (saved == null || faceChanged || cropChanged || cutoutNeeded);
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

  late ChristmasCharacter? _character = ChristmasCharacter.fromName(widget.question?.character);

  /// The question's photos, oldest first.
  final _drafts = <_PhotoDraft>[];

  /// Removed from the history: deleted on save.
  final _removed = <_PhotoDraft>[];

  /// The photo shown (and played once saved).
  int _shown = 0;

  bool _loadingHistory = false;
  bool _loadingFace = false;
  bool _showRevealPreview = false;
  bool _dragging = false;
  bool _busy = false;

  bool get _isNew => widget.question == null;

  _PhotoDraft? get _d => _drafts.isEmpty ? null : _drafts[_shown];

  @override
  void initState() {
    super.initState();
    if (!_isNew) _loadHistory();
  }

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

  Future<void> _loadHistory() async {
    setState(() => _loadingHistory = true);
    try {
      final versions = await widget.api.photoVersions(widget.question!.id);
      if (!mounted) return;
      setState(() {
        _drafts.addAll(versions.where((v) => v.facePhotoId != null).map(_PhotoDraft.fromVersion));
        final inUse = _drafts.indexWhere((d) => d.saved!.id == widget.question!.photoVersionId);
        _shown = inUse >= 0 ? inUse : (_drafts.isEmpty ? 0 : _drafts.length - 1);
      });
      if (_d != null) _loadFace(_d!);
    } catch (e) {
      _showError('Impossible de charger les photos : $e');
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _loadFace(_PhotoDraft d) async {
    if (d.face != null || d.loading) return;
    setState(() => d.loading = true);
    try {
      final face = await prepareFacePhoto(await widget.api.downloadPhoto(d.saved!.facePhotoId!));
      if (!mounted) return;
      setState(() {
        _setFace(d, face);
        // Never cropped (from before the crop existed): save the default
        // crop even if the box isn't touched.
        d.cropChanged = d.eyeRect == null;
        d.eyeRect ??= EyeCropper.initial(d.faceSize!);
      });
    } catch (e) {
      _showError('Impossible de charger la photo : $e');
    } finally {
      if (mounted) setState(() => d.loading = false);
    }
  }

  void _setFace(_PhotoDraft d, FacePhoto face) {
    d.face = face;
    d.image = MemoryImage(face.bytes);
    d.marks = null;
    d.previewCutout = null;
    d.detection = _detect(d, face);
  }

  /// Called from inside setState (via _setFace): flags are set directly.
  Future<void> _detect(_PhotoDraft d, FacePhoto face) async {
    d.detecting = true;
    final marks = await detectFace(face.bytes);
    if (!mounted || d.face != face) return;
    setState(() {
      d.marks = marks;
      d.detecting = false;
      d.previewCutout = null;
    });
    if (_showRevealPreview && d == _d) _makePreview();
  }

  Future<void> _makePreview() async {
    final d = _d;
    final face = d?.face;
    if (d == null || face == null || d.eyeRect == null) return;
    await d.detection;
    final cutout = await cutOutFace(face, d.cutoutMarks);
    if (mounted && d.face == face) setState(() => d.previewCutout = cutout);
  }

  void _show(int index) {
    setState(() => _shown = index);
    final d = _drafts[index];
    if (d.face == null) _loadFace(d);
    if (_showRevealPreview && d.previewCutout == null) _makePreview();
  }

  /// Adds a photo to the history and shows it (the others stay to compare).
  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    setState(() => _loadingFace = true);
    try {
      final face = await prepareFacePhoto(await file.readAsBytes());
      if (!mounted) return;
      setState(() {
        final d = _PhotoDraft.picked(
          eyeShape: _d?.eyeShape ?? EyeShape.pill,
          eyeSpacing: _d?.eyeSpacing ?? kDefaultEyeSpacing,
        );
        _setFace(d, face);
        d.eyeRect = EyeCropper.initial(d.faceSize!);
        _drafts.add(d);
        _shown = _drafts.length - 1;
      });
      if (_showRevealPreview) _makePreview();
    } catch (e) {
      _showError('Impossible de lire cette photo : $e');
    } finally {
      if (mounted) setState(() => _loadingFace = false);
    }
  }

  /// Takes a photo out of the history (for real on save).
  void _remove(int index) {
    final d = _drafts[index];
    setState(() {
      _drafts.removeAt(index);
      if (d.saved != null) _removed.add(d);
      if (_shown > index) _shown--;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Photo retirée (supprimée en enregistrant).'),
        action: SnackBarAction(
          label: 'Annuler',
          onPressed: () {
            if (!mounted) return;
            setState(() {
              _removed.remove(d);
              final at = math.min(index, _drafts.length);
              _drafts.insert(at, d);
              if (_shown >= at) _shown++;
            });
          },
        ),
      ));
  }

  Future<void> _rotate({required bool clockwise}) async {
    final d = _d;
    final face = d?.face;
    if (d == null || face == null) return;
    setState(() => _loadingFace = true);
    try {
      final rotated = await rotateFace(face, clockwise: clockwise);
      if (!mounted) return;
      setState(() {
        _setFace(d, rotated);
        // The old box means nothing on the turned photo: start over.
        d.eyeRect = EyeCropper.initial(d.faceSize!);
        d.eyeAngle = 0;
        d.faceChanged = true;
        d.cropChanged = true;
      });
    } catch (e) {
      _showError('Impossible de tourner la photo : $e');
    } finally {
      if (mounted) setState(() => _loadingFace = false);
    }
  }

  void _showError(Object e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
  }

  Future<void> _save() async {
    final answer = _answer.text.trim();
    final shown = _d;
    if (shown == null || shown.face == null || shown.eyeRect == null) {
      _showError('Choisis la photo du visage.');
      return;
    }
    if (answer.isEmpty) {
      _showError('Écris la bonne réponse.');
      return;
    }
    setState(() => _busy = true);
    try {
      final input = QuestionInput(
        quizId: widget.quizId,
        answer: answer,
        choices: [
          for (final c in _others)
            if (c.text.trim().isNotEmpty) c.text.trim(),
        ],
        character: _character?.name,
      );
      var question = _isNew
          ? await widget.api.addQuestion(input)
          : await widget.api.updateQuestion(widget.question!.id, input);
      // Every new or changed photo, kept in the history to compare.
      for (final d in _drafts) {
        if (d.dirty) await _savePhoto(question.id, d);
      }
      // The one shown is the one played.
      if (question.photoVersionId != shown.saved!.id) {
        question = await widget.api.usePhotoVersion(question.id, shown.saved!.id);
      }
      for (final d in [..._removed]) {
        await widget.api.deletePhotoVersion(question.id, d.saved!.id);
        _removed.remove(d);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Saves one photo of the history: its eye box, then its images. Safe
  /// to run again after a failure (what's done is marked done).
  Future<void> _savePhoto(int questionId, _PhotoDraft d) async {
    final face = d.face!;
    // The cut-out first: its nose/lip positions are saved with the eye box.
    FaceCutout? cutout;
    if (d.cutoutNeeded) {
      await d.detection;
      cutout = await cutOutFace(face, d.cutoutMarks);
    }
    final box = EyeBoxInput(
      rect: d.eyeRect!,
      angle: d.eyeAngle,
      shape: d.eyeShape.name,
      spacing: d.eyeSpacing,
      faceAspect: d.faceSize!.aspectRatio,
      cutoutAspect: cutout?.aspect ?? d.saved?.cutoutAspect,
      noseAt: cutout?.nose ?? d.saved?.noseAt,
      lipAt: cutout?.lip ?? d.saved?.lipAt,
    );
    d.saved = d.saved == null
        ? await widget.api.addPhotoVersion(questionId, box)
        : await widget.api.updatePhotoVersion(questionId, d.saved!.id, box);
    final id = d.saved!.id;
    if (d.faceChanged) {
      d.saved = await widget.api.uploadVersionImage(questionId, id, 'face', face.bytes);
      d.faceChanged = false;
    }
    if (d.cropChanged) {
      final eyes = await cropEyes(
        face,
        d.eyeRect!,
        angleDegrees: d.eyeAngle,
        circlesOnly: d.eyeShape == EyeShape.circles,
        spacing: d.eyeSpacing,
      );
      d.saved = await widget.api.uploadVersionImage(questionId, id, 'eyes', eyes);
      d.cropChanged = false;
    }
    if (cutout != null) {
      d.saved = await widget.api.uploadVersionImage(questionId, id, 'cutout', cutout.bytes);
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
    final titleStyle = Theme.of(context).textTheme.titleMedium;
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
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            // Dragging the eye box must not scroll the page (phones).
            physics: _dragging ? const NeverScrollableScrollPhysics() : null,
            padding: const EdgeInsets.all(16),
            children: [
              Text('1. Photo du visage', style: titleStyle),
              const SizedBox(height: 8),
              if (_drafts.isNotEmpty) ...[
                _historyStrip(),
                const SizedBox(height: 12),
              ],
              _faceSection(),
              const SizedBox(height: 28),
              Text('2. Personnage', style: titleStyle),
              const SizedBox(height: 8),
              _characterSection(),
              const SizedBox(height: 28),
              Text('3. Noms', style: titleStyle),
              const SizedBox(height: 8),
              _NameField(
                controller: _answer,
                focusNode: _focusNodes[0],
                label: 'Bonne réponse',
                icon: Icons.check_circle,
                knownNames: widget.knownNames,
              ),
              const SizedBox(height: 16),
              const Text(
                'Autres choix (laisse vide pour que le jeu en choisisse au hasard parmi tes autres questions) :',
                style: TextStyle(fontSize: 13, color: Colors.white70),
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
                onPressed: _busy || _loadingFace || _loadingHistory || (_d?.loading ?? false) ? null : _save,
                child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The question's photos side by side: tap one to compare, × to remove
  /// it. The one shown when saving is the one played.
  Widget _historyStrip() {
    final inUseId = widget.question?.photoVersionId;
    final accent = Theme.of(context).colorScheme.primary;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 84,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (var i = 0; i < _drafts.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 8),
              child: _thumbnail(_drafts[i], i, selected: i == _shown, inUse: _drafts[i].saved?.id == inUseId && inUseId != null, accent: accent),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Tooltip(
              message: 'Ajouter une photo',
              child: InkWell(
                onTap: _busy ? null : _pickPhoto,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white38),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.add_a_photo_outlined),
                ),
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 4),
      Text(
        _drafts.length > 1
            ? 'La photo encadrée est celle du jeu une fois enregistrée. Les autres restent ici pour comparer.'
            : 'Ajoute d\'autres photos pour les comparer : celle encadrée en enregistrant sera celle du jeu.',
        style: const TextStyle(fontSize: 12, color: Colors.white60),
      ),
    ]);
  }

  Widget _thumbnail(_PhotoDraft d, int index, {required bool selected, required bool inUse, required Color accent}) {
    final ImageProvider? image = d.image ??
        (d.saved?.facePhotoId == null
            ? null
            : NetworkImage(BackendConfig.photoUrl(d.saved!.facePhotoId!),
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback));
    return Stack(clipBehavior: Clip.none, children: [
      GestureDetector(
        onTap: _busy ? null : () => _show(index),
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? accent : Colors.white24, width: selected ? 3 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(selected ? 7 : 9),
            child: image == null
                ? const Icon(Icons.image_not_supported_outlined)
                : Image(image: image, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image)),
          ),
        ),
      ),
      if (inUse)
        Positioned(
          left: 4,
          bottom: 4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
            child: const Text('en jeu', style: TextStyle(fontSize: 10, color: Colors.white)),
          ),
        ),
      if (!selected)
        Positioned(
          right: -8,
          top: -8,
          child: Material(
            color: Colors.black87,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _busy ? null : () => _remove(index),
              child: const Padding(
                padding: EdgeInsets.all(3),
                child: Tooltip(message: 'Retirer cette photo', child: Icon(Icons.close, size: 16)),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _faceSection() {
    final d = _d;
    if (_loadingFace || _loadingHistory || (d != null && d.loading)) {
      return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
    }
    final face = d?.image;
    final rect = d?.eyeRect;
    final size = d?.faceSize;
    if (d == null || face == null || rect == null || size == null) {
      return InkWell(
        onTap: _pickPhoto,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 180,
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white38),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.add_a_photo, size: 40),
              SizedBox(height: 8),
              Text('Choisir une photo du visage'),
            ]),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text(
        'Place le cadre jaune sur les yeux : glisse-le, ou touche les yeux.',
        style: TextStyle(fontSize: 13, color: Colors.white70),
      ),
      const SizedBox(height: 8),
      Center(
        child: SegmentedButton<EyeShape>(
          segments: [
            for (final shape in EyeShape.values) ButtonSegment(value: shape, label: Text(shape.label)),
          ],
          selected: {d.eyeShape},
          onSelectionChanged: (selected) => setState(() {
            d.eyeShape = selected.first;
            d.cropChanged = true;
          }),
        ),
      ),
      const SizedBox(height: 8),
      EyeCropper(
        image: face,
        imageSize: size,
        rect: rect,
        angleDegrees: d.eyeAngle,
        shape: d.eyeShape,
        spacing: d.eyeSpacing,
        onDragging: (dragging) => setState(() => _dragging = dragging),
        onChanged: (r) => setState(() {
          d.eyeRect = r;
          d.cropChanged = true;
          if (d.marks == null) d.previewCutout = null;
        }),
      ),
      if (d.eyeShape == EyeShape.circles) ...[
        Row(children: [
          const Icon(Icons.compress, size: 20),
          Expanded(
            child: Slider(
              value: d.eyeSpacing.clamp(kMinEyeSpacing, kMaxEyeSpacing),
              min: kMinEyeSpacing,
              max: kMaxEyeSpacing,
              onChanged: (v) => setState(() {
                d.eyeSpacing = v;
                d.cropChanged = true;
              }),
            ),
          ),
          const Icon(Icons.expand, size: 20),
        ]),
        const Text('Écart entre les yeux',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
      Row(children: [
        const Tooltip(message: 'Incliner le cadre', child: Icon(Icons.rotate_left, size: 20)),
        Expanded(
          child: Slider(
            value: d.eyeAngle,
            min: -30,
            max: 30,
            divisions: 60,
            label: '${d.eyeAngle.round()}°',
            onChanged: (a) => setState(() {
              d.eyeAngle = a;
              d.cropChanged = true;
            }),
          ),
        ),
        const Tooltip(message: 'Incliner le cadre', child: Icon(Icons.rotate_right, size: 20)),
      ]),
      const Text('Inclinaison (si la tête est penchée)',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.white54)),
      Row(children: [
        const Icon(Icons.zoom_out, size: 20),
        Expanded(
          child: Slider(
            value: rect.width.clamp(0.1, 1.0),
            min: 0.1,
            max: 1.0,
            onChanged: (w) => setState(() {
              d.eyeRect = EyeCropper.resize(rect, w, size);
              d.cropChanged = true;
            }),
          ),
        ),
        const Icon(Icons.zoom_in, size: 20),
      ]),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (d.detecting)
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
        else
          Icon(d.marks != null ? Icons.face_retouching_natural : Icons.info_outline, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            d.detecting
                ? 'Recherche du visage…'
                : d.marks != null
                    ? 'Visage trouvé : à la révélation, seul le visage apparaît sur le personnage.'
                    : 'Aucun visage trouvé : un ovale autour des yeux sera utilisé.',
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ),
      ]),
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        TextButton.icon(
          onPressed: () => _rotate(clockwise: false),
          icon: const Icon(Icons.rotate_left),
          label: const Text('Tourner'),
        ),
        TextButton.icon(
          onPressed: () => _rotate(clockwise: true),
          icon: const Icon(Icons.rotate_right),
          label: const Text('Tourner'),
        ),
        TextButton.icon(
          onPressed: _pickPhoto,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Ajouter une photo'),
        ),
      ]),
    ]);
  }

  Widget _characterSection() {
    final d = _d;
    final face = d?.image;
    final rect = d?.eyeRect;
    final size = d?.faceSize;
    final preview = _character ?? ChristmasCharacter.snowman;
    final cutout = _showRevealPreview ? d?.previewCutout : null;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 120,
        child: Column(children: [
          CharacterFrame(
            character: preview,
            reveal: cutout != null ? 1 : 0,
            cutout: cutout == null ? null : MemoryImage(cutout.bytes),
            faceBox: cutout == null || rect == null
                ? null
                : FaceBox(
                    eyeRect: rect,
                    angle: d!.eyeAngle,
                    cutoutAspect: cutout.aspect,
                    nose: cutout.nose,
                    lip: cutout.lip,
                  ),
            shape: d?.eyeShape ?? EyeShape.pill,
            spacing: d?.eyeSpacing ?? kDefaultEyeSpacing,
            eyes: face == null || rect == null || size == null
                ? const Center(child: Icon(Icons.visibility, color: Colors.white54))
                : CroppedImage(image: face, imageAspect: size.aspectRatio, rect: rect, angleDegrees: d!.eyeAngle),
          ),
          if (_character == null)
            const Text('(exemple)', style: TextStyle(fontSize: 11, color: Colors.white54)),
          if (face != null)
            TextButton(
              onPressed: () {
                setState(() => _showRevealPreview = !_showRevealPreview);
                if (_showRevealPreview && d?.previewCutout == null) _makePreview();
              },
              child: Text(_showRevealPreview ? 'Voir les yeux' : 'Voir la révélation',
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
            ),
        ]),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(
            label: const Text('Au hasard'),
            selected: _character == null,
            onSelected: (_) => setState(() => _character = null),
          ),
          for (final c in ChristmasCharacter.values)
            ChoiceChip(
              label: Text(c.label),
              selected: _character == c,
              onSelected: (_) => setState(() => _character = c),
            ),
        ]),
      ),
    ]);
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
            constraints: const BoxConstraints(maxHeight: 220, maxWidth: 528),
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
