import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

import '../models/choice_group.dart';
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
/// On save the face is uploaded as is (shown at the reveal) and the eyes
/// are cut out of it in the browser and uploaded separately (shown during
/// the question - players never get the full face before the reveal).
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

class _QuestionEditorScreenState extends State<QuestionEditorScreen> {
  static const _otherCount = 3;

  late final _answer = TextEditingController(text: widget.question?.answer);
  late RandomFrom _randomFrom = widget.question?.randomFrom ?? RandomFrom.auto;

  late final _others = List.generate(
    _otherCount,
    (i) => TextEditingController(
      text: i < (widget.question?.choices.length ?? 0) ? widget.question!.choices[i] : '',
    ),
  );
  final _focusNodes = List.generate(_otherCount + 1, (_) => FocusNode());

  FacePhoto? _face;
  MemoryImage? _faceImage;
  Rect? _eyeRect;
  late double _eyeAngle = widget.question?.eyeAngle ?? 0;
  late EyeShape _eyeShape =
      widget.question == null ? EyeShape.circles : EyeShape.fromName(widget.question?.eyeShape);
  late double _eyeSpacing = widget.question?.eyeSpacing ?? kDefaultEyeSpacing;
  late ChristmasCharacter? _character = ChristmasCharacter.fromName(widget.question?.character);

  /// A new face photo was picked: upload it on save.
  bool _faceChanged = false;

  /// The eye box moved (or the face changed): cut and upload the eyes.
  bool _cropChanged = false;

  /// The face's outline in the photo, found by the face detector; null
  /// when none was found (a dog...) - the cut-out is then an oval guessed
  /// from the eyes.
  FaceLandmarks? _marks;

  /// The eye box is still where it started on a new photo: put it on the
  /// eyes as soon as the face detector finds them.
  bool _autoEyes = false;

  /// Paste a copied photo (Ctrl+V) instead of picking a file.
  late final JSFunction _onPaste = (web.ClipboardEvent e) {
    _paste(e);
  }.toJS;

  /// The detection running for the current face photo.
  Future<void>? _detection;
  bool _detecting = false;

  /// The cut-out shown in the reveal preview (made on demand).
  FaceCutout? _previewCutout;
  bool _showRevealPreview = false;

  bool _loadingFace = false;
  bool _dragging = false;
  bool _busy = false;

  bool get _isNew => widget.question == null;

  @override
  void initState() {
    super.initState();
    final faceId = widget.question?.facePhotoId;
    if (faceId != null) _loadExistingFace(faceId);
    web.document.addEventListener('paste', _onPaste);
  }

  @override
  void dispose() {
    web.document.removeEventListener('paste', _onPaste);
    _answer.dispose();
    for (final c in _others) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _loadExistingFace(String photoId) async {
    setState(() => _loadingFace = true);
    try {
      final face = await prepareFacePhoto(await widget.api.downloadPhoto(photoId));
      if (!mounted) return;
      final saved = widget.question?.eyeRect;
      setState(() {
        _setFace(face);
        _eyeRect = saved ?? EyeCropper.initial(_faceSize!);
        _autoEyes = saved == null;
        // Never cropped (a question from before the crop existed): save the
        // default crop even if the box isn't touched.
        _cropChanged = saved == null;
      });
    } catch (e) {
      _showError('Impossible de charger la photo : $e');
    } finally {
      if (mounted) setState(() => _loadingFace = false);
    }
  }

  void _setFace(FacePhoto face) {
    _face = face;
    _faceImage = MemoryImage(face.bytes);
    _marks = null;
    _previewCutout = null;
    _detection = _detect(face);
  }

  /// Called from inside setState (via _setFace): flags are set directly.
  Future<void> _detect(FacePhoto face) async {
    _detecting = true;
    final marks = await detectFace(face.bytes);
    if (!mounted || _face != face) return;
    setState(() {
      _marks = marks;
      _detecting = false;
      _previewCutout = null;
      final box = _autoEyes && marks != null ? eyeBoxFor(marks, _faceSize!, kEyeAspect) : null;
      if (box != null) {
        _eyeRect = box.rect;
        _eyeAngle = box.angle;
        _eyeSpacing = box.spacing.clamp(kMinEyeSpacing, kMaxEyeSpacing);
        _cropChanged = true;
      }
      _autoEyes = false;
    });
    if (_showRevealPreview) _makePreview();
  }

  /// The face the cut-out follows: the detected one, or an oval guessed
  /// from the eye box.
  FaceLandmarks get _cutoutMarks => _marks ?? fallbackLandmarks(_eyeRect!, _eyeAngle, _faceSize!.aspectRatio);

  /// Whether saving must make and upload a new cut-out.
  bool get _cutoutNeeded =>
      _faceChanged ||
      widget.question?.cutoutPhotoId == null ||
      // Cut-outs from before the nose/lip were recorded.
      widget.question?.noseAt == null ||
      // The eye box moved: the oval fallback follows it, and an older
      // cut-out may have been that oval (made where no face was found, e.g.
      // on a phone) even though a face is found now.
      _cropChanged;

  Future<void> _makePreview() async {
    final face = _face;
    if (face == null || _eyeRect == null) return;
    await _detection;
    final cutout = await cutOutFace(face, _cutoutMarks);
    if (mounted && _face == face) setState(() => _previewCutout = cutout);
  }

  Size? get _faceSize => _face == null ? null : Size(_face!.width.toDouble(), _face!.height.toDouble());

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    await _usePhoto(await file.readAsBytes());
  }

