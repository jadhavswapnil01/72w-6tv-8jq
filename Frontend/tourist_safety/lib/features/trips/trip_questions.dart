import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../app/theme/tokens.dart';
import '../../core/photos/photo_editor.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import 'trip_api.dart';

/// What the traveller answered: by question id, and the photos, files and voice notes sent as answers.
@immutable
class TripAnswers {
  const TripAnswers({this.answers = const {}, this.files = const []});

  final Map<String, String> answers;
  final List<TripInput> files;

  bool get isEmpty => answers.isEmpty && files.isEmpty;
}

/// The questions a read plan still has, one card each, in the quickest form that fits: a yes or a no, a tap on
/// one of a few choices ("Something else" opens a box), or a longer answer to type, say or send as a photo or a
/// file. Answers are optional; whatever is left open is left to Saarthi to work out.
class TripQuestions extends StatefulWidget {
  const TripQuestions({super.key, required this.questions, required this.onChanged});

  final List<TripQuestion> questions;
  final ValueChanged<TripAnswers> onChanged;

  @override
  State<TripQuestions> createState() => _TripQuestionsState();
}

class _TripQuestionsState extends State<TripQuestions> {
  static const _maxVoice = Duration(minutes: 2);

  final Map<String, String> _picked = {};
  final Map<String, TextEditingController> _typed = {};
  final Map<String, List<TripInput>> _attached = {};
  final Set<String> _other = {};
  AudioRecorder? _rec;
  String? _recording;
  Stopwatch? _clock;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    for (final c in _typed.values) {
      c.dispose();
    }
    unawaited(_rec?.dispose());
    super.dispose();
  }

  TextEditingController _controller(String id) => _typed.putIfAbsent(id, TextEditingController.new);

  String? _answerOf(TripQuestion q) {
    final typed = _typed[q.id]?.text.trim() ?? '';
    final files = _attached[q.id] ?? const [];
    if (q.kind == 'text' || _other.contains(q.id)) {
      if (typed.isNotEmpty) return typed;
      if (files.isNotEmpty) return 'Sent as ${files.length == 1 ? files.first.kind : 'attachments'} (see "Answer: ${_short(q.text)}")';
      return null;
    }
    return _picked[q.id];
  }

  void _changed() {
    final answers = <String, String>{};
    final files = <TripInput>[];
    for (final q in widget.questions) {
      final a = _answerOf(q);
      if (a == null) continue;
      answers[q.id] = a;
      files.addAll(_attached[q.id] ?? const []);
    }
    setState(() {});
    widget.onChanged(TripAnswers(answers: answers, files: files));
  }

  String _short(String t) => t.length <= 60 ? t : '${t.substring(0, 57)}...';

  bool _answered(TripQuestion q) => _answerOf(q) != null;

  // -------------------------------------------------------------------------------------- attaching

  Future<void> _photo(TripQuestion q) async {
    try {
      final from = await showModalBottomSheet<ImageSource>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Iconsax.camera),
                title: const Text('Take a photo'),
                onTap: () => Navigator.pop(c, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Iconsax.gallery),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(c, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
      if (from == null || !mounted) return;
      final picked = from == ImageSource.camera
          ? [?await PhotoEditor.pick(context, ImageSource.camera, imageQuality: 85, touchUp: false)]
          : await PhotoEditor.pickMany(context, limit: 3, touchUp: false);
      _attach(q, [for (final x in picked) TripInput(path: x, mime: mimeFor(x), name: _label(q), kind: 'photo')]);
    } catch (_) {
      _snack('Could not open the photos.');
    }
  }

  Future<void> _file(TripQuestion q) async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'txt', 'ics', 'eml'],
      );
      _attach(q, [
        for (final f in picked)
          if (f.path != null) TripInput(path: f.path!, mime: mimeFor(f.path!), name: _label(q), kind: 'file'),
      ]);
    } catch (_) {
      _snack('Could not open your files.');
    }
  }

  /// The name the reader sees for the file: it says which question the file answers.
  String _label(TripQuestion q) => 'Answer: ${_short(q.text)}';

  void _attach(TripQuestion q, List<TripInput> more) {
    if (more.isEmpty) return;
    (_attached[q.id] ??= []).addAll(more);
    _changed();
  }

  Future<void> _voice(TripQuestion q) async {
    if (_recording != null) {
      final was = _recording;
      await _stop(q.id == was ? q : widget.questions.firstWhere((x) => x.id == was, orElse: () => q));
      if (was == q.id) return;
    }
    final rec = _rec ??= AudioRecorder();
    if (!await rec.hasPermission()) {
      _snack('Saarthi needs the microphone to hear your answer. Allow it in Settings.');
      return;
    }
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'trip_voice'));
    await dir.create(recursive: true);
    final path = p.join(dir.path, 'answer_${DateTime.now().millisecondsSinceEpoch}.wav');
    await rec.start(
      const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1, autoGain: true, noiseSuppress: true),
      path: path,
    );
    unawaited(HapticFeedback.mediumImpact());
    _clock = Stopwatch()..start();
    setState(() => _recording = q.id);
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      if ((_clock?.elapsed ?? Duration.zero) >= _maxVoice) {
        unawaited(_stop(q));
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _stop(TripQuestion q) async {
    _tick?.cancel();
    final took = _clock?.elapsed ?? Duration.zero;
    String? path;
    try {
      path = await _rec?.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _recording = null);
    if (path == null) return;
    if (took < const Duration(seconds: 1)) {
      _snack('Too short. Hold on a little longer.');
      return;
    }
    _attach(q, [TripInput(path: path, mime: 'audio/wav', name: _label(q), kind: 'voice')]);
  }

  void _snack(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  // ------------------------------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final qs = widget.questions;
    final done = qs.where(_answered).length;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(Iconsax.message_question, size: 34),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      qs.length == 1 ? 'One quick question' : '${qs.length} quick questions',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Answer what you can. Saarthi works out the rest.',
                      style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                    ),
                  ],
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  '$done/${qs.length}',
                  key: ValueKey(done),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: qs.isEmpty ? 0 : done / qs.length),
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 4,
                backgroundColor: AppColors.primary.withValues(alpha: 0.12),
              ),
            ),
          ),
          for (var i = 0; i < qs.length; i++) ...[
            const SizedBox(height: AppSpacing.md),
            _card(context, qs[i], i + 1),
          ],
        ],
      ),
    );
  }

  Widget _card(BuildContext context, TripQuestion q, int n) {
    final scheme = Theme.of(context).colorScheme;
    final answered = _answered(q);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: AppRadii.mdAll,
        border: Border.all(
          color: answered ? const Color(0xFF0E9F6E).withValues(alpha: 0.55) : scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 22,
                height: 22,
                alignment: Alignment.center,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: answered ? const Color(0xFF0E9F6E) : AppColors.primary.withValues(alpha: 0.12),
                ),
                child: answered
                    ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                    : Text('$n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.primary)),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(q.text, style: const TextStyle(fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w600))),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          switch (q.kind) {
            'yes_no' => _yesNo(q),
            'choice' => _choice(context, q),
            _ => _free(context, q),
          },
        ],
      ),
    );
  }

  Widget _yesNo(TripQuestion q) => Row(
    children: [
      for (final o in const ['Yes', 'No']) ...[
        Expanded(
          child: _PickButton(
            label: o,
            icon: o == 'Yes' ? Iconsax.tick_circle : Iconsax.close_circle,
            selected: _picked[q.id] == o,
            onTap: () {
              _picked[q.id] = _picked[q.id] == o ? '' : o;
              if (_picked[q.id]!.isEmpty) _picked.remove(q.id);
              _changed();
            },
          ),
        ),
        if (o == 'Yes') const SizedBox(width: AppSpacing.sm),
      ],
    ],
  );

  Widget _choice(BuildContext context, TripQuestion q) {
    final other = _other.contains(q.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final o in q.options)
              _PickButton(
                label: o,
                selected: !other && _picked[q.id] == o,
                compact: true,
                onTap: () {
                  _other.remove(q.id);
                  if (_picked[q.id] == o) {
                    _picked.remove(q.id);
                  } else {
                    _picked[q.id] = o;
                  }
                  _changed();
                },
              ),
            _PickButton(
              label: 'Something else',
              icon: Iconsax.edit_2,
              selected: other,
              compact: true,
              onTap: () {
                if (other) {
                  _other.remove(q.id);
                } else {
                  _other.add(q.id);
                  _picked.remove(q.id);
                }
                _changed();
              },
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: other ? Padding(padding: const EdgeInsets.only(top: AppSpacing.sm), child: _free(context, q)) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _free(BuildContext context, TripQuestion q) {
    final files = _attached[q.id] ?? const <TripInput>[];
    final recording = _recording == q.id;
    final secs = (_clock?.elapsed ?? Duration.zero).inSeconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller(q.id),
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => _changed(),
          decoration: InputDecoration(
            hintText: q.hint ?? 'Type your answer',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: OutlineInputBorder(borderRadius: AppRadii.mdAll),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            _MiniAction(icon: Iconsax.camera, label: 'Photo', onTap: () => _photo(q)),
            _MiniAction(icon: Iconsax.document_upload, label: 'File', onTap: () => _file(q)),
            _MiniAction(
              icon: recording ? Iconsax.stop_circle : Iconsax.microphone_2,
              label: recording ? 'Stop  ${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}' : 'Say it',
              hot: recording,
              onTap: () => _voice(q),
            ),
          ],
        ),
        if (files.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final f in files)
                  InputChip(
                    avatar: Icon(
                      f.kind == 'voice' ? Iconsax.microphone_2 : (f.kind == 'photo' ? Iconsax.gallery : Iconsax.document_text),
                      size: 15,
                    ),
                    label: Text(f.kind == 'voice' ? 'Voice answer' : (f.kind == 'photo' ? 'Photo' : 'File'), style: const TextStyle(fontSize: 12)),
                    onDeleted: () {
                      _attached[q.id]!.remove(f);
                      _changed();
                    },
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A big tap target for a yes, a no or a choice.
class _PickButton extends StatelessWidget {
  const _PickButton({required this.label, required this.selected, required this.onTap, this.icon, this.compact = false});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final on = AppColors.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 12, vertical: compact ? 9 : 12),
          decoration: BoxDecoration(
            borderRadius: AppRadii.mdAll,
            color: selected ? on.withValues(alpha: 0.14) : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            border: Border.all(color: selected ? on : Colors.transparent, width: 1.4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: selected ? on : null), const SizedBox(width: 6)],
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? on : null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({required this.icon, required this.label, required this.onTap, this.hot = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    final c = hot ? AppColors.error : AppColors.primary;
    return ActionChip(
      avatar: Icon(icon, size: 16, color: c),
      label: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c)),
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: c.withValues(alpha: 0.3)),
      backgroundColor: c.withValues(alpha: 0.07),
    );
  }
}
