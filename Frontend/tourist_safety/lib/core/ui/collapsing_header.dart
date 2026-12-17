// lib/core/ui/collapsing_header.dart
//
// The collapsing header used by identity pages (own profile, another person, a group).
//
//   * [CollapsingAvatarHeader] is a pinned sliver. At rest the avatar is big and centred on the
//     header's tint, with back and the actions floating above it; as the page scrolls it shrinks
//     and travels left, ending as a small avatar next to the back button (one shared motion, not a
//     cross-fade between two avatars), inside the app's floating top bar, which fades in around it
//     (the same bar, status pill and shadow as every other screen).
//   * [HeaderIdentity] is the sliver right under it: name, caption and extras. It scrolls like
//     normal content. When the big name has gone under the bar, [HeaderTitleFade] fades the
//     bar's own small title in.
//   * [OverscrollBackdrop] paints the header colour into the gap that opens when the page is
//     pulled down past the top.
//
// Usage (see profile_screen.dart):
//
//   Stack(children: [
//     OverscrollBackdrop(controller: _scroll, color: tint),
//     CustomScrollView(controller: _scroll, slivers: [
//       SliverPersistentHeader(pinned: true, delegate: CollapsingAvatarHeader(...)),
//       SliverToBoxAdapter(child: HeaderIdentity(nameKey: _fade.anchor, ...)),
//       ...the rest of the page
//     ]),
//   ])
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';

import '../../app/theme/tokens.dart';
import '../../app/widgets/net_status_chip.dart';

/// Geometry shared by every collapsing header.
abstract final class HeaderMetrics {
  /// The bar row (back button, title, actions): the floating top bar's height.
  static const double bar = AppBars.topHeight;
  static const double bigAvatar = 104;
  static const double smallAvatar = 36;
  static const double gapAbove = 8;
  static const double gapBelow = 12;

  /// Where the bar's content starts and ends: its margin plus its padding, as in SaarthiTopBar.
  static const double inner = AppBars.horizontalMargin + AppSpacing.md;

  /// Left edge of the small avatar: right of the 48 dp back button.
  static const double smallAvatarLeft = inner + 48 + 4;

  /// The floating bar's top and bottom edges (the bottom is where the big name counts as under it).
  static double barTop(double topPadding) => topPadding + AppBars.gap;
  static double barBottom(double topPadding) => barTop(topPadding) + bar;

  static double minExtent(double topPadding) => barBottom(topPadding) + AppBars.shadowRoom;
  static double maxExtent(double topPadding) => barBottom(topPadding) + gapAbove + bigAvatar + gapBelow;
}

/// A soft tint of the brand colour over the page: the header's colour.
Color headerTint(BuildContext context) {
  final theme = Theme.of(context);
  return Color.alphaBlend(theme.colorScheme.primary.withValues(alpha: 0.15), theme.scaffoldBackgroundColor);
}

/// 0 while the big name is still below the bar, 1 once it is under it. Driven by where the name
/// really is on screen, so it is right for one-line and two-line names and any text scale.
class HeaderTitleFade extends ValueNotifier<double> {
  HeaderTitleFade({required ScrollController scroll}) : _scroll = scroll, super(0) {
    _scroll.addListener(refresh);
  }

  final ScrollController _scroll;

  /// Put this key on the big name (see [HeaderIdentity.nameKey]).
  final GlobalKey anchor = GlobalKey();

  /// Put this key on the identity block ([HeaderIdentity.boxKey]): the header takes the colour of the part of
  /// it that is right under the header's edge, so header and page never show a seam between them.
  final GlobalKey identity = GlobalKey();

  /// 0: the header is the full tint; 1: the page colour (the tinted block has gone under it).
  final ValueNotifier<double> blend = ValueNotifier(0);

  /// Bottom edge of the bar in screen coordinates (status bar + bar row). Set on every build.
  double barBottom = 0;

  /// The scroll position, for listeners that must follow it in the same frame.
  Listenable get scroll => _scroll;

