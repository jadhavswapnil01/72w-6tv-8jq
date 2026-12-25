import 'dart:async';
import 'dart:io';

import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../models/group_model.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/chat_v2_api.dart';
import '../trips/trip_api.dart';
import '../trips/trip_plan.dart';
import 'checkin.dart';
import 'checkin_ui.dart';
import 'package:tourist_safety/core/photos/photo_editor.dart';

/// Where a ride is likely going, from the trip: tonight's stay, then the next place or journey's start.
List<String> rideDestinations(TripPlan plan, DateTime now) {
  final out = <String>[];
  void add(String? name) {
    final n = name?.trim();
    if (n != null && n.isNotEmpty && !out.contains(n)) out.add(n);
  }

  for (final it in plan.items) {
    if (it.kind != ItemKind.stay) continue;
    final from = tripTime(it.start), to = tripTime(it.end);
    if (from != null && to != null && !now.isBefore(from.subtract(const Duration(hours: 12))) && now.isBefore(to)) {
      add(it.place?.name);
    }
  }
  final ahead = [
    for (final it in plan.items)
      if (tripTime(it.start) case final t? when t.isAfter(now) && t.difference(now) < const Duration(hours: 18)) it,
  ]..sort((a, b) => tripTime(a.start)!.compareTo(tripTime(b.start)!));
  for (final it in ahead.take(3)) {
    add(it.kind == ItemKind.travel ? it.from?.name : it.place?.name);
  }
  return out.take(3).toList();
}

/// A number plate drawn like one: black on yellow for autos and cabs (commercial), black on white otherwise,
/// with the blue IND strip of the new plates.
class PlateBadge extends StatelessWidget {
  const PlateBadge({super.key, required this.plate, required this.kind, this.small = false});

