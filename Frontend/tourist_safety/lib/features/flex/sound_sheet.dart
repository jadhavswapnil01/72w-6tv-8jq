// lib/features/flex/sound_sheet.dart
//
// What a film is heard with: nothing, or a song of theirs. Saarthi listens to it, takes the best part, and they may drag it elsewhere.
import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import 'maker.dart';
import 'song.dart';
import 'template.dart';

/// What they chose: no song means no sound.
class SoundChoice {
  const SoundChoice(this.song, [this.from]);

  final Song? song;
  final double? from;
}

Future<SoundChoice?> showSoundSheet(BuildContext context, Maker m, Template t) => showQuickCard<SoundChoice>(
  context,
  builder: (_) => SoundSheet(song: m.song, from: m.songPart?.from, length: m.sceneOf(t).seconds),
);

class SoundSheet extends StatefulWidget {
  const SoundSheet({super.key, required this.song, required this.from, required this.length});

  final Song? song;
  final double? from;

  /// Seconds of the film.
  final double length;

  @override
  State<SoundSheet> createState() => _SoundSheetState();
}

class _SoundSheetState extends State<SoundSheet> {
  late Song? _song = widget.song;
  late double _from = widget.from ?? 0;
  AudioPlayer? _player;
  bool _hearing = false, _playing = false;
  String? _wrong;
  Timer? _end;
  late final _life = AppLifecycleListener(onHide: _hush);

