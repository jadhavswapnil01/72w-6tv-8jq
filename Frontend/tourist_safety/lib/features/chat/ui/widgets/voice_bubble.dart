import 'package:material_ui/material_ui.dart';

import '../../../../app/theme/tokens.dart';
import '../../data/chat_models.dart';
import '../../voice/voice_player.dart';
import '../../voice/waveform.dart';

String voiceClock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

String spokenLength(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  String unit(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
  return [
    if (m > 0) unit(m, 'minute'),
    if (s > 0 || m == 0) unit(s, 'second'),
  ].join(' ');
}

/// A voice note in a chat: play/pause, its waveform filling as it plays, and its length.
class VoiceBubble extends StatelessWidget {
  const VoiceBubble({
    super.key,
    required this.message,
    required this.playback,
    required this.onToggle,
    this.unavailable = false,
    this.mine = false,
  });

  final ChatMessage message;

  /// This note's playback, when it is the one playing or paused.
  final VoicePlayback? playback;
  final VoidCallback onToggle;
  final bool unavailable;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final length = Duration(milliseconds: message.durationMs ?? 0);
    final playing = playback?.playing ?? false;
    final position = playback?.position ?? Duration.zero;
    final progress = length.inMilliseconds == 0 || playback == null
        ? 0.0
        : (position.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
    final ink = mine ? scheme.onPrimaryContainer : scheme.onSurface;
    final bars = decodeWave(message.waveform);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: playing
              ? 'Pause voice message'
              : 'Play voice message, ${spokenLength(length)}',
          excludeSemantics: true,
          child: IconButton.filledTonal(
            tooltip: playing ? 'Pause' : 'Play',
            onPressed: onToggle,
            icon: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 160,
                height: 28,
                child: CustomPaint(
                  painter: _WavePainter(
                    bars: bars.isEmpty ? List.filled(waveformBars, 0.15) : bars,
                    progress: progress,
                    played: scheme.primary,
                    rest: ink.withValues(alpha: 0.35),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                unavailable
                    ? 'Not available offline'
                    : voiceClock(playback == null ? length : position),
                style: text.labelSmall?.copyWith(
                  color: unavailable
                      ? scheme.error
                      : ink.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.bars,
    required this.progress,
    required this.played,
    required this.rest,
  });

  final List<double> bars;
  final double progress;
  final Color played;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final step = size.width / bars.length;
    final width = step * 0.6;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < bars.length; i++) {
      final h = (size.height * (0.15 + 0.85 * bars[i])).clamp(2.0, size.height);
      final x = i * step + step / 2;
      paint
        ..color = (i + 0.5) / bars.length <= progress ? played : rest
        ..strokeWidth = width;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.progress != progress ||
      old.bars != bars ||
      old.played != played ||
      old.rest != rest;
}
