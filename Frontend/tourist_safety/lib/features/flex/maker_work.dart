// lib/features/flex/maker_work.dart
//
// While Saarthi makes something of a wish: the photos it likes come up one after the other, and what it does stands beside them.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import 'maker.dart';
import 'photo_facts.dart';
import 'wish.dart';

class MakerWork extends StatelessWidget {
  const MakerWork({super.key, required this.m, required this.inset, this.battery});

  final Maker m;
  final EdgeInsets inset;

  /// How full it is, when that is low.
  final int? battery;

  static String _time(Duration d) =>
      d.inSeconds < 60 ? 'About ${math.max(1, (d.inSeconds / 5).ceil()) * 5} s' : 'About ${(d.inSeconds / 60).ceil()} min';

  @override
  Widget build(BuildContext context) {
    final w = m.wish!, pace = w.pace ?? Pace.now, looking = m.stage == MakerStage.looking, planning = m.stage == MakerStage.planning;
    final at = planning ? 2 : (looking ? 1 : 0);
    final steps = [
      (Iconsax.gallery, 'Your photos of ${w.when.isEmpty ? 'these days' : w.when}', at == 0 && m.of > 0 ? '${m.done} of ${m.of}' : null),
      (Iconsax.eye, pace == Pace.now ? 'A quick look at the best' : 'A look at each', looking && m.of > 0 ? '${m.done} of ${m.of}' : null),
      if (pace == Pace.best) (Iconsax.magicpen, 'Three ways to tell it', null),
    ];
    return ListView(
      padding: inset.add(const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.lg)),
      children: [
        SizedBox(height: math.max(200, MediaQuery.sizeOf(context).height * 0.34), child: _Table(m)),
        const SizedBox(height: AppSpacing.lg),
        Text(
          w.label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 20, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.lg),
        for (final (i, (icon, text, count)) in steps.indexed) _Step(icon: icon, text: text, count: count, done: i < at, on: i == at),
        const SizedBox(height: AppSpacing.sm),
        ClipRRect(
          borderRadius: AppRadii.pillAll,
          child: LinearProgressIndicator(
            value: planning || m.of == 0 ? null : m.done / m.of,
            minHeight: 5,
            color: AppColors.primary,
            backgroundColor: AppColors.primary.withValues(alpha: 0.14),
          ),
        ),
        SizedBox(
          height: 30 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0),
          child: Align(
            alignment: Alignment.bottomRight,
            child: Text(switch (m.left) {
              final d? => _time(d),
              _ => '',
            }, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          ),
        ),
        if (battery case final b?) ...[
          const SizedBox(height: AppSpacing.sm),
          PointLine(icon: Iconsax.battery_empty_1, text: 'Battery at $b %. Better with a charger.', color: AppColors.warningText),
        ],
        if (pace != Pace.now) ...[
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            onPressed: looking || planning ? m.enough : null,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            icon: const Icon(Iconsax.play, size: 18),
            label: const Text('Show me now'),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'You can go on using Saarthi. It tells you when it is ready.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
          ),
        ],
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.text, required this.count, required this.done, required this.on});

  final IconData icon;
  final String text;
  final String? count;
  final bool done, on;

  @override
  Widget build(BuildContext context) {
    final c = done ? AppColors.success : (on ? AppColors.primary : AppColors.textHint);
    return Semantics(
      label:
          '$text${done
              ? ', done'
              : on
              ? ', in work'
              : ''}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
              child: IconDisc(done ? Icons.check_rounded : icon, key: ValueKey(done), color: c, size: 32),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.3,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  color: on || done ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
            ),
            if (count case final n?)
              Text(
                n,
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
          ],
        ),
      ),
    );
  }
}

/// The good ones land on a pile, as prints do on a table. Not more than one a second, and none while nobody could see it.
class _Table extends StatefulWidget {
  const _Table(this.m);

  final Maker m;

  @override
  State<_Table> createState() => _TableState();
}

class _TableState extends State<_Table> {
  final _down = <(PhotoFacts, Uint8List)>[];
  late final Timer _tick;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 900), (_) => unawaited(_next()));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  Future<void> _next() async {
    final p = widget.m.glimpse;
    if (_busy || p == null || !TickerMode.valuesOf(context).enabled || _down.any((d) => d.$1.id == p.id)) return;
    _busy = true;
    final bytes = await widget.m.thumb(p);
    _busy = false;
    if (bytes == null || !mounted) return;
    setState(() {
      _down.add((p, bytes));
      if (_down.length > 5) _down.removeAt(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: LayoutBuilder(
            builder: (_, box) {
              final side = box.maxWidth * 0.62;
              return Stack(
                alignment: Alignment.center,
                children: [
                  if (_down.isEmpty)
                    for (final i in const [0, 1, 2])
                      Transform.rotate(
                        angle: (i - 1) * 0.12,
                        child: _Print(
                          side: side,
                          child: ColoredBox(
                            color: AppColors.surfaceVariant,
                            child: i == 2 ? Icon(Iconsax.gallery, size: 34, color: AppColors.textHint) : null,
                          ),
                        ),
                      ),
                  for (final (i, (p, bytes)) in _down.indexed)
                    TweenAnimationBuilder<double>(
                      key: ValueKey(p.id),
                      tween: Tween(begin: still ? 1 : 0, end: 1),
                      duration: AppMotion.long,
                      curve: Curves.easeOutCubic,
                      builder: (_, k, child) => Opacity(
                        opacity: k.clamp(0, 1),
                        child: Transform.translate(
                          offset: Offset(((p.id * 37) % 41 - 20) * 1.1, ((p.id * 53) % 31 - 15) - (1 - k) * 60),
                          child: Transform.rotate(
                            angle: ((p.id * 29 + i) % 13 - 6) * 0.022,
                            child: Transform.scale(scale: 1.25 - 0.25 * k, child: child),
                          ),
                        ),
                      ),
                      child: _Print(
                        side: side,
                        child: Image.memory(bytes, fit: BoxFit.cover, alignment: p.focus, gaplessPlayback: true),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Print extends StatelessWidget {
  const _Print({required this.side, required this.child});

  final double side;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: side,
    height: side * 1.12,
    padding: EdgeInsets.fromLTRB(side * 0.05, side * 0.05, side * 0.05, side * 0.16),
    decoration: const BoxDecoration(
      color: Color(0xFFFDFCF9),
      borderRadius: BorderRadius.all(Radius.circular(5)),
      boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 5))],
    ),
    child: child,
  );
}
