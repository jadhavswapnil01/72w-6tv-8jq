// lib/features/flex/flex_page.dart
//
// Opens the maker: at once with what the page before knows, else (a link, a notification, a restored app) with the trip read again.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../trips/trip_api.dart';
import 'book/book_page.dart';
import 'maker.dart';
import 'maker_page.dart';
import 'maker_scope.dart';
import 'making.dart';
import 'wish.dart';

class FlexPage extends StatefulWidget {
  const FlexPage({super.key, this.args, this.wish, this.trip, this.making = false, this.book = false});

  final MakerArgs? args;

  /// Asked for in the chat; it says which trip and what of it.
  final Wish? wish;

  /// An earlier trip; without it the one that is on.
  final String? trip;

  /// What is being made right now, or was last.
  final bool making;

  /// As a book of pages.
  final bool book;

  @override
  State<FlexPage> createState() => _FlexPageState();
}

class _FlexPageState extends State<FlexPage> {
  late MakerArgs? _args =
      widget.args ?? (widget.making || (widget.wish != null && Making.instance.about(widget.wish!)) ? Making.instance.args : null);
  bool _failed = false;
  Maker? _maker;

  @override
  void initState() {
    super.initState();
    if (_args == null) unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    final now = DateTime.now(), wish = widget.wish, id = wish == null ? widget.trip : wish.trip;
    try {
      final TripView v;
      TripBrief? brief;
      if (id != null) {
        final here = await TripApi.instance.kept();
        brief = here?.trips.where((t) => t.id == id).firstOrNull;
        v = brief != null && !brief.closed ? here! : await TripApi.instance.past(id);
        brief ??= v.trips.where((t) => t.id == id).firstOrNull;
      } else {
        v = await TripApi.instance.kept() ?? await TripApi.instance.get();
        brief = v.trips.where((t) => !t.closed).firstOrNull;
      }
      final own = brief?.items ?? const <String>{};
      final items = [
        for (final i in v.plan.items)
          if (own.isEmpty || own.contains(i.id)) i,
      ];
      final args = wish == null
          ? MakerArgs.trip(items, now: now, trip: brief?.id, name: brief?.title, named: brief?.named ?? false)
          : MakerArgs.wish(wish, items, now: now, trip: brief?.id, name: brief?.title, named: brief?.named ?? false);
      if (mounted) setState(() => _args = args);
    } catch (e) {
      debugPrint('[flex] trip: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final args = _args;
    if (args != null && !args.empty && widget.book) {
      // Of what they asked for; else always of the whole trip.
      return BookPage(telling: (args.wish == null ? args.book : null) ?? args.scopes[args.at].telling, wish: args.wish);
    }
    if (args != null && !args.empty) return MakerPage(args: args, maker: args.wish == null ? null : (_maker ??= Making.instance.begin(args)));
    return AppPage.list(
      title: widget.book ? 'Trip book' : 'Story or post',
      fallbackRoute: Routes.trip,
      children: [
        if (args == null && !_failed)
          LoadingSkeleton(
            child: Column(
              children: [
                const SizedBox(height: AppSpacing.md),
                Container(
                  height: 420,
                  width: 236,
                  decoration: const BoxDecoration(color: Colors.white, borderRadius: AppRadii.lgAll),
                ),
              ],
            ),
          )
        else ...[
          const SizedBox(height: AppSpacing.xxl),
          Center(child: IconDisc(_failed ? Iconsax.cloud_cross : Iconsax.gallery, size: 64)),
          const SizedBox(height: AppSpacing.md),
          Text(
            _failed ? 'Your trip could not be loaded' : 'Nothing to show yet',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            _failed ? 'Check your connection' : 'It fills with the first place you have been to',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.lg),
          Center(
            child: FilledButton(onPressed: _failed ? _load : () => context.go(Routes.trip), child: Text(_failed ? 'Try again' : 'To your trip')),
          ),
        ],
      ],
    );
  }
}
