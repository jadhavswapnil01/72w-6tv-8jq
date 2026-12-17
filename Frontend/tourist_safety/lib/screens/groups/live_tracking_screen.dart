// lib/screens/groups/live_tracking_screen.dart  (FULL REPLACEMENT)
//
// A map of the group, not a list of coordinates. Sharing itself lives in LiveShareController, so
// leaving this screen does not stop it. Member positions arrive over the group SSE stream
// (SSEManager.groupLocationStream, see the sse_manager patch).
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/location/location_accuracy_pill.dart';
import 'package:tourist_safety/features/map/marker_icon_cache.dart';
import 'package:tourist_safety/features/tracking/live_share_controller.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/features/tracking/live_share_consent_sheet.dart';
import 'package:tourist_safety/services/sse_manager.dart';
import 'package:tourist_safety/utils/theme_manager.dart';

class LiveTrackingScreen extends StatefulWidget {
  const LiveTrackingScreen({super.key, this.sessionId, required this.group});

  /// The user's own session when they came here from starting it; the map works without one.
  final String? sessionId;
  final GroupModel group;

  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _Member {
  _Member(this.id);
  final String id;
  double? lat;
  double? lon;
  double? accuracy;
  int? battery;
  DateTime? endsAt;
  DateTime seen = DateTime.now();

  /// Shown because they missed a "Walk me home" check-in (not a live share they started), with their note.
  bool missedCheckIn = false;
  String checkInNote = '';

  /// Shown because they shared a ride (ride check): the note has the vehicle and the plate.
  bool onRide = false;
  bool get placed => lat != null && lon != null;
  bool get live => placed && DateTime.now().difference(seen) < const Duration(minutes: 2);
}

class _LiveTrackingScreenState extends State<LiveTrackingScreen> {
  final _db = DatabaseService();
  final _live = LiveShareController.instance;

  GoogleMapController? _map;
  String? _style;
  final _members = <String, _Member>{};
  final _names = <String, String>{};
  final _icons = <String, BitmapDescriptor>{};
  StreamSubscription<Map<String, dynamic>>? _feed;
  Timer? _tick;
  String? _myId;
  List<LatLng> _trail = const [];
  bool _showTrail = false;
  bool _fitted = false;
  bool _seeded = false;
  bool _starting = false;

  String get _groupId => widget.group.groupId;

  @override
  void initState() {
    super.initState();
    _live.addListener(_onLive);
    ThemeManager().addListener(_loadStyle);
    _loadStyle();
    _loadPeople();
    unawaited(_seed());
    _feed = SSEManager().groupLocationStream.listen(_onMemberLocation);
    unawaited(SSEManager().connectGroupStream(groupId: _groupId));
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {}); // "x ago" and live/stale
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _feed?.cancel();
    _live.removeListener(_onLive);
    ThemeManager().removeListener(_loadStyle);
    unawaited(SSEManager().disconnectGroup());
    super.dispose();
  }

  void _onLive() {
    if (!mounted) return;
    setState(() {});
    if (!_fitted && _live.value.fix != null) _fitAll();
  }

  Future<void> _loadStyle() async {
    try {
      final path = ThemeManager().isDarkMode ? 'assets/map_style_dark.json' : 'assets/map_style.json';
      final s = await rootBundle.loadString(path);
      if (mounted) setState(() => _style = s);
    } catch (e) {
      debugPrint('[live] map style: $e');
    }
  }

  Future<void> _loadPeople() async {
    try {
      _myId = (await _db.getUserProfile())?.id;
      for (final m in await _db.getGroupMembers(_groupId)) {
        _names[m.touristId] = m.name;
      }
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('[live] people: $e');
    }
  }