  final String plate;
  final String kind;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final commercial = kind == 'auto' || kind == 'cab';
    final h = small ? 22.0 : 46.0;
    return Semantics(
      label: 'Number plate $plate',
      child: ExcludeSemantics(
        child: Container(
          height: h,
          decoration: BoxDecoration(
            color: commercial ? const Color(0xFFFFD43B) : Colors.white,
            borderRadius: BorderRadius.circular(small ? 4 : 7),
            border: Border.all(color: const Color(0xFF111111), width: small ? 1.2 : 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: small ? 10 : 20,
                color: const Color(0xFF1D4ED8),
                alignment: Alignment.center,
                child: small
                    ? null
                    : const RotatedBox(
                        quarterTurns: 3,
                        child: Text(
                          'IND',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: small ? 6 : 14),
                child: Text(
                  plate.isEmpty ? 'KA 01 AB 1234' : plate,
                  style: TextStyle(
                    fontSize: small ? 11.5 : 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: small ? 0.8 : 2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: plate.isEmpty ? const Color(0x55111111) : const Color(0xFF111111),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ride check: a photo of the plate (or the number typed), what kind of ride, where to, about how long, and who
/// is told. The group hears at once and, when allowed, sees the traveller until they arrive.
class RideCheckScreen extends StatefulWidget {
  const RideCheckScreen({super.key});

  @override
  State<RideCheckScreen> createState() => _RideCheckScreenState();
}

class _RideCheckScreenState extends State<RideCheckScreen> {
  static const _spans = [10, 15, 20, 30, 45, 60, 90];
  static const _liveKey = 'ride.live';
  static const _kindIcons = {
    'auto': Iconsax.car,
    'cab': Iconsax.car,
    'bike': Iconsax.driving,
    'bus': Iconsax.bus,
    'other': Iconsax.more_circle,
  };

  final _plate = TextEditingController();
  final _to = TextEditingController();
  String _kind = 'auto';
  int _minutes = 20;
  bool _live = true;
  List<GroupModel>? _groups;
  final _chosen = <String>{};
  List<String> _places = const [];

  String? _photo;
  bool _reading = false;
  String? _seen; // "White Maruti Swift"
  bool _unsure = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _plate.addListener(() => setState(() {}));
    _to.addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    _plate.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final g = await loadCheckInGroups();
    final prefs = await SharedPreferences.getInstance();
    List<String> places = const [];
    try {
      final trip = await TripApi.instance.kept();
      if (trip != null) places = rideDestinations(trip.plan, DateTime.now());
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _groups = g.groups;
      _chosen
        ..clear()
        ..addAll(g.chosen);
      _live = prefs.getBool(_liveKey) ?? true;
      _places = places;
    });
  }

  Future<void> _takePhoto() async {
    XFile? file;
    try {
      final path = await PhotoEditor.pick(context, ImageSource.camera, maxWidth: 1600, imageQuality: 82, touchUp: false);
      file = path == null ? null : XFile(path);
    } catch (e) {
      if (mounted) _tell('The camera did not open. Type the number instead.');
      return;
    }
    if (file == null || !mounted) return;
    setState(() {
      _photo = file!.path;
      _reading = true;
      _seen = null;
      _unsure = false;
    });
    try {
      final r = await readPlate(file.path);
      if (!mounted) return;
      setState(() {
        if (r.plate != null) _plate.text = r.plate!;
        if (r.kind != null && Ride.kinds.containsKey(r.kind)) _kind = r.kind!;
        _seen = [r.colour, r.model].whereType<String>().join(' ').trim();
        _unsure = r.plate == null || !r.sure;
      });
      if (r.plate == null) _tell('No plate found in the photo. Type the number instead.');
    } on ChatV2Exception catch (e) {
      if (mounted) _tell(e.message);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _tell(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  bool get _ready => _chosen.isNotEmpty && (_plate.text.trim().isNotEmpty || _to.text.trim().isNotEmpty);

  Future<void> _share() async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    try {
      final ride = Ride(kind: _kind, plate: _plate.text.trim().toUpperCase(), to: _to.text.trim());
      final note = [ride.words, if (_seen != null && _seen!.isNotEmpty) _seen!].join(', ');
      final c = await CheckIns.instance.start(
        minutes: _minutes,
        groups: _chosen.toList(),
        note: note.length > 140 ? note.substring(0, 140) : note,
        ride: ride,
        live: _live,
      );
      await saveCheckInGroups(_chosen);
      await (await SharedPreferences.getInstance()).setBool(_liveKey, _live);
      _tell('Ride shared with ${c.groupWords}. Saarthi asks at ${checkInClock(c.deadline)}.');
      if (nav.canPop()) {
        nav.pop();
      }
    } on ChatV2Exception catch (e) {
      _tell(e.message);
    } catch (_) {
      _tell('No connection. The ride was not shared.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final at = DateTime.now().add(Duration(minutes: _minutes));
    return AppPage(
      title: 'Ride check',
      fallbackRoute: Routes.home,
      bodyBuilder: (context, inset) => ValueListenableBuilder<CheckIn?>(
        valueListenable: CheckIns.instance.current,
        builder: (context, running, _) => ListView(
          padding: EdgeInsets.fromLTRB(AppSpacing.lg, inset.top, AppSpacing.lg, AppSpacing.xxl),
          children: [
            if (running != null) ...[
              CheckInPanel(checkIn: running, now: DateTime.now()),
              const SizedBox(height: AppSpacing.md),
              PointLine(
                icon: Iconsax.info_circle,
                text: 'Sharing a new ride ends this one.',
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            _PhotoCard(
              photo: _photo,
              reading: _reading,
              plate: _plate.text.trim().toUpperCase(),
              kind: _kind,
              seen: _seen,
              onCamera: () => unawaited(_takePhoto()),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _plate,
              textCapitalization: TextCapitalization.characters,
              maxLength: 20,
              decoration: InputDecoration(
                labelText: 'Number plate',
                hintText: 'KA 01 AB 1234',
                prefixIcon: const Icon(Iconsax.card, size: 20),
                counterText: '',
                border: const OutlineInputBorder(),
                helperText: _unsure && _plate.text.isNotEmpty ? 'Check it against the plate' : null,
                helperStyle: TextStyle(color: AppColors.warning),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _Heading(icon: Iconsax.car, text: 'What are you taking'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final k in Ride.kinds.entries)
                  ChoiceChip(
                    showCheckmark: false,
                    avatar: Icon(_kindIcons[k.key], size: 16),
                    label: Text(k.value),
                    selected: _kind == k.key,
                    onSelected: (_) => setState(() => _kind = k.key),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _to,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Going to',
                hintText: 'Hotel, station or area',
                prefixIcon: Icon(Iconsax.location, size: 20),
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            if (_places.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final p in _places)
                    ActionChip(
                      avatar: const Icon(Iconsax.routing_2, size: 16),
                      label: Text(p, overflow: TextOverflow.ellipsis),
                      onPressed: () => _to.text = p,
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            _Heading(icon: Iconsax.timer_1, text: 'About how long', trailing: 'Reach by ${checkInClock(at)}'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final m in _spans)
                  ChoiceChip(
                    label: Text(checkInSpan(m)),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            const _Heading(icon: Iconsax.people, text: 'Who knows about this ride'),
            const SizedBox(height: AppSpacing.sm),
            GroupChips(
              groups: _groups,
              chosen: _chosen,
              onChanged: (id, on) => setState(() => on ? _chosen.add(id) : _chosen.remove(id)),
            ),
            const SizedBox(height: AppSpacing.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _live,
              onChanged: (v) => setState(() => _live = v),
              secondary: IconDisc(Iconsax.location_tick, color: AppColors.primary, size: 36),
              title: const Text('Let them see me during the ride'),
              subtitle: const Text('Until you tap I arrived'),
            ),
            const SizedBox(height: AppSpacing.xs),
            PointLine(
              icon: _live ? Iconsax.eye : Iconsax.lock_1,
              text: _live
                  ? 'They get the plate now and see you on the group map. Saarthi asks at ${checkInClock(at)}.'
                  : 'They get the plate now. Your location is shared only if you do not answer at ${checkInClock(at)}.',
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: _ready && !_busy ? _share : null,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Iconsax.send_2, size: 20),
              label: Text(
                _chosen.isEmpty
                    ? 'Choose a group'
                    : (_plate.text.trim().isEmpty && _to.text.trim().isEmpty)
                    ? 'Add the plate or where to'
                    : 'Share ride',
              ),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'The photo is read and not kept. Only the number goes to your group.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.icon, required this.text, this.trailing});

  final IconData icon;
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 16, color: scheme.onSurfaceVariant),
        const SizedBox(width: AppSpacing.xs + 2),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
          ),
        ),
        if (trailing case final t?)
          Text(
            t,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
          ),
      ],
    );
  }
}

/// The camera prompt, or the photo with the plate as read.
class _PhotoCard extends StatelessWidget {
  const _PhotoCard({
    required this.photo,
    required this.reading,
    required this.plate,
    required this.kind,
    required this.seen,
    required this.onCamera,
  });

  final String? photo;
  final bool reading;
  final String plate;
  final String kind;
  final String? seen;
  final VoidCallback onCamera;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = photo;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: reading ? null : onCamera,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: AppRadii.mdAll,
                child: SizedBox(
                  width: 76,
                  height: 76,
                  child: path == null
                      ? ColoredBox(
                          color: AppColors.primary.withValues(alpha: 0.12),
                          child: Icon(Iconsax.camera, color: AppColors.primary, size: 30),
                        )
                      : Image.file(File(path), fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (reading)
                      Row(
                        children: [
                          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: AppSpacing.sm),
                          Text('Reading the plate', style: TextStyle(color: scheme.onSurface)),
                        ],
                      )
                    else if (path == null) ...[
                      Text(
                        'Photo of the number plate',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Saarthi reads it for you, or type it below',
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                    ] else ...[
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: PlateBadge(plate: plate, kind: kind),
                      ),
                      if (seen != null && seen!.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(seen!, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                      ],
                    ],
                  ],
                ),
              ),
              if (!reading)
                Icon(path == null ? Iconsax.arrow_right_3 : Iconsax.refresh, size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// The SOS screen's way in to a ride check (hidden while a check-in runs: that one shows instead).
class RideCheckTile extends StatelessWidget {
  const RideCheckTile({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<CheckIn?>(
      valueListenable: CheckIns.instance.current,
      builder: (context, c, _) {
        if (c != null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Material(
            color: scheme.surfaceContainer,
            borderRadius: AppRadii.lgAll,
            child: InkWell(
              borderRadius: AppRadii.lgAll,
              onTap: () => unawaited(GoRouter.of(context).push(Routes.ride)),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    IconDisc(Iconsax.car, color: AppColors.primary, size: 40),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ride check',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'In a cab or auto? Your group gets the number plate and knows when you arrive.',
                            style: TextStyle(fontSize: 12.5, height: 1.3, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