  double _identityHeight = 0;

  /// How far the identity block has gone under a header that is [maxExtent] tall when open and [minExtent]
  /// when collapsed: 0 while its top is still below the collapsed header's edge, 1 once all of it is under.
  /// Worked out from the scroll offset itself (not from last frame's layout), so it never lags a fast scroll.
  double blendFor(double maxExtent, double minExtent) {
    if (_identityHeight <= 0) return blend.value;
    final pixels = _scroll.hasClients ? _scroll.offset : 0.0;
    final top = maxExtent - pixels; // where the identity block starts on screen
    return ((minExtent - top) / _identityHeight).clamp(0.0, 1.0);
  }

  void refresh() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _measure());
      return;
    }
    _measure();
  }

  void _measure() {
    final id = identity.currentContext?.findRenderObject();
    if (id is RenderBox && id.attached && id.hasSize && id.size.height > 0) {
      _identityHeight = id.size.height;
      final top = id.localToGlobal(Offset.zero).dy;
      final edge = barBottom + AppBars.shadowRoom; // the pinned header's bottom once collapsed
      final b = ((edge - top) / id.size.height).clamp(0.0, 1.0);
      if (b != blend.value) blend.value = b;
    }
    final box = anchor.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    final next = ((barBottom + 6 - bottom) / 24).clamp(0.0, 1.0);
    if (next != value) value = next;
  }

  @override
  void dispose() {
    _scroll.removeListener(refresh);
    blend.dispose();
    super.dispose();
  }
}

/// The pinned bar. [avatar] draws the avatar at the size it is given (it is called every frame
/// of the collapse, so keep it cheap and decode images at a fixed size).
class CollapsingAvatarHeader extends SliverPersistentHeaderDelegate {
  CollapsingAvatarHeader({
    required this.topPadding,
    required this.tint,
    required this.titleFade,
    required this.title,
    required this.avatar,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.onAvatar,
    this.avatarLabel,
  });

  final double topPadding;
  final Color tint;
  final ValueListenable<double> titleFade;
  final String title;
  final String? subtitle;
  final Widget Function(double size) avatar;
  final Widget? leading;
  final List<Widget> actions;
  final VoidCallback? onAvatar;
  final String? avatarLabel;

  @override
  double get minExtent => HeaderMetrics.minExtent(topPadding);

  @override
  double get maxExtent => HeaderMetrics.maxExtent(topPadding);

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final range = maxExtent - minExtent;
    final t = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    // easeOut keeps the avatar at or ahead of the scrolling content, so it never trails below
    // the header's bottom edge.
    final e = Curves.easeOutCubic.transform(t);

    final barTop = HeaderMetrics.barTop(topPadding);

    final size = lerpDouble(HeaderMetrics.bigAvatar, HeaderMetrics.smallAvatar, e)!;
    final left = lerpDouble((width - HeaderMetrics.bigAvatar) / 2, HeaderMetrics.smallAvatarLeft, e)!;
    final top = lerpDouble(
      barTop + HeaderMetrics.bar + HeaderMetrics.gapAbove,
      barTop + (HeaderMetrics.bar - HeaderMetrics.smallAvatar) / 2,
      e,
    )!;
    // The floating bar arrives with the avatar; the tint gives way to the page colour around it.
    final surface = const Interval(0.55, 1, curve: Curves.easeOut).transform(t);
    final radius = BorderRadius.circular(AppBars.radius);