  /// Who is sharing with this group right now, and where they were last: the stream only brings changes.
  Future<void> _seed() async {
    try {
      final me = _myId ?? (await _db.getUserProfile())?.id;
      _myId = me;
      for (final row in await ApiService().getGroupLive(_groupId)) {
        final id = row['tourist_id']?.toString();
        if (id == null || id == me) continue;
        final name = row['name']?.toString();
        if (name != null && name.isNotEmpty) _names[id] = name;
        final m = _members.putIfAbsent(id, () => _Member(id));
        final ends = (row['ends_at'] as num?)?.toInt();
        m.endsAt = ends == null ? null : DateTime.fromMillisecondsSinceEpoch(ends);
        if (row['checkin'] case final Map c) {
          m
            ..missedCheckIn = c['state'] == 'escalated'
            ..checkInNote = '${c['note'] ?? ''}'
            ..onRide = c['ride'] is Map;
        }
        final lat = (row['lat'] as num?)?.toDouble();
        final lon = (row['lon'] as num?)?.toDouble();
        if (lat != null && lon != null) {
          m
            ..lat = lat
            ..lon = lon
            ..accuracy = (row['accuracy'] as num?)?.toDouble();
          final ts = (row['timestamp'] as num?)?.toInt();
          if (ts != null) m.seen = DateTime.fromMillisecondsSinceEpoch(ts);
        }
        _ensureIcon(id);
      }
      if (!mounted) return;
      setState(() => _seeded = true);
      if (!_fitted) unawaited(_fitAll());
    } catch (e) {
      debugPrint('[live] who is sharing: $e');
      if (mounted) setState(() => _seeded = true);
    }
  }

  void _onMemberLocation(Map<String, dynamic> p) {
    final gid = p['group_id']?.toString();
    if (gid != null && gid != _groupId) return;
    final id = p['tourist_id']?.toString();
    if (id == null || id.isEmpty || id == _myId) return;
    final name = (p['name'] ?? p['tourist_name'])?.toString();
    if (name != null && name.isNotEmpty) _names[id] = name;
    switch (p['event']) {
      case 'live_share_ended':
        _members.remove(id);
        if (mounted) setState(() {});
        return;
      case 'live_share_started':
        final m = _members.putIfAbsent(id, () => _Member(id));
        final ends = (p['ends_at'] as num?)?.toInt();
        m.endsAt = ends == null ? null : DateTime.fromMillisecondsSinceEpoch(ends);
        _ensureIcon(id);
        if (mounted) setState(() {});
        return;
    }
    final lat = (p['lat'] as num?)?.toDouble();
    final lon = ((p['lon'] ?? p['lng']) as num?)?.toDouble();
    if (lat == null || lon == null) return;
    final m = _members.putIfAbsent(id, () => _Member(id));
    m
      ..lat = lat
      ..lon = lon
      ..accuracy = (p['accuracy'] as num?)?.toDouble()
      ..battery = (p['battery_level'] as num?)?.toInt()
      ..seen = DateTime.now();
    _ensureIcon(id);
    if (mounted) setState(() {});
    if (!_fitted) _fitAll();
  }

  void _ensureIcon(String id) {
    if (_icons.containsKey(id)) return;
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 3.0;
    final color = Colors.primaries[id.hashCode.abs() % Colors.primaries.length];
    MarkerIconCache.instance.initials(_nameOf(id), color, dpr).then((icon) {
      if (mounted) setState(() => _icons[id] = icon);
    });
  }

  String _nameOf(String id) => _names[id] ?? 'Member';

  // ------------------------------------------------------------------ map

  List<LatLng> _allPoints() => [
        if (_live.value.fix case final f?) LatLng(f.lat, f.lon),
        for (final m in _members.values)
          if (m.placed) LatLng(m.lat!, m.lon!),
      ];

  Future<void> _fitAll() async {
    final pts = _allPoints();
    if (pts.isEmpty || _map == null) return;
    _fitted = true;
    if (pts.length == 1) {
      await _map!.animateCamera(CameraUpdate.newLatLngZoom(pts.first, 16));
      return;
    }
    final lats = pts.map((p) => p.latitude), lons = pts.map((p) => p.longitude);
    final sw = LatLng(lats.reduce((a, b) => a < b ? a : b), lons.reduce((a, b) => a < b ? a : b));
    final ne = LatLng(lats.reduce((a, b) => a > b ? a : b), lons.reduce((a, b) => a > b ? a : b));
    if ((ne.latitude - sw.latitude).abs() < 1e-5 && (ne.longitude - sw.longitude).abs() < 1e-5) {
      await _map!.animateCamera(CameraUpdate.newLatLngZoom(sw, 16));
    } else {
      await _map!.animateCamera(CameraUpdate.newLatLngBounds(LatLngBounds(southwest: sw, northeast: ne), 90));
    }
  }

  Future<void> _toggleTrail() async {
    if (_showTrail) {
      setState(() => _showTrail = false);
      return;
    }
    final session = _live.value.sessionId ?? widget.sessionId;
    if (session == null) return;
    final rows = await _db.getLocationSamples(session, limit: 500);
    setState(() {
      _trail = [for (final r in rows.reversed) LatLng((r['lat'] as num).toDouble(), (r['lon'] as num).toDouble())];
      _showTrail = true;
    });
    if (_trail.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No track recorded yet')));
    }
  }

