import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';

/// Feedback while the SOS button is held.
abstract interface class SosHaptics {
  /// The hold started: pulses that grow stronger until the SOS goes.
  void holding();

  /// Let go before the end: stop.
  void released();

  /// The SOS was sent.
  void sent();
}

/// The hold waveform (design D7): 150 ms pulses every 500 ms, rising from soft to full strength.
({List<int> timings, List<int> amplitudes}) holdWaveform(Duration hold) {
  final pulses = math.max(1, hold.inMilliseconds ~/ 500);
  final timings = <int>[0];
  final amplitudes = <int>[0];
  for (var i = 0; i < pulses; i++) {
    if (i > 0) {
      timings.add(350);
      amplitudes.add(0);
    }
    timings.add(150);
    amplitudes.add(pulses == 1 ? 255 : 40 + (215 * i / (pulses - 1)).round());
  }
  return (timings: timings, amplitudes: amplitudes);
}

class DeviceSosHaptics implements SosHaptics {
  const DeviceSosHaptics([this.hold = const Duration(seconds: 5)]);

  final Duration hold;

  @override
  void holding() {
    final w = holdWaveform(hold);
    unawaited(SaarthiCore.vibrateWaveform(w.timings, w.amplitudes).catchError((Object _) {}));
  }

  @override
  void released() => unawaited(SaarthiCore.stopVibration().catchError((Object _) {}));

  @override
  void sent() {
    unawaited(HapticFeedback.heavyImpact());
    unawaited(SaarthiCore.vibrateWaveform(const [0, 400], const [0, 255]).catchError((Object _) {}));
  }
}

/// Hold for 5 s to send an SOS: a ring fills while held, letting go early cancels.
class SosHoldButton extends StatefulWidget {
  const SosHoldButton({
    super.key,
    required this.onSent,
    this.haptics = const DeviceSosHaptics(),
    this.hold = const Duration(seconds: 5),
    this.size = 220,
    this.onAccessibleActivate,
  });

  final VoidCallback onSent;
  final SosHaptics haptics;
  final Duration hold;
  final double size;

  /// Screen-reader and switch-access activation (a double tap cannot hold for 5 s): the screen
  /// starts a countdown with a big Cancel instead.
  final VoidCallback? onAccessibleActivate;

  @override
  State<SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<SosHoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this, duration: widget.hold)
    ..addStatusListener(_onStatus);
  bool _down = false;
  bool _fired = false;

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_down || _fired) return;
    _fired = true;
    widget.haptics.sent();
    widget.onSent();
  }

  void _start(PointerDownEvent _) {
    if (_down) return;
    _down = true;
    _fired = false;
    widget.haptics.holding();
    _progress.forward(from: 0);
  }

  void _end(PointerEvent _) {
    if (!_down) return;
    _down = false;
    if (_fired) return;
    widget.haptics.released();
    _progress.animateBack(0, duration: AppMotion.medium, curve: AppMotion.exit);
  }

  @override
  void dispose() {
    if (_down && !_fired) widget.haptics.released();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.hold.inSeconds;
    return Semantics(
      button: true,
      label: 'Hold for $seconds seconds to send an SOS',
      onTap: widget.onAccessibleActivate,
      customSemanticsActions: {const CustomSemanticsAction(label: 'Send SOS now'): widget.onSent},
      excludeSemantics: true,
      child: Listener(
        onPointerDown: _start,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: SizedBox.square(
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, _) => CustomPaint(
              painter: _RingPainter(
                progress: _progress.value,
                track: AppColors.error.withValues(alpha: 0.18),
                fill: AppColors.error,
              ),
              child: Padding(
                padding: EdgeInsets.all(widget.size * 0.09),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color.lerp(AppColors.error.withValues(alpha: 0.85), AppColors.error, _progress.value),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.error.withValues(alpha: 0.25 + 0.35 * _progress.value),
                        blurRadius: 24 + 24 * _progress.value,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'SOS',
                          style: TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 2),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          _down && !_fired ? 'Keep holding' : 'Hold for $seconds seconds',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.track, required this.fill});

  final double progress;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.035;
    final rect = Offset.zero & size;
    final ring = rect.deflate(stroke / 2);
    canvas.drawArc(ring, 0, 2 * math.pi, false, Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke);
    if (progress <= 0) return;
    canvas.drawArc(ring, -math.pi / 2, 2 * math.pi * progress, false, Paint()
      ..color = fill
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.fill != fill || old.track != track;
}