    Widget picture = avatar(size);
    if (onAvatar != null) {
      picture = Semantics(
        button: true,
        label: avatarLabel,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onAvatar, child: picture),
      );
    }

    // The colour right under the header's bottom edge: the tint while the identity block below it is still
    // at its top, then the block's own gradient as it slides under. Matching it means no seam between
    // the photo and the name at any scroll position.
    final fade = titleFade;
    final blend = fade is HeaderTitleFade ? fade.blend : null;
    // A Material (not a ColoredBox) so the back button's and actions' ink shows on the tint.
    final content = Stack(
        fit: StackFit.expand,
        children: [
          if (surface > 0)
            Positioned(
              top: barTop,
              left: AppBars.horizontalMargin,
              right: AppBars.horizontalMargin,
              height: HeaderMetrics.bar,
              child: Opacity(
                opacity: surface,
                child: NetAwareSurface(
                  builder: (context, color, _) => PhysicalModel(
                    color: color,
                    elevation: AppBars.topElevation(theme.brightness),
                    shadowColor: AppBars.topShadowColor(theme.brightness),
                    borderRadius: radius,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            top: barTop,
            left: HeaderMetrics.inner,
            right: HeaderMetrics.inner,
            height: HeaderMetrics.bar,
            child: Row(
              children: [
                leading ?? const SizedBox(width: 48),
                // Where the small avatar lands.
                const SizedBox(width: 4 + HeaderMetrics.smallAvatar + 10),
                Expanded(
                  child: ValueListenableBuilder<double>(
                    valueListenable: titleFade,
                    builder: (context, f, _) => IgnorePointer(
                      child: Opacity(
                        opacity: f,
                        child: Transform.translate(
                          offset: Offset(0, (1 - f) * 6),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                if (subtitle != null)
                                  Text(
                                    subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const NetStatusChip(),
                ...actions,
              ],
            ),
          ),
          Positioned(left: left, top: top, width: size, height: size, child: picture),
        ],
      );
    if (blend == null) {
      return Material(color: Color.lerp(tint, theme.scaffoldBackgroundColor, surface), child: content);
    }
    final f = fade as HeaderTitleFade;
    return AnimatedBuilder(
      animation: Listenable.merge([f.scroll, blend]),
      builder: (context, child) => Material(
        color: Color.lerp(tint, theme.scaffoldBackgroundColor, f.blendFor(maxExtent, minExtent)),
        child: child,
      ),
      child: content,
    );
  }

  @override
  bool shouldRebuild(covariant CollapsingAvatarHeader oldDelegate) => true;
}

/// Name, caption and extras under the header. Fades from the header tint into the page colour.
class HeaderIdentity extends StatelessWidget {
  const HeaderIdentity({
    super.key,
    required this.nameKey,
    required this.name,
    required this.tint,
    this.boxKey,
    this.caption,
    this.loading = false,
    this.children = const [],
  });

  /// [HeaderTitleFade.anchor].
  final Key nameKey;

  /// [HeaderTitleFade.identity].
  final Key? boxKey;
  final String name;
  final String? caption;
  final Color tint;

  /// Draws the block as a skeleton (the name is not known yet).
  final bool loading;

  /// Below the caption: badges, a description, a button.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          key: nameKey,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.15),
        ),
        if (caption != null) ...[
          const SizedBox(height: 4),
          Text(
            caption!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        ...children,
      ],
    );
    if (loading) content = LoadingSkeleton(child: content);
    return DecoratedBox(
      key: boxKey,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tint, theme.scaffoldBackgroundColor],
        ),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: content),
      ),
    );
  }
}

/// When the page is pulled down past the top, the pinned header stays where it is and the content under it
/// (the name) moves down: the gap between them would show the page colour, a visible tear. This paints the
/// header colour behind the header and down into that gap; it is nothing while the page is not being pulled.
///
/// Put it under the scroll view in a Stack. [headerExtent] is the open header's height
/// ([HeaderMetrics.maxExtent]).
class OverscrollBackdrop extends StatelessWidget {
  const OverscrollBackdrop({super.key, required this.controller, required this.color, this.headerExtent = 0});

  final ScrollController controller;
  final Color color;
  final double headerExtent;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final pixels = controller.hasClients ? controller.position.pixels : 0.0;
            final pull = pixels < 0 ? -pixels : 0.0;
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: double.infinity,
                height: pull > 0 ? headerExtent + pull : 0,
                child: ColoredBox(color: color),
              ),
            );
          },
        ),
      ),
    );
  }
}