  Set<Marker> _markers() {
    final out = <Marker>{};
    for (final m in _members.values) {
      if (!m.placed) continue;
      out.add(Marker(
        markerId: MarkerId('m_${m.id}'),
        position: LatLng(m.lat!, m.lon!),
        icon: _icons[m.id] ?? BitmapDefaults.violet,
        alpha: m.live ? 1 : 0.55,
        infoWindow: InfoWindow(title: _nameOf(m.id), snippet: _ago(m.seen)),
      ));
    }
    final me = _live.value.fix;
    if (me != null) {
      out.add(Marker(
        markerId: const MarkerId('me'),
        position: LatLng(me.lat, me.lon),
        icon: BitmapDefaults.azure,
        infoWindow: const InfoWindow(title: 'You'),
      ));
    }
    return out;
  }

  Set<Circle> _circles() {
    final me = _live.value.fix;
    return {
      for (final m in _members.values)
        if (m.placed && (m.accuracy ?? 0) > 15)
          Circle(
            circleId: CircleId('acc_${m.id}'),
            center: LatLng(m.lat!, m.lon!),
            radius: m.accuracy!.clamp(5, 3000).toDouble(),
            fillColor: Colors.deepPurple.withValues(alpha: 0.10),
            strokeColor: Colors.deepPurple.withValues(alpha: 0.35),
            strokeWidth: 1,
          ),
      if (me != null && _live.value.active)
      Circle(
        circleId: const CircleId('me_acc'),
        center: LatLng(me.lat, me.lon),
        radius: me.accuracyM.clamp(5, 3000).toDouble(),
        fillColor: Colors.blue.withValues(alpha: 0.12),
        strokeColor: Colors.blue.withValues(alpha: 0.4),
        strokeWidth: 1,
      ),
    };
  }

  // ------------------------------------------------------------------ actions

