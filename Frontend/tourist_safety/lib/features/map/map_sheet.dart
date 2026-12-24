// lib/features/map/map_sheet.dart
//
// The frame of a sheet over the map: low with the map behind it, half, or up to the bar. Pulled below its lowest height it closes.
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';

class MapSheet extends StatefulWidget {
  const MapSheet({
    super.key,
    required this.name,
    required this.low,
    required this.header,
    required this.children,
    required this.onClose,
    this.onHeight,
    this.controller,
    this.maxSize = 0.9,
  });

  /// How much of the screen it takes when it opens.
  static const half = 0.5;

  /// Its list stays where it was while the sheet is away (a place's card was opened from it).
  final String name;

  /// Its lowest height as a share of the screen's.
  final double Function(BuildContext context, double height) low;

  /// Stays while the rest scrolls.
  final Widget header;
  final List<Widget> children;
  final VoidCallback onClose;

  /// It came to rest at another height (a share of the screen).
  final ValueChanged<double>? onHeight;
  final DraggableScrollableController? controller;

  /// The share of the screen it can grow to: up to the bar at the top.
  final double maxSize;

  @override
  State<MapSheet> createState() => _MapSheetState();
}

class _MapSheetState extends State<MapSheet> {
  static const _shut = 0.04;

  bool _closed = false;
  double _low = 0.2, _rest = MapSheet.half;
  ScrollController? _scroll;

  bool _onSize(DraggableScrollableNotification n) {
    if (n.extent <= _shut + 0.01) {
      if (!_closed) {
        _closed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClose());
      }
      return false;
    }
    for (final rest in [_low, MapSheet.half, n.maxExtent]) {
      if ((n.extent - rest).abs() > 0.002 || (rest - _rest).abs() < 0.002) continue;
      _rest = rest;
      final top = _scroll;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Low, it shows what stands first, wherever the list was.
        if (rest == _low && top != null && top.hasClients && top.offset > 0) top.jumpTo(0);
        widget.onHeight?.call(rest);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<DraggableScrollableNotification>(
    onNotification: _onSize,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: LayoutBuilder(
          builder: (context, box) {
            _low = widget.low(context, box.maxHeight);
            return DraggableScrollableSheet(
              controller: widget.controller,
              initialChildSize: MapSheet.half,
              minChildSize: _shut,
              maxChildSize: widget.maxSize.clamp(MapSheet.half + 0.05, 1.0),
              snap: true,
              snapSizes: [_low, MapSheet.half],
              builder: (context, scroll) {
                _scroll = scroll;
                final under = MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom;
                return Material(
                  color: AppColors.background,
                  elevation: 12,
                  shadowColor: Colors.black54,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadii.sheet)),
                  clipBehavior: Clip.antiAlias,
                  child: CustomScrollView(
                    key: PageStorageKey(widget.name),
                    controller: scroll,
                    slivers: [
                      PinnedHeaderSliver(child: widget.header),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, under + AppSpacing.xl),
                        sliver: SliverList.list(children: widget.children),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    ),
  );
}

/// The handle, what the sheet is about in two lines, and the cross.
class MapSheetHeader extends StatelessWidget {
  const MapSheetHeader({super.key, required this.title, required this.line, required this.onClose, this.actions = const [], this.below});

  /// How high it is without [below], for the lowest height of its sheet.
  static double heightOf(BuildContext context) => 20 + (41 * MediaQuery.textScalerOf(context).scale(1)).clamp(48, 200);

  final String title, line;
  final VoidCallback onClose;
  final List<Widget> actions;
  final Widget? below;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppColors.background,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(color: AppColors.textHint.withValues(alpha: 0.6), borderRadius: AppRadii.pillAll),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.sm, AppSpacing.xs),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              ...actions,
              IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close_rounded, size: 21)),
            ],
          ),
        ),
        ?below,
      ],
    ),
  );
}
