// lib/features/flex/maker_parts.dart
//
// What the pages for a story and for a trip book share: the preview's pill, the question for the photos, the row of tools, the colours.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import 'look.dart';
import 'maker.dart';

/// What happens with their photos right now, on the foot of the preview.
class StatePill extends StatelessWidget {
  const StatePill(this.say, {super.key});

  final (IconData, String)? say;

  @override
  Widget build(BuildContext context) => SwapFade(
    alignment: Alignment.center,
    child: say == null
        ? const SizedBox(key: ValueKey(''))
        : IgnorePointer(
            key: ValueKey(say!.$2),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 7),
              decoration: const BoxDecoration(color: Color(0xCC14181D), borderRadius: AppRadii.pillAll),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(say!.$1, size: 15, color: Colors.white),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      say!.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
  );
}

/// Asks for their photos, or lets them pick some without a permission.
class AskPhotos extends StatelessWidget {
  const AskPhotos({super.key, required this.m});

  final Maker m;

  Future<void> _allow(BuildContext context) async {
    if (await m.allow() || !context.mounted) return;
    AppFeedback.show(
      context,
      'Saarthi cannot see your photos',
      action: SnackBarAction(label: 'Settings', onPressed: () => unawaited(openAppSettings())),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Row(
      children: [
        const IconDisc(Iconsax.gallery, size: 40),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your photos',
                style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              Text(
                'Never uploaded',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        TextButton(onPressed: () => unawaited(m.pick()), child: const Text('Pick')),
        FilledButton(onPressed: () => unawaited(_allow(context)), child: const Text('Allow')),
      ],
    ),
  );
}

/// On a photo that is not theirs, while they work on it.
class StockMark extends StatelessWidget {
  const StockMark({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: const BoxDecoration(color: Color(0xCC14181D), borderRadius: AppRadii.pillAll),
    child: const Text(
      'Stock photo',
      style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w600, color: Colors.white),
    ),
  );
}

/// Small signs with a word under each.
class ToolRow extends StatelessWidget {
  const ToolRow({super.key, required this.tools, this.on = true, this.before});

  final List<(IconData, String, VoidCallback)> tools;
  final bool on;

  /// Done before any of them.
  final VoidCallback? before;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (icon, label, tap) in tools)
        Expanded(
          child: PressScale(
            child: InkWell(
              borderRadius: AppRadii.mdAll,
              onTap: !on
                  ? null
                  : () {
                      before?.call();
                      tap();
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    Icon(icon, size: 21, color: AppColors.textPrimary),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Its colours, as a dot.
class LookDot extends StatelessWidget {
  const LookDot({super.key, required this.look, required this.on, required this.onTap});

  final Look look;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: 'Colours: ${look.name}',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: on
          ? null
          : () {
              unawaited(HapticFeedback.selectionClick());
              onTap();
            },
      child: SizedBox(
        width: 34,
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
            width: on ? 28 : 22,
            height: on ? 28 : 22,
            padding: EdgeInsets.all(on ? 3 : 0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: on ? AppColors.primary : AppColors.border, width: on ? 2 : 1),
            ),
            child: ClipOval(
              child: CustomPaint(painter: _TwoColours(look.ground, look.accent), size: Size.infinite),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TwoColours extends CustomPainter {
  const _TwoColours(this.a, this.b);

  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = a)
      ..drawPath(
        Path()
          ..moveTo(size.width, 0)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = b,
      );
  }

  @override
  bool shouldRepaint(_TwoColours old) => old.a != a || old.b != b;
}
