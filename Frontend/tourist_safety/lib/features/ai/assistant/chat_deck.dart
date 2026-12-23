import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import 'assistant_tools.dart';

/// What Saarthi did to answer, as a small stack of cards above the reply: the newest step on top and the
/// others peeking out behind it, a card and a half in all. Tap it and the stack fans out into every step and
/// every source, one under the other; tap anywhere else and it folds back. While Saarthi is still working the
/// top card follows the step that is running.
class ThinkingDeck extends StatefulWidget {
  const ThinkingDeck({super.key, required this.steps, required this.sources, this.working = false});

  final List<ToolStep> steps;

  /// The web pages and guides the answer leaned on: `{title, url}`.
  final List<Map<String, Object?>> sources;
  final bool working;

  @override
  State<ThinkingDeck> createState() => _ThinkingDeckState();
}

class _ThinkingDeckState extends State<ThinkingDeck> {
  bool _open = false;

  int get _count => widget.steps.length + widget.sources.length;

  void _toggle(bool open) {
    if (open == _open) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _open = open);
  }

  ToolStep? get _lead => widget.steps.isEmpty ? null : (widget.steps.where((s) => !s.done).lastOrNull ?? widget.steps.last);

  String get _summary {
    final running = widget.steps.where((s) => !s.done).lastOrNull;
    if (running != null) return running.label;
    final n = widget.steps.length;
    final src = widget.sources.length;
    if (n == 0) return src == 1 ? 'Used 1 source' : 'Used $src sources';
    return [n == 1 ? widget.steps.first.label : 'Checked $n things', if (src > 0) src == 1 ? '1 source' : '$src sources'].join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
    final reduce = MediaQuery.disableAnimationsOf(context);
    final width = MediaQuery.sizeOf(context).width * 0.84;
    return TapRegion(
      onTapOutside: (_) => _toggle(false),
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs), // close to the reply it belongs to
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: AnimatedSize(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous.map((w) => Positioned(top: 0, left: 0, right: 0, child: w)), ?current],
              ),
              child: _open ? _fanned(context) : _stack(context),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------------------- folded

  Widget _stack(BuildContext context) {
    // Sources come when the reply below is written: they are counted, but do not push it down.
    final layers = ((widget.steps.isEmpty ? _count : widget.steps.length) - 1).clamp(0, 2);
    return GestureDetector(
      key: const ValueKey('stack'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggle(true),
      child: Semantics(
        button: true,
        label: 'What Saarthi checked: $_summary. Tap to see all.',
        child: SizedBox(
          // Exactly what shows: the front card is 37 high, each card behind it peeks out 7 further.
          height: layers == 0 ? 37 : 35 + layers * 7.0,
          child: Stack(
            clipBehavior: Clip.none, // the front card's soft shadow
            children: [
              for (var i = layers; i >= 1; i--)
                Positioned(
                  left: i * 9.0,
                  right: i * 9.0,
                  top: i * 7.0,
                  height: 35 + _Plate.gap,
                  child: _Plate(opacity: 1 - i * 0.18, shadow: false),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 37 + _Plate.gap,
                child: _Plate(
                  child: Row(
                    children: [
                      _StepMark(step: _lead, working: widget.working && (_lead == null || !_lead!.done)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          layoutBuilder: (current, previous) =>
                              Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                          child: Text(
                            _summary,
                            key: ValueKey(_summary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                          ),
                        ),
                      ),
                      if (_count > 1)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                          child: Text('$_count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.primary)),
                        ),
                      const SizedBox(width: 4),
                      Icon(Iconsax.arrow_down_1, size: 15, color: AppColors.textHint),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------------------- fanned

  Widget _fanned(BuildContext context) {
    var n = 0;
    return Column(
      key: const ValueKey('fan'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggle(false),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6, left: 2),
            child: Row(
              children: [
                Icon(Iconsax.arrow_up_2, size: 14, color: AppColors.textHint),
                const SizedBox(width: 6),
                Text('What Saarthi checked', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.textHint)),
              ],
            ),
          ),
        ),
        for (final s in widget.steps)
          _Rise(
            index: n++,
            child: _Plate(
              child: Row(
                children: [
                  _StepMark(step: s, working: widget.working && !s.done),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (widget.sources.isNotEmpty) ...[
          _Rise(
            index: n++,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4, left: 2),
              child: Text('Sources', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.textHint)),
            ),
          ),
          for (final s in widget.sources) _Rise(index: n++, child: _SourceCard(source: s)),
        ],
      ],
    );
  }
}

/// A card of the deck: the surface every step and source sits on.
class _Plate extends StatelessWidget {
  const _Plate({this.child, this.opacity = 1, this.shadow = true});

  final Widget? child;
  final double opacity;
  final bool shadow;

  /// Room under a card when they lie one below the other.
  static const double gap = 5;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: Container(
        margin: const EdgeInsets.only(bottom: gap),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 8),
        constraints: const BoxConstraints(minHeight: 36),
        decoration: BoxDecoration(
          color: Color.alphaBlend(AppColors.primary.withValues(alpha: 0.05), AppColors.surface),
          borderRadius: AppRadii.mdAll,
          border: Border.all(color: AppColors.border),
          boxShadow: shadow ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 8, offset: const Offset(0, 2))] : null,
        ),
        alignment: Alignment.centerLeft,
        child: child,
      ),
    );
  }
}

/// Each card rises and fades in a beat after the one above it.
class _Rise extends StatelessWidget {
  const _Rise({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 200 + index.clamp(0, 8) * 45),
      curve: Curves.easeOutCubic,
      builder: (_, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * -10), child: c),
      ),
      child: child,
    );
  }
}

class _StepMark extends StatelessWidget {
  const _StepMark({required this.step, required this.working});

  final ToolStep? step;
  final bool working;

  @override
  Widget build(BuildContext context) {
    if (working) {
      return const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8));
    }
    final failed = step?.failed ?? false;
    return Icon(failed ? Iconsax.close_circle : Iconsax.tick_circle, size: 15, color: failed ? AppColors.error : AppColors.primary);
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.source});

  final Map<String, Object?> source;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse('${source['url']}');
    final host = uri?.host.replaceFirst('www.', '') ?? '';
    final title = ('${source['title'] ?? ''}').trim();
    return InkWell(
      borderRadius: AppRadii.mdAll,
      onTap: () {
        if (uri != null && uri.hasScheme) unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      },
      child: _Plate(
        child: Row(
          children: [
            Icon(Iconsax.link_2, size: 15, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? (host.isEmpty ? 'Source' : host) : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                  if (title.isNotEmpty && host.isNotEmpty)
                    Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppColors.textHint)),
                ],
              ),
            ),
            Icon(Iconsax.export_3, size: 14, color: AppColors.textHint),
          ],
        ),
      ),
    );
  }
}