  /// A photo copied elsewhere (a Facebook photo, a screenshot...) and
  /// pasted with Ctrl+V.
  Future<void> _paste(web.ClipboardEvent event) async {
    final files = event.clipboardData?.files;
    if (files == null || _busy || _loadingFace) return;
    for (var i = 0; i < files.length; i++) {
      final file = files.item(i);
      if (file != null && file.type.startsWith('image/')) {
        event.preventDefault();
        final buffer = await file.arrayBuffer().toDart;
        await _usePhoto(buffer.toDart.asUint8List());
        return;
      }
    }
  }

  Future<void> _usePhoto(Uint8List bytes) async {
    setState(() => _loadingFace = true);
    try {
      final face = await prepareFacePhoto(bytes);
      if (!mounted) return;
      setState(() {
        _setFace(face);
        _eyeRect = EyeCropper.initial(_faceSize!);
        _autoEyes = true;
        _eyeAngle = 0;
        // Two round eyes by default: they read better through the
        // characters than the oval.
        _eyeShape = EyeShape.circles;
        _faceChanged = true;
        _cropChanged = true;
      });
    } catch (e) {
      _showError('Impossible de lire cette photo : $e');
    } finally {
      if (mounted) setState(() => _loadingFace = false);
    }
  }

  Future<void> _rotate({required bool clockwise}) async {
    final face = _face;
    if (face == null) return;
    setState(() => _loadingFace = true);
    try {
      final rotated = await rotateFace(face, clockwise: clockwise);
      if (!mounted) return;
      setState(() {
        _setFace(rotated);
        // The old box means nothing on the turned photo: start over.
        _eyeRect = EyeCropper.initial(_faceSize!);
        _autoEyes = true;
        _eyeAngle = 0;
        _faceChanged = true;
        _cropChanged = true;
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
    if (_face == null || _eyeRect == null) {
      _showError('Choisis la photo du visage.');
      return;
    }
    if (answer.isEmpty) {
      _showError('Écris la bonne réponse.');
      return;
    }
    setState(() => _busy = true);
    try {
      // The cut-out first: its nose/lip positions are saved with the question.
      FaceCutout? cutout;
      if (_cutoutNeeded) {
        await _detection;
        cutout = await cutOutFace(_face!, _cutoutMarks);
      }
    final input = QuestionInput(
      quizId: widget.quizId,
      answer: answer,
      choices: [
        for (final c in _others)
          if (c.text.trim().isNotEmpty) c.text.trim(),
      ],
      eyeRect: _eyeRect,
      eyeAngle: _eyeAngle,
      eyeShape: _eyeShape.name,
      eyeSpacing: _eyeSpacing,
      faceAspect: _faceSize?.aspectRatio,
      cutoutAspect: cutout?.aspect ?? widget.question?.cutoutAspect,
      noseAt: cutout?.nose ?? widget.question?.noseAt,
      lipAt: cutout?.lip ?? widget.question?.lipAt,
      character: _character?.name,
      randomFrom: _randomFrom,
    );
      final saved = _isNew
          ? await widget.api.addQuestion(input)
          : await widget.api.updateQuestion(widget.question!.id, input);
      if (_faceChanged) await widget.api.uploadFace(saved.id, _face!.bytes);
      if (_cropChanged) await widget.api.uploadEyes(saved.id, await cropEyes(
          _face!,
          _eyeRect!,
          angleDegrees: _eyeAngle,
          circlesOnly: _eyeShape == EyeShape.circles,
          spacing: _eyeSpacing,
        ));
      if (cutout != null) await widget.api.uploadCutout(saved.id, cutout.bytes);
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
                'Autres choix (laisse vide pour que le jeu en choisisse au hasard) :',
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
              const SizedBox(height: 16),
              // Used when the names above are left empty.
              DropdownButtonFormField<RandomFrom>(
                initialValue: _randomFrom,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Choix au hasard parmi'),
                items: [
                  for (final r in RandomFrom.values) DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) => setState(() => _randomFrom = r ?? RandomFrom.auto),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy || _loadingFace ? null : _save,
                child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _faceSection() {
    if (_loadingFace) {
      return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
    }
    final face = _faceImage;
    final rect = _eyeRect;
    final size = _faceSize;
    if (face == null || rect == null || size == null) {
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
              SizedBox(height: 4),
              Text('ou colle-la ici (Ctrl+V)', style: TextStyle(fontSize: 12, color: Colors.white60)),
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
          selected: {_eyeShape},
          onSelectionChanged: (selected) => setState(() {
            _eyeShape = selected.first;
            _cropChanged = true;
            // Space the circles like the eyes the detector found.
            final marks = _marks;
            final box = marks == null ? null : eyeBoxFor(marks, _faceSize!, kEyeAspect);
            if (_eyeShape == EyeShape.circles && box != null && _eyeRect != null) {
              _eyeSpacing = (box.spacing * box.rect.width / _eyeRect!.width).clamp(kMinEyeSpacing, kMaxEyeSpacing);
            }
          }),
        ),
      ),
      const SizedBox(height: 8),
      EyeCropper(
        image: face,
        imageSize: size,
        rect: rect,
        angleDegrees: _eyeAngle,
        shape: _eyeShape,
        spacing: _eyeSpacing,
        onDragging: (dragging) => setState(() => _dragging = dragging),
        onChanged: (r) => setState(() {
          _eyeRect = r;
          _cropChanged = true;
          _autoEyes = false;
          if (_marks == null) _previewCutout = null;
        }),
      ),
      if (_eyeShape == EyeShape.circles) ...[
        Row(children: [
          const Icon(Icons.compress, size: 20),
          Expanded(
            child: Slider(
              value: _eyeSpacing.clamp(kMinEyeSpacing, kMaxEyeSpacing),
              min: kMinEyeSpacing,
              max: kMaxEyeSpacing,
              onChanged: (v) => setState(() {
                _eyeSpacing = v;
                _cropChanged = true;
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
            value: _eyeAngle,
            min: -30,
            max: 30,
            divisions: 60,
            label: '${_eyeAngle.round()}°',
            onChanged: (a) => setState(() {
              _eyeAngle = a;
              _cropChanged = true;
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
              _eyeRect = EyeCropper.resize(rect, w, size);
              _cropChanged = true;
            }),
          ),
        ),
        const Icon(Icons.zoom_in, size: 20),
      ]),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (_detecting)
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
        else
          Icon(_marks != null ? Icons.face_retouching_natural : Icons.info_outline, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            _detecting
                ? 'Recherche du visage…'
                : _marks != null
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
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Changer la photo'),
        ),
      ]),
    ]);
  }

  Widget _characterSection() {
    final face = _faceImage;
    final rect = _eyeRect;
    final size = _faceSize;
    final preview = _character ?? ChristmasCharacter.snowman;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 120,
        child: Column(children: [
          CharacterFrame(
            character: preview,
            reveal: _showRevealPreview && _previewCutout != null ? 1 : 0,
            cutout: _showRevealPreview && _previewCutout != null ? MemoryImage(_previewCutout!.bytes) : null,
            faceBox: _previewCutout == null || rect == null
                ? null
                : FaceBox(
                    eyeRect: rect,
                    angle: _eyeAngle,
                    cutoutAspect: _previewCutout!.aspect,
                    nose: _previewCutout!.nose,
                    lip: _previewCutout!.lip,
                  ),
            shape: _eyeShape,
            spacing: _eyeSpacing,
            eyes: face == null || rect == null || size == null
                ? const Center(child: Icon(Icons.visibility, color: Colors.white54))
                : CroppedImage(image: face, imageAspect: size.aspectRatio, rect: rect, angleDegrees: _eyeAngle),
          ),
          if (_character == null)
            const Text('(exemple)', style: TextStyle(fontSize: 11, color: Colors.white54)),
          if (face != null)
            TextButton(
              onPressed: () {
                setState(() => _showRevealPreview = !_showRevealPreview);
                if (_showRevealPreview && _previewCutout == null) _makePreview();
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