  Future<void> _stop() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop sharing?'),
        content: const Text('Your group will stop seeing where you are.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Stop sharing')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final told = await _live.stop();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(told
          ? 'Stopped sharing your location'
          : 'Stopped on this phone. The server could not be reached; it ends sharing shortly.'),
    ));
    setState(() => _showTrail = false); // the map stays: the others may still be sharing
  }

  Future<void> _share() async {
    final choice = await showLiveShareSheet(context, widget.group.name);
    if (choice == null || !mounted) return;
    setState(() => _starting = true);
    try {
      await _live.start(groupId: _groupId, withAuthorities: choice.withPolice, duration: choice.duration);
      _fitted = false;
    } on LiveShareException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _focus(double lat, double lon) => _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(lat, lon), 17));

  String _memberLine(_Member m) {
    if (!m.placed) {
      return m.missedCheckIn ? 'Missed a check-in · no position yet' : 'Started sharing · waiting for the first position';
    }
    final parts = [
      if (m.missedCheckIn)
        m.checkInNote.isEmpty ? 'Missed a check-in' : 'Missed a check-in: ${m.checkInNote}'
      else if (m.onRide && m.checkInNote.isNotEmpty)
        m.checkInNote,
      _ago(m.seen),
      if ((m.accuracy ?? 0) > 50) 'within ${m.accuracy!.round()} m',
      if (m.battery != null) 'battery ${m.battery}%',
      if (m.endsAt != null) 'until ${TimeOfDay.fromDateTime(m.endsAt!).format(context)}',
    ];
    return parts.join(' · ');
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 10) return 'just now';
    if (d.inSeconds < 60) return '${d.inSeconds}s ago';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    return '${d.inHours} h ago';
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final top = MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight;
    final s = _live.value;
    final members = _members.values.toList()..sort((a, b) => b.seen.compareTo(a.seen));
    final mine = s.active && s.groupIds.contains(_groupId);
    final liveCount = members.where((m) => m.live).length;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: GoogleMap(
              style: _style,
              initialCameraPosition: const CameraPosition(target: LatLng(22.5, 79), zoom: 4),
              onMapCreated: (c) {
                _map = c;
                _fitAll();
              },
              myLocationEnabled: false, // our own marker comes from the sharing stream: one location user, not two
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              mapToolbarEnabled: false,
              padding: EdgeInsets.only(top: top, bottom: 170),
              markers: _markers(),
              circles: _circles(),
              polylines: {
                if (_showTrail && _trail.length > 1)
                  Polyline(polylineId: const PolylineId('trail'), points: _trail, width: 4, color: scheme.primary),
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SaarthiTopBar(
              title: '${widget.group.name} map',
              leading: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          Positioned(top: top + 8, left: 16, right: 72, child: const Align(alignment: Alignment.centerLeft, child: LocationAccuracyPill())),
          Positioned(
            top: top + 8,
            right: 16,
            child: FloatingActionButton.small(
              heroTag: 'live_fit',
              onPressed: _fitAll,
              child: const Icon(Iconsax.maximize_4),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: 0.3,
            minChildSize: 0.13,
            maxChildSize: 0.7,
            builder: (context, scroll) => Material(
              color: scheme.surfaceContainer,
              elevation: 8,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              child: ListView(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(16, 8, 16, MediaQuery.paddingOf(context).bottom + 16),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _status(theme, s, liveCount),
                  const SizedBox(height: 12),
                  if (s.fix != null)
                    _tile(
                      theme,
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: 'You',
                      subtitle: '${s.fix!.accuracyLabel}${s.lastSentAt != null ? ' · sent ${_ago(s.lastSentAt!)}' : ''}',
                      live: s.active,
                      onTap: () => _focus(s.fix!.lat, s.fix!.lon),
                    ),
                  if (members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        _seeded
                            ? 'Nobody else is sharing right now. You get a notification when someone in '
                                'this group starts.'
                            : 'Checking who is sharing...',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  for (final m in members)
                    _tile(
                      theme,
                      leading: CircleAvatar(child: Text(_nameOf(m.id).substring(0, 1).toUpperCase())),
                      title: _nameOf(m.id),
                      subtitle: _memberLine(m),
                      live: m.live,
                      alert: m.missedCheckIn ? 'Check-in missed' : null,
                      badge: m.onRide && !m.missedCheckIn ? 'On a ride' : null,
                      onTap: m.placed ? () => _focus(m.lat!, m.lon!) : null,
                    ),
                  const SizedBox(height: 12),
                  if (mine)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _toggleTrail,
                            icon: const Icon(Iconsax.route_square),
                            label: Text(_showTrail ? 'Hide my track' : 'Show my track'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _stop,
                            style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
                            icon: const Icon(Iconsax.stop),
                            label: const Text('Stop sharing'),
                          ),
                        ),
                      ],
                    )
                  else
                    FilledButton.icon(
                      onPressed: _starting ? null : _share,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      icon: _starting
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Iconsax.location),
                      label: const Text('Share my live location'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _status(ThemeData theme, LiveShareState s, int liveCount) {
    final scheme = theme.colorScheme;
    final String title;
    final String sub;
    if (!s.active || !s.groupIds.contains(_groupId)) {
      title = 'You are not sharing';
      sub = liveCount == 0
          ? 'Share yours and the group can follow you on this map.'
          : '$liveCount member${liveCount == 1 ? ' is' : 's are'} sharing with the group.';
    } else if (s.failures >= 3) {
      title = 'Not reaching the server';
      sub = 'Still trying. Your last position sent ${s.lastSentAt != null ? _ago(s.lastSentAt!) : 'never'}.';
    } else {
      title = 'Sharing with ${s.withAuthorities ? 'this group and police' : 'this group'}';
      final ends = s.endsAt;
      sub = '$liveCount member${liveCount == 1 ? '' : 's'} live'
          '${ends != null ? ' · ends ${TimeOfDay.fromDateTime(ends).format(context)}' : ''}'
          '${s.approximateOnly ? ' · approximate location only' : ''}';
    }
    return Row(
      children: [
        Icon(s.active && s.failures < 3 ? Iconsax.location_tick : Iconsax.location_slash,
            color: s.active && s.failures < 3 ? scheme.primary : scheme.error),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(ThemeData theme,
      {required Widget leading,
      required String title,
      required String subtitle,
      required bool live,
      required VoidCallback? onTap,
      String? alert,
      String? badge}) {
    final scheme = theme.colorScheme;
    final label = alert ?? badge ?? (live ? 'Live' : 'Last seen');
    final tone = alert != null ? scheme.error : (live || badge != null ? scheme.primary : scheme.outline);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: leading,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: tone)),
      ),
      onTap: onTap,
    );
  }
}

/// Default-hue markers, named once.
abstract final class BitmapDefaults {
  static final violet = BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet);
  static final azure = BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure);
}
