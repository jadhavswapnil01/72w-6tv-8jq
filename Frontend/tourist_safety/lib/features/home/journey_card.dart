import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/app_layout.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../me/me_state.dart';
import '../me/me_store.dart';
import '../me/me_words.dart';
import '../trips/now_faces.dart';
import '../trips/trip_api.dart';
import '../trips/trip_next_up.dart' show untilText;
import '../trips/trip_plan.dart';
import '../trips/trip_sections.dart';

/// The train that leaves in the next hours, or the one they sit in, in a row on Home; nothing the rest of the time. The Trip page says more.
class JourneyCard extends StatefulWidget {
  const JourneyCard({super.key});

  static const soon = Duration(hours: 5);

  @override
  State<JourneyCard> createState() => _JourneyCardState();
}

class _JourneyCardState extends State<JourneyCard> {
  TripView? _view;
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    TripApi.instance.changed.addListener(_read);
    unawaited(_read());
    _minute = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _view != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    TripApi.instance.changed.removeListener(_read);
    super.dispose();
  }

  Future<void> _read() async {
    final v = await TripApi.instance.kept();
    if (mounted) setState(() => _view = v);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MeStore.instance.state,
    builder: (context, me, _) {
      final now = DateTime.now(), v = _view;
      final row = v == null ? null : _row(v, now, me);
      return AnimatedSize(
        duration: AppLayout.motion(context, AppMotion.medium),
        curve: AppMotion.enter,
        alignment: Alignment.topCenter,
        child: row ?? const SizedBox(width: double.infinity),
      );
    },
  );

  Widget? _row(TripView v, DateTime now, MeState? me) {
    final items = v.itemsOf(v.tripOn(dayMeant(now)));
    if (items.isEmpty) return null;
    final s = sectionsOf(items, now, me: me), face = faceOf(s, now, me: me), leg = face.item;
    if (leg == null || leg.kind != ItemKind.travel || !hasClock(leg.start)) return null;
    final starts = tripTime(leg.start)!, aboard = s.now?.id == leg.id;
    if (!aboard && (starts.isBefore(now) || starts.difference(now) > JourneyCard.soon)) return null;
    final from = leg.from?.name ?? leg.from?.city;
    final (title, line) = aboard
        ? (face.title, face.line)
        : ('Leaves ${untilText(starts, now)}', [leg.label, clockWords(starts), if (from != null) 'from $from'].join(', ').replaceFirst(', from', ' from'));
    final hint = aboard ? null : (face.title.startsWith('Leave by') || face.late ? face.title : face.hint);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: PressScale(
        child: Material(
          color: AppColors.primary.withValues(alpha: 0.10),
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgAll,
            side: BorderSide(color: AppColors.primary.withValues(alpha: 0.35)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.go(Routes.trip),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  IconDisc(leg.icon, size: 42),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                        if (line != null)
                          Text(
                            line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
                          ),
                        if (hint != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              hint,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                color: face.late ? AppColors.warningText : AppColors.primary,
                              ),
                            ),
                          ),
                        if (aboard && face.part != null)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.sm),
                            child: ClipRRect(
                              borderRadius: AppRadii.pillAll,
                              child: LinearProgressIndicator(value: face.part, minHeight: 4, semanticsLabel: 'Part of the way'),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
