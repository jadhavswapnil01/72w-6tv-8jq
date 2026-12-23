import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// Cards side by side that show there are more: the next one looks in from the edge, dots say where you are, and the
/// first time the row moves a little by itself.
class PeekPager extends StatefulWidget {
  const PeekPager({
    super.key,
    required this.count,
    required this.height,
    required this.itemBuilder,
    this.onPage,
    this.gap = 10,
  });

  final int count;
  final double height;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int>? onPage;
  final double gap;

  @override
  State<PeekPager> createState() => _PeekPagerState();
}

class _PeekPagerState extends State<PeekPager> with SingleTickerProviderStateMixin {
  static const _part = 0.92;

  /// The little move: drawn, not scrolled, so that a tap in the middle of it still counts.
  static final _there = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -34.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 42),
    TweenSequenceItem(tween: Tween(begin: -34.0, end: 0.0).chain(CurveTween(curve: Curves.easeInOutCubic)), weight: 58),
  ]);
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  late PageController _pages = _controller();
  ScrollPosition? _around;
  Timer? _soon;
  int _page = 0;
  bool _nudged = false;

  bool get _more => widget.count > 1;
  PageController _controller() => PageController(viewportFraction: _more ? _part : 1, initialPage: _page);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _around?.removeListener(_look);
    _around = Scrollable.maybeOf(context)?.position;
    if (!_nudged) _around?.addListener(_look);
  }

  @override
  void didUpdateWidget(PeekPager old) {
    super.didUpdateWidget(old);
    if (_page >= widget.count) _page = widget.count > 0 ? widget.count - 1 : 0;
    if ((old.count > 1) != _more) {
      final before = _pages;
      _pages = _controller();
      WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
      WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    }
  }

  @override
  void dispose() {
    _around?.removeListener(_look);
    _soon?.cancel();
    _move.dispose();
    _pages.dispose();
    super.dispose();
  }

  /// Once the row is on screen, and nobody has moved it: the little move.
  void _look() {
    if (_nudged || !_more || !mounted || _soon != null || MediaQuery.disableAnimationsOf(context)) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (top < 0 || top + widget.height > MediaQuery.sizeOf(context).height) return;
    _soon = Timer(const Duration(milliseconds: 900), () {
      _soon = null;
      if (!mounted || _nudged) return;
      _nudged = true;
      _around?.removeListener(_look);
      unawaited(_move.forward(from: 0));
    });
  }

  /// Somebody touches the row: they know.
  void _touched(PointerDownEvent _) {
    _nudged = true;
    if (_move.isAnimating) unawaited(_move.animateTo(1, duration: const Duration(milliseconds: 160)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: widget.height,
          child: Listener(
            onPointerDown: _touched,
            child: AnimatedBuilder(
              animation: _move,
              builder: (context, row) => Transform.translate(offset: Offset(_there.evaluate(_move), 0), child: row),
              child: PageView.builder(
                controller: _pages,
                // The next card may stand in the margin of the page.
                clipBehavior: Clip.none,
                padEnds: false,
                itemCount: widget.count,
                onPageChanged: (i) {
                  _nudged = true;
                  HapticFeedback.selectionClick();
                  setState(() => _page = i);
                  widget.onPage?.call(i);
                },
                itemBuilder: (context, i) => Padding(
                  padding: EdgeInsets.only(right: _more ? widget.gap : 0),
                  child: widget.itemBuilder(context, i),
                ),
              ),
            ),
          ),
        ),
        if (_more)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Row(
              children: [
                PagerDots(count: widget.count, at: _page),
                const Spacer(),
                Text(
                  '${_page + 1} of ${widget.count}',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Where you are in a row: a dot for each card, the current one long.
class PagerDots extends StatelessWidget {
  const PagerDots({super.key, required this.count, required this.at, this.color});

  final int count;
  final int at;
  final Color? color;

  /// More dots than this say nothing.
  static const _most = 8;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? Theme.of(context).colorScheme.primary;
    final shown = count.clamp(0, _most);
    final here = count <= _most ? at : (at * (_most - 1) / (count - 1)).round();
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < shown; i++)
            AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
              curve: AppMotion.standard,
              width: i == here ? 18 : 6,
              height: 6,
              margin: const EdgeInsets.only(right: 5),
              decoration: BoxDecoration(
                color: i == here ? color : color.withValues(alpha: 0.28),
                borderRadius: AppRadii.pillAll,
              ),
            ),
        ],
      ),
    );
  }
}
