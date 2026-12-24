// How well the phone knows where it is: one pill on the map for a moment, and the card behind it with ONE exact fix on
// request (never continuous GPS) and the battery saver.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';

import '../../app/theme/tokens.dart';
import 'location_service.dart';
import 'position_pill.dart';

/// Says for three seconds how good the position is, then leaves the map alone. It stays while GPS listens, and comes back when
/// Location is switched on or off, or when it is asked for ([again]).
class LocationAccuracyPill extends StatefulWidget {
  const LocationAccuracyPill({super.key, this.onGetExact, this.again});

  /// Called by the card's "Get exact location once". Defaults to one [LocationService.precise].
  final Future<void> Function()? onGetExact;

  final Listenable? again;

  @override
  State<LocationAccuracyPill> createState() => _LocationAccuracyPillState();
}

class _LocationAccuracyPillState extends State<LocationAccuracyPill> {
  static const _stays = Duration(seconds: 3);

  final _svc = LocationService.instance;
  late final _all = Listenable.merge([_svc.lastFix, _svc.saverMode, _svc.grantState, _svc.finding]);
  Timer? _leaves;
  bool _shown = true;
  Object? _news;

  /// A change of these is worth a look; a better reading is not.
  Object get _newsNow => (_svc.lastFix.value == null, _svc.grantState.value, _svc.finding.value == null);

  @override
  void initState() {
    super.initState();
    _all.addListener(_follow);
    widget.again?.addListener(_show);
    _news = _newsNow;
    _wait();
  }

  @override
  void didUpdateWidget(LocationAccuracyPill old) {
    super.didUpdateWidget(old);
    if (old.again == widget.again) return;
    old.again?.removeListener(_show);
    widget.again?.addListener(_show);
  }

  @override
  void dispose() {
    _leaves?.cancel();
    _all.removeListener(_follow);
    widget.again?.removeListener(_show);
    super.dispose();
  }

  void _follow() {
    if (!mounted) return;
    final news = _newsNow;
    if (news == _news) return setState(() {});
    _news = news;
    _show();
  }

  void _show() {
    if (!mounted) return;
    setState(() => _shown = true);
    _wait();
  }

  void _wait() {
    _leaves?.cancel();
    if (_svc.lastFix.value == null || _svc.finding.value != null) return;
    _leaves = Timer(_stays, () {
      if (mounted) setState(() => _shown = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final fix = _svc.lastFix.value, search = _svc.finding.value, grant = _svc.grantState.value;
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium;
    // It fades, then what stands under it moves up. Nothing cuts its shadow.
    return AnimatedSize(
      duration: time,
      curve: AppMotion.standard,
      alignment: Alignment.topLeft,
      clipBehavior: Clip.none,
      child: AnimatedSwitcher(
        duration: time,
        layoutBuilder: (now, before) => Stack(clipBehavior: Clip.none, children: [...before, ?now]),
        child: !_shown || (fix == null && search == null)
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: PositionPill(
                  fix: fix,
                  search: search,
                  saving: _svc.saverMode.value,
                  onlyApproximate: grant == LocationGrant.approximate,
                  off: grant != null && !grant.allowed,
                  onTap: () => unawaited(showLocationAccuracySheet(context, onGetExact: widget.onGetExact)),
                ),
              ),
      ),
    );
  }
}

Future<void> showLocationAccuracySheet(BuildContext context, {Future<void> Function()? onGetExact}) {
  final svc = LocationService.instance;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: ListenableBuilder(
          listenable: Listenable.merge([svc.lastFix, svc.preference, svc.saverMode, svc.grantState]),
          builder: (context, _) {
            final theme = Theme.of(context);
            final fix = svc.lastFix.value;
            final approxGrant = svc.grantState.value == LocationGrant.approximate;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('How your location is found', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  fix == null
                      ? 'No position yet.'
                      : fix.isApproximate
                          ? 'Roughly (${fix.accuracyLabel}), from cell towers and Wi-Fi. That uses very little battery.'
                          : 'To about ${PositionPill.distance(fix.accuracyM)}, from GPS.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'GPS is only switched on for your own SOS, live location sharing and navigation.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (approxGrant)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: Geolocator.openAppSettings,
                      icon: const Icon(Icons.my_location),
                      label: const Text('Allow precise location in Settings'),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await (onGetExact ?? () async => svc.precise())();
                      },
                      icon: const Icon(Icons.gps_fixed),
                      label: const Text('Get exact location once'),
                    ),
                  ),
                Text('Battery saver', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PowerPreference>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: PowerPreference.auto, label: Text('Auto')),
                    ButtonSegment(value: PowerPreference.normal, label: Text('Off')),
                    ButtonSegment(value: PowerPreference.saver, label: Text('On')),
                  ],
                  selected: {svc.preference.value},
                  onSelectionChanged: (s) => svc.setPreference(s.first),
                ),
                const SizedBox(height: 8),
                Text(
                  'Auto turns on when the battery is at 20% or less, or Android battery saver is on. '
                  'Features keep working with lower accuracy and fewer updates.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