  double get _long => _song == null ? widget.length : math.min(widget.length, _song!.seconds);

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _end?.cancel();
    _life.dispose();
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _pick() async {
    _hush();
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(type: FileType.audio);
    } catch (e) {
      debugPrint('[flex] songs: $e');
      if (mounted) setState(() => _wrong = 'Your files could not be opened.');
      return;
    }
    final path = file?.path;
    if (path == null || !mounted) return;
    setState(() {
      _hearing = true;
      _wrong = null;
    });
    try {
      final s = await Song.hear(path, p.basenameWithoutExtension(file!.name));
      if (!mounted) return;
      if (s.seconds < 5) throw const FormatException('too short');
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _song = s;
        _from = s.best(widget.length).from;
        _hearing = false;
      });
    } catch (e) {
      debugPrint('[flex] song: $e');
      if (!mounted) return;
      setState(() {
        _hearing = false;
        _wrong = e is FormatException ? 'That is too short for a film.' : 'This file could not be read. MP3 and M4A work.';
      });
    }
  }

  void _hush() {
    _end?.cancel();
    if (_playing && mounted) setState(() => _playing = false);
    unawaited(_player?.stop().catchError((Object e) => debugPrint('[flex] sound: $e')));
  }

  Future<void> _listen() async {
    if (_playing) return _hush();
    setState(() => _playing = true);
    try {
      await (_player ??= AudioPlayer()).play(DeviceFileSource(_song!.path), position: Duration(milliseconds: (_from * 1000).round()));
      if (!mounted || !_playing) return;
      _end = Timer(Duration(milliseconds: (_long * 1000).round()), _hush);
    } catch (e) {
      debugPrint('[flex] sound: $e');
      _hush();
    }
  }

  void _move(double to) => setState(() => _from = to.clamp(0.0, math.max(0.0, _song!.seconds - _long)));

  /// Where it was let go it settles on the nearest beat.
  void _settle() {
    final was = _playing;
    _hush();
    unawaited(HapticFeedback.selectionClick());
    setState(() => _from = _song!.part(_from, _long).from);
    if (was) unawaited(_listen());
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
    alignment: Alignment.topCenter,
    curve: Curves.easeOutCubic,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Sound',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_song == null || _hearing) ..._choose() else ..._tuned(_song!),
        if (_wrong != null) ...[const SizedBox(height: AppSpacing.md), PointLine(icon: Iconsax.info_circle, text: _wrong!)],
      ],
    ),
  );

  List<Widget> _choose() => [
    _Row(
      icon: Iconsax.volume_slash,
      title: 'No sound',
      line: 'Add a song in Instagram later',
      chosen: !_hearing,
      onTap: _hearing ? null : () => Navigator.pop(context, const SoundChoice(null)),
    ),
    const SizedBox(height: AppSpacing.sm),
    _Row(
      icon: Iconsax.musicnote,
      title: _hearing ? 'Listening for the beat' : 'A song on this phone',
      line: _hearing ? 'A few seconds' : 'Photos change on its beat',
      busy: _hearing,
      onTap: _hearing ? null : () => unawaited(_pick()),
    ),
    const SizedBox(height: AppSpacing.md),
    Text('Use a song you are allowed to share.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
  ];

  List<Widget> _tuned(Song s) {
    final best = s.best(_long).from;
    return [
      Row(
        children: [
          Material(
            color: AppColors.primary,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => unawaited(_listen()),
              child: Semantics(
                button: true,
                label: _playing ? 'Stop' : 'Listen',
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: SwapFade(
                      child: Icon(
                        _playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                        key: ValueKey(_playing),
                        size: 28,
                        color: AppColors.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(s.hasBeat ? '${s.tempo} beats a minute' : 'No clear beat', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              ],
            ),
          ),
          TextButton(onPressed: () => unawaited(_pick()), child: const Text('Change')),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      SongStrip(song: s, from: _from, length: _long, onMove: _move, onEnd: _settle),
      const SizedBox(height: AppSpacing.xs),
      Row(
        children: [
          Text(
            '${_clock(_from)} to ${_clock(_from + _long)}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const Spacer(),
          if (s.seconds > _long + 1)
            TextButton.icon(
              onPressed: (best - _from).abs() < 0.05
                  ? null
                  : () {
                      _move(best);
                      _settle();
                    },
              icon: const Icon(Iconsax.magic_star, size: 17),
              label: const Text('Best part'),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(onPressed: () => Navigator.pop(context, const SoundChoice(null)), child: const Text('No sound')),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: FilledButton(onPressed: () => Navigator.pop(context, SoundChoice(s, _from)), child: const Text('Use song')),
          ),
        ],
      ),
    ];
  }

  static String _clock(double s) => '${s ~/ 60}:${(s.floor() % 60).toString().padLeft(2, '0')}';
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.line, this.chosen = false, this.busy = false, this.onTap});

  final IconData icon;
  final String title, line;
  final bool chosen, busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: Material(
      color: AppColors.surfaceVariant,
      borderRadius: AppRadii.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(icon, size: 22, color: AppColors.textPrimary),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(line, style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              if (busy)
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
              else
                Icon(chosen ? Iconsax.tick_circle : Iconsax.arrow_right_3, size: 20, color: chosen ? AppColors.primary : AppColors.textHint),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A whole song as bars; the part under the film is lit and can be dragged.
class SongStrip extends StatelessWidget {
  const SongStrip({super.key, required this.song, required this.from, required this.length, required this.onMove, required this.onEnd});

  final Song song;
  final double from, length;
  final ValueChanged<double> onMove;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth, second = wide / song.seconds;
      void by(double s) {
        onMove(from + s);
        onEnd();
      }

      return Semantics(
        slider: true,
        label: 'Part of the song',
        value: 'from second ${from.round()}',
        increasedValue: 'from second ${(from + 5).round()}',
        decreasedValue: 'from second ${math.max(0, from - 5).round()}',
        onIncrease: () => by(5),
        onDecrease: () => by(-5),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => onMove(from + d.delta.dx / second),
          onHorizontalDragEnd: (_) => onEnd(),
          onTapUp: (d) {
            onMove(d.localPosition.dx / second - length / 2);
            onEnd();
          },
          child: CustomPaint(
            size: Size(wide, 72),
            painter: _Bars(
              song.bars((wide / 5).floor()),
              from / song.seconds,
              math.min(1, (from + length) / song.seconds),
              AppColors.primary,
              AppColors.textHint.withValues(alpha: 0.5),
            ),
          ),
        ),
      );
    },
  );
}

class _Bars extends CustomPainter {
  _Bars(this.bars, this.a, this.b, this.lit, this.quiet);

  final List<double> bars;
  final double a, b;
  final Color lit, quiet;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / bars.length;
    final window = RRect.fromRectAndRadius(Rect.fromLTRB(a * size.width, 0, b * size.width, size.height), const Radius.circular(10));
    canvas.drawRRect(window, Paint()..color = lit.withValues(alpha: 0.12));
    for (final (i, v) in bars.indexed) {
      final x = (i + 0.5) * step, h = math.max(3.0, v * (size.height - 18)), inside = x >= window.left && x <= window.right;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, size.height / 2), width: 3, height: h), const Radius.circular(2)),
        Paint()..color = inside ? lit : quiet,
      );
    }
    canvas.drawRRect(
      window.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = lit,
    );
  }

  @override
  bool shouldRepaint(_Bars o) => o.a != a || o.b != b || o.bars.length != bars.length || o.lit != lit || o.quiet != quiet;
}
