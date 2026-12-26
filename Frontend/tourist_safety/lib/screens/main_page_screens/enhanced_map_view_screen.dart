// lib/screens/main_page_screens/enhanced_map_view_screen.dart
//
// The map: the trip's places and roads, risk zones, what is near, and one card for whatever was tapped, held or found.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/tour/spots.dart';
import 'package:tourist_safety/app/tour/tour.dart';
import 'package:tourist_safety/app/shell/edge_scrims.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/shell/tab_activity.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/location/app_location.dart';
import 'package:tourist_safety/core/location/geo.dart';
import 'package:tourist_safety/core/location/location_accuracy_pill.dart';
import 'package:tourist_safety/core/location/location_service.dart';
import 'package:tourist_safety/core/places/places_client.dart';
import 'package:tourist_safety/core/ui/glance.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/features/me/me_store.dart';
import 'package:tourist_safety/features/me/me_words.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_screen.dart';
import 'package:tourist_safety/features/ai/assistant/chat_cards.dart' show cardIcon;
import 'package:tourist_safety/features/guardian/zone_sync.dart';
import 'package:tourist_safety/features/home/home_alerts.dart' show alertLevelOfRisk;
import 'package:tourist_safety/features/location/location_switch.dart';
import 'package:tourist_safety/features/map/geofence_repository.dart';
import 'package:tourist_safety/features/map/google_maps.dart';
import 'package:tourist_safety/features/map/journey_sheet.dart';
import 'package:tourist_safety/features/map/map_camera.dart';
import 'package:tourist_safety/features/map/map_days.dart';
import 'package:tourist_safety/features/map/live_way.dart';
import 'package:tourist_safety/features/map/map_layers.dart';
import 'package:tourist_safety/features/map/map_loading.dart';
import 'package:tourist_safety/features/map/map_pieces.dart';
import 'package:tourist_safety/features/map/map_sheet.dart';
import 'package:tourist_safety/features/map/map_spot.dart';
import 'package:tourist_safety/features/map/map_warmup.dart';
import 'package:tourist_safety/features/map/marker_icon_cache.dart';
import 'package:tourist_safety/features/map/shown_route.dart';
import 'package:tourist_safety/features/map/place_card.dart';
import 'package:tourist_safety/features/map/place_info.dart';
import 'package:tourist_safety/features/map/people_on_map.dart';
import 'package:tourist_safety/features/map/saved_list.dart';
import 'package:tourist_safety/features/map/route_follower.dart' show Follow;
import 'package:tourist_safety/features/map/saved_places.dart';
import 'package:tourist_safety/features/map/show_sheet.dart';
import 'package:tourist_safety/features/map/stop_markers.dart';
import 'package:tourist_safety/features/map/stop_pins.dart';
import 'package:tourist_safety/features/map/trip_lines.dart';
import 'package:tourist_safety/features/map/trip_map_model.dart';
import 'package:tourist_safety/features/map/trip_roads.dart';
import 'package:tourist_safety/features/map/way_bar.dart';
import 'package:tourist_safety/features/map/way_on_map.dart';
import 'package:tourist_safety/features/map/way_row.dart';
import 'package:tourist_safety/features/map/zone_sheet.dart';
import 'package:tourist_safety/features/map/zones_v2.dart';
import 'package:tourist_safety/features/near/near.dart';
import 'package:tourist_safety/features/near/near_chip.dart';
import 'package:tourist_safety/features/near/near_list.dart';
import 'package:tourist_safety/features/near/near_row.dart';
import 'package:tourist_safety/features/reminders/reminders_screen.dart';
import 'package:tourist_safety/features/trips/add_place_card.dart';
import 'package:tourist_safety/features/trips/trip_api.dart';
import 'package:tourist_safety/features/trips/trip_changes.dart';
import 'package:tourist_safety/features/trips/trip_next_up.dart';
import 'package:tourist_safety/features/trips/trip_marks.dart';
import 'package:tourist_safety/features/trips/trip_plan.dart';
import 'package:tourist_safety/features/trips/now_faces.dart' show FaceDo, NowFace;
import 'package:tourist_safety/features/trips/trip_item_sheet.dart' show TripItemSheet, wakeBefore;
import 'package:tourist_safety/features/trips/trip_parts.dart' show askedTripPart;
import 'package:tourist_safety/features/trips/trip_sections.dart' show dayMeant;
import 'package:tourist_safety/features/trips/trip_widgets.dart' show canMark;
import 'package:tourist_safety/main_screen.dart';
import 'package:tourist_safety/providers/sse_providers.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:tourist_safety/utils/trip_dates.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

typedef _TripStop = ({LatLng at, int number, bool behind, Map<String, dynamic> stop});

/// What is open over the map: the day list, what it shows, a stop of the trip, any other place, an alert, or the way
/// they are on.
enum ViewMode { overview, journey, layers, stop, spot, zone, way }

class EnhancedMapViewScreen extends ConsumerStatefulWidget {
  const EnhancedMapViewScreen({super.key});

  @override
  ConsumerState<EnhancedMapViewScreen> createState() => _EnhancedMapViewScreenState();
}

class _EnhancedMapViewScreenState extends ConsumerState<EnhancedMapViewScreen>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  @override
  bool get wantKeepAlive => true;

  // ----------------------------------------------------------------------------------------------- state

  final _apiService = ApiService();
  final _dbService = DatabaseService();
  final _places = PlacesClient.shared;

  GoogleMapController? _mapController;
  String? _mapStyle;
  bool _isLoading = true;

  /// The map itself is on screen; until then a sketch of one says that it is coming.
  bool _drawn = false;

  /// The plan and danger zones are still being read (the map itself is already showing).
  bool _loadingLayers = false;

  // Where the traveller is.
  LatLng? _currentPosition;
  LocationFix? _fix;

  /// Location is on and allowed.
  bool _canShowLocation = false;
  StreamSubscription<bool>? _locationSwitch;

  /// The blue dot when we draw it ourselves: the traveller now, and where they were last.
  BitmapDescriptor? _me, _meLast;

  /// Asks for how good the position is once more.
  final _askedWhere = ValueNotifier(0);

  // Where the map looks.
  CameraPosition? _cam;
  LatLng? _camTarget;
  double _camZoom = 14;

  /// The trip's places in order, as they stand on the map. A stop's id is its item's id on the plan.
  List<Map<String, dynamic>> _itinerary = [];

  /// The plan itself: the days, the times, the journeys between the places.
  TripView? _trip;
  String? _tripProblem;
  ClearedTrip? _cleared;
  Timer? _tripReload;
  bool _refreshingScores = false;

  // What is open. One thing at a time, all changes through [_show].
  ViewMode _viewMode = ViewMode.overview;
  String? _stopId;
  MapSpot? _spot;

  /// What is known of it; comes a moment after the card.
  PlaceInfo? _info;
  Map<String, dynamic>? _alert;

  /// The card was opened from the day list: closing it goes back there.
  bool _fromJourney = false;

  /// The card shows a way that was asked for ([WayOnMap]): closing it goes back to where that was.
  bool _forWay = false;

  /// "Directions" was pressed on the open card: closing the way goes back to the card.
  bool _cardWay = false;

  /// What the map shows besides itself, as chosen for the trip [_layersOf].
  MapLayers _layers = const MapLayers();
  String? _layersOf;
  Set<Marker> _savedMarks = {};

  /// Who shares their location with a group of the traveller; null while nobody was asked yet.
  List<PersonOnMap>? _people;
  bool _askingPeople = false;
  Set<Marker> _peopleMarks = {};

  /// The kind looked for last in "Show on map", and those of the times before.
  NearKind? _latest;
  List<NearKind> _used = const [];

  /// Counts what was opened: an answer for something closed since is dropped.
  int _openGen = 0;
  GlobalKey _cardKey = GlobalKey();
  DraggableScrollableController _sheet = DraggableScrollableController();
  bool _adding = false;

  // Search.
  final _searchController = TextEditingController();
  Timer? _debounce;
  bool _searchOpen = false;
  bool _isSearching = false;
  List<PlaceSuggestion> _searchSuggestions = [];
  String _placesSession = const Uuid().v4();

  /// The kinds of places shown around here; null while one is being looked for.
  final Map<NearKind, NearFound?> _near = {};

  // Zones.
  Set<Circle> _geofenceCircles = {};
  List<Map<String, dynamic>> _activeGeofences = [];

  /// Zones v2: real shapes, coloured by their level at [_zoneTime] (null: now).
  Set<Polygon> _zonePolygons = {};

  /// What happened once and is over: a small grey mark each, to read, never an area.
  Set<Marker> _pastMarks = {};
  DateTime? _zoneTime;
  bool _hasTimedZones = false;
  bool _isLoadingGeofences = false;
  Timer? _geofenceRefreshTimer;
  LatLng? _lastViewportSync;
  Timer? _viewportDebounce;
  StreamSubscription<void>? _zoneChanges; // the geofence cache changed -> redraw
  Timer? _zoneReloadDebounce;
  int _refreshTick = 0;

  // What is drawn (rebuilt as whole new sets, never mutated in place).
  Set<Marker> _nearMarkers = {};
  Marker? _spotMarker;
  Set<Polyline> _polylines = {};
  int _buildGen = 0; // newest _buildMapObjects wins

  /// The way from the traveller to what is open, as it is drawn and as the card shows it.
  StopWay _way = StopWay.none;
  String _wayMode = 'DRIVE';
  Set<Polyline> _wayLines = {};

  /// The way they are on, and whether the map goes along with them (until they move it).
  Set<Polyline> _liveLines = const {};
  bool _alongside = true;
  Follow? _liveAt;
  int _wayGen = 0;

  /// The strongest zone the way on the card leads through, kept for the way it was worked out for.
  ({RoadLeg leg, int zones, ZoneV2? zone})? _wayRisk;

  /// The numbered pins: of the trip, or of a day that is shown from the chat.
  late final _pins = StopMarkers(
    dpr: () => MediaQuery.devicePixelRatioOf(context),
    onTap: _openStops,
    onDrawn: () {
      if (mounted) setState(() {});
    },
  );
  List<_TripStop> _tripStops = const [];

  /// The day picked in the strip; null: the whole trip.
  DateTime? _day;

  /// Its places and the one that is open, or all of them: what the numbered pins stand for. The others are small dots meanwhile.
  List<_TripStop> get _shownStops {
    final day = _day, open = _viewMode == ViewMode.stop ? _stopId : null;
    if (day == null) return [for (final s in _tripStops) if (_stopsShown.contains(s) || '${s.stop['id']}' == open) s];
    return [
      for (final s in _tripStops)
        if (_stopsShown.contains(s) && _isOn(s.stop, day) || '${s.stop['id']}' == open) s,
    ];
  }

  /// The numbered places that "Show on map" leaves on it.
  List<_TripStop> get _stopsShown => _layers.stops
      ? _layers.done
            ? _tripStops
            : [
                for (final s in _tripStops)
                  if (!s.behind) s,
              ]
      : const [];

  Set<Marker> _otherDays = {};

  /// The ways of the trip with their roads, and the zoom they are drawn for.
  List<TripWay> _ways = const [];
  List<RoadLeg?> _roads = const [];
  double _drawnFor = 14;
  Set<Marker> _journeys = {};

  late final TabActivity _activity;

  // The tour.

  /// Where map controls start: just under the floating journey bar.
  double get _headerBottom => MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.md;

  /// Where the open map ends: just above the bottom bar, so Google's name stays readable on it.
  double get _foot => AppBars.bottomSpace(MediaQuery.paddingOf(context)) - AppBars.bottomRise + AppSpacing.xs;

  Size get _mapSize => (context.findRenderObject() as RenderBox?)?.size ?? MediaQuery.sizeOf(context);

  // ----------------------------------------------------------------------------------------------- life

  @override
  void initState() {
    super.initState();
    ThemeManager().addListener(_onThemeChanged);
    // The DB is the single source of truth for zones; anything that saves or deletes one redraws them.
    _zoneChanges = _dbService.geofenceChanges.listen((_) {
      _zoneReloadDebounce?.cancel();
      _zoneReloadDebounce = Timer(const Duration(milliseconds: 400), _reloadZones);
    });
    LocationService.instance.saverMode.addListener(_onSaverChanged);
    LocationService.instance.lastFix.addListener(_onPosition);
    LocationService.instance.finding.addListener(_onPosition);
    LocationService.instance.grantState.addListener(_onGrant);
    // Turned on or off in the quick settings.
    _locationSwitch = LocationSwitch.instance.on.listen((_) => unawaited(_getCurrentLocation(ask: false)));
    ZonesV2Store.instance.revision.addListener(_onZonesV2);
    unawaited(ZonesV2Store.instance.load());
    ShownRoute.current.addListener(_onShownRoute);
    SavedPlaces.instance.all.addListener(_onSaved);
    unawaited(SavedPlaces.instance.ready());
    DatabaseService.profileChanges.addListener(_onTripChanged);
    TripApi.instance.changed.addListener(_onPlanChanged);
    NearOnMap.asked.addListener(_onNearAsked);
    WayOnMap.asked.addListener(_onWayAsked);
    ZoneOnMap.asked.addListener(_onZoneAsked);
    LiveWay.instance.addListener(_onLive);
    MainShell.back = _back;
    AppFeedback.lift = _lift;

    // Kept alive behind other tabs: the location dot and the refresh run only while the map shows.
    _activity = TabActivity(tab: ShellTabs.map, current: MainShell.currentTab)..addListener(_onActivity);
    if (_activity.value) _startGeofenceAutoRefresh();
    LiveWay.instance.shown = _activity.value;
    _initialize();
  }

  @override
  void dispose() {
    if (MainShell.back == _back) MainShell.back = null;
    if (AppFeedback.lift == _lift) AppFeedback.lift = null;
    ThemeManager().removeListener(_onThemeChanged);
    LocationService.instance.saverMode.removeListener(_onSaverChanged);
    LocationService.instance.lastFix.removeListener(_onPosition);
    LocationService.instance.finding.removeListener(_onPosition);
    LocationService.instance.grantState.removeListener(_onGrant);
    unawaited(_locationSwitch?.cancel());
    _askedWhere.dispose();
    ZonesV2Store.instance.revision.removeListener(_onZonesV2);
    ShownRoute.current.removeListener(_onShownRoute);
    SavedPlaces.instance.all.removeListener(_onSaved);
    DatabaseService.profileChanges.removeListener(_onTripChanged);
    TripApi.instance.changed.removeListener(_onPlanChanged);
    NearOnMap.asked.removeListener(_onNearAsked);
    ZoneOnMap.asked.removeListener(_onZoneAsked);
    LiveWay.instance
      ..removeListener(_onLive)
      ..shown = false;
    WayOnMap.asked.removeListener(_onWayAsked);
    _tripReload?.cancel();
    _zoneChanges?.cancel();
    _zoneReloadDebounce?.cancel();
    _mapController?.dispose();
    _searchController.dispose();
    _debounce?.cancel();
    _geofenceRefreshTimer?.cancel();
    _viewportDebounce?.cancel();
    _activity
      ..removeListener(_onActivity)
      ..dispose();
    super.dispose();
  }

  /// The map shows as soon as there is somewhere to centre it (the phone's last known position);
  /// a fresh fix, the plan and the danger zones fill in after, each as it arrives.
  Future<void> _initialize() async {
    unawaited(MapWarmup.used());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_drawMe());
    });
    if (LocationService.instance.lastFix.value case final fix?) {
      _fix = fix;
      _currentPosition = LatLng(fix.lat, fix.lon);
      unawaited(_lastKnownLocation()); // whether the phone may show it
      await _updateMapStyle();
    } else {
      await Future.wait([_updateMapStyle(), _lastKnownLocation()]); // no radio wake-up
    }
    if (!mounted) return;
    final hadPosition = _currentPosition != null;
    setState(() {
      _isLoading = false;
      _loadingLayers = true;
    });
    unawaited(
      _getCurrentLocation().then((_) {
        final fresh = _currentPosition;
        // Centred on the fallback city until now: move to where the traveller is.
        if (!hadPosition && fresh != null && mounted) {
          _mapController?.animateCamera(CameraUpdate.newLatLngZoom(fresh, 14));
        }
      }),
    );
    await _loadItinerary(); // cache only: instant
    await _keptTrip();
    await _reloadZones(); // cache only: instant
    await _buildMapObjects();
    if (mounted) setState(() => _loadingLayers = false);

    // Then the server, each as it arrives. A changed plan redraws the map.
    unawaited(_loadTrip());
    unawaited(
      _syncItinerary().then((changed) async {
        if (changed) await _buildMapObjects();
        await _syncZones(spinner: true);
      }),
    );
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted && _viewMode == ViewMode.overview) _fitEverything();
    });
    // Asked before the map was built.
    _onNearAsked();
    _onWayAsked();
    _onZoneAsked();
    _drawPins();
  }

  /// The map came on screen or left it (another tab, the app in the background).
  void _onActivity() {
    if (!mounted) return;
    LiveWay.instance.shown = _activity.value;
    if (_activity.value) {
      if (LiveWay.instance.isOn && _viewMode == ViewMode.overview && WayOnMap.asked.value == null) _openLive();
      MainShell.isNavBarVisible.value = _viewMode == ViewMode.overview && !_searchOpen;
      _startGeofenceAutoRefresh();
      _onPosition(); // where the traveller got to meanwhile
      unawaited(LocationService.instance.grant()); // it may have been allowed in the settings
      unawaited(_loadItinerary().then((_) => _buildMapObjects())); // what the phone has: at once
      unawaited(_keptTrip());
      unawaited(
        _syncItinerary().then((changed) async {
          if (changed && mounted) await _buildMapObjects();
        }),
      );
      unawaited(_syncZones()); // catch up on what changed while away (throttled to every 5 min)
    } else {
      _geofenceRefreshTimer?.cancel();
      _viewportDebounce?.cancel();
      _geofenceRefreshTimer = null;
      // Leave no card (and no hidden bottom bar) behind another tab. It stays while the app is only in the background:
      // somebody back from Google Maps finds the way as they left it.
      if (MainShell.currentTab.value != ShellTabs.map) {
        WayOnMap.forget();
        if (_viewMode != ViewMode.overview || _searchOpen) _show(ViewMode.overview);
      }
    }
    setState(() {}); // the location dot follows
  }

  void _onSaverChanged() {
    if (mounted) setState(() {});
  }

  void _onThemeChanged() {
    _updateMapStyle();
    if (!mounted) return;
    setState(() {});
    if (_ways.isNotEmpty) _drawWays();
    if (_day != null) unawaited(_drawOtherDays());
  }

  Future<void> _updateMapStyle() async {
    try {
      final style = await rootBundle.loadString(
        ThemeManager().isDarkMode ? 'assets/map_style_dark.json' : 'assets/map_style.json',
      );
      if (mounted) setState(() => _mapStyle = style);
    } catch (e) {
      debugPrint('[map] style: $e');
    }
  }

  /// The phone's back button closes what is open before it leaves the map. False when nothing is.
  bool _back() {
    if (!mounted || !_activity.value) return false;
    if (_searchOpen || _viewMode != ViewMode.overview) {
      _closeCard();
      return true;
    }
    if (WayOnMap.goBack()) return true; // to the chat a way was chosen in
    if (_near.isEmpty) return false;
    setState(_near.clear);
    unawaited(_drawNear());
    return true;
  }

  void _say(String message, {bool bad = false}) {
    if (mounted) AppFeedback.show(context, message, kind: bad ? FeedbackKind.error : FeedbackKind.success);
  }

  // ----------------------------------------------------------------------------------------------- position

  /// The position the app keeps changed, or "Use GPS" got a better reading: the dot and its circle follow (the circle
  /// shrinks while it listens). Behind another tab it waits until the map shows again.
  void _onPosition() {
    final svc = LocationService.instance;
    final fix = svc.finding.value?.best ?? svc.lastFix.value;
    if (!mounted || fix == null || !_activity.value) return;
    final was = _currentPosition;
    setState(() {
      _fix = fix;
      _currentPosition = LatLng(fix.lat, fix.lon);
    });
    if (was != null) unawaited(_goWithMe(was, _currentPosition!));
  }

  /// When they last moved the map themselves.
  DateTime? _handled;

  /// On a train the dot would leave the picture: the map goes along, unless they look at something else on it.
  Future<void> _goWithMe(LatLng was, LatLng now) async {
    final c = _mapController, hand = _handled;
    if (c == null || _viewMode != ViewMode.overview || _day != null || _searchOpen || was == now) return;
    if (hand != null && DateTime.now().difference(hand) < const Duration(seconds: 30)) return;
    try {
      final seen = await c.getVisibleRegion();
      if (mounted && _viewMode == ViewMode.overview && seen.contains(was) && !seen.contains(now)) _fit([now], zoom: _camZoom);
    } catch (_) {} // the map is just being put away
  }

  void _onGrant() {
    final allowed = LocationService.instance.grantState.value?.allowed ?? false;
    if (mounted && allowed != _canShowLocation) setState(() => _canShowLocation = allowed);
  }

  Future<void> _lastKnownLocation() async {
    final svc = LocationService.instance;
    await svc.init();
    await svc.grant(); // no prompt here
    final fix = svc.lastFix.value ?? await svc.lastKnown();
    if (!mounted || fix == null) return;
    setState(() {
      _fix = fix;
      _currentPosition = LatLng(fix.lat, fix.lon);
    });
  }

  Future<void> _getCurrentLocation({bool ask = true}) async {
    final svc = LocationService.instance;
    final grant = await svc.grant(request: ask);
    if (!mounted || !grant.allowed) return;
    final fix = await svc.ambient(maxAge: const Duration(minutes: 2));
    if (fix != null && mounted) {
      setState(() {
        _fix = fix;
        _currentPosition = LatLng(fix.lat, fix.lon);
      });
    }
  }

  /// "Where am I": what is known at once, then the exact position (the traveller asked for it).
  Future<void> _centerOnMe() async {
    final known = _currentPosition;
    if (_viewMode == ViewMode.way && known != null && !LiveWay.instance.paused) {
      _alongside = true;
      return _goAlong(known);
    }
    if (known != null) _fit([known], zoom: 15);
    _askedWhere.value++;
    // Off: the phone's own question over the map, and where they were last meanwhile.
    if (!LocationSwitch.instance.current && !await LocationSwitch.instance.turnOn()) {
      if (mounted && known == null) _say('Location is off', bad: true);
      return;
    }
    final exact = await LocationService.instance.precise(refreshScore: true);
    if (!mounted) return;
    if (exact == null) {
      if (known == null) _say('Could not get your location', bad: true);
      return;
    }
    setState(() {
      _fix = exact;
      _currentPosition = LatLng(exact.lat, exact.lon);
    });
    _fit([_currentPosition!]);
  }

  /// The dot is drawn by us when battery saver is on or the position is only approximate (cell towers, Wi-Fi), so that
  /// Google's GPS-style layer (which would show a false pin-point) is off and the real uncertainty is the circle; and when
  /// Location is off or not allowed, where Google's layer shows nothing: the last known place.
  bool get _showOwnDot =>
      _fix != null && (!_canShowLocation || LocationService.instance.saverMode.value || _fix!.isApproximate);

  Marker _ownMarker() => Marker(
    markerId: const MarkerId('me'),
    position: LatLng(_fix!.lat, _fix!.lon),
    icon: (_canShowLocation ? _me : _meLast) ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
    anchor: _me == null ? const Offset(0.5, 1) : const Offset(0.5, 0.5),
    zIndexInt: 600,
    consumeTapEvents: true,
    onTap: () => _askedWhere.value++,
  );

  Future<void> _drawMe() async {
    final dpr = MediaQuery.devicePixelRatioOf(context), icons = MarkerIconCache.instance;
    final me = await icons.me(dpr, live: true), last = await icons.me(dpr, live: false);
    if (!mounted) return;
    setState(() {
      _me = me;
      _meLast = last;
    });
  }

  Circle _ownAccuracyCircle() => Circle(
    circleId: const CircleId('me_accuracy'),
    center: LatLng(_fix!.lat, _fix!.lon),
    radius: _fix!.accuracyM.clamp(20, 5000).toDouble(),
    fillColor: Colors.blue.withValues(alpha: 0.12),
    strokeColor: Colors.blue.withValues(alpha: 0.4),
    strokeWidth: 1,
  );

  // ----------------------------------------------------------------------------------------------- camera

  /// How much of the map the open card hides, from the bottom.
  double get _covered => switch (_viewMode) {
    ViewMode.overview => 0, // the map's own padding keeps clear of the bottom bar
    ViewMode.journey || ViewMode.layers => _mapSize.height * (_sheet.isAttached ? math.min(_sheet.size, MapSheet.half) : MapSheet.half),
    _ => (_cardKey.currentContext?.size?.height ?? 300) + AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
  };

  /// Where messages float while a card stands at the bottom: above it, not over its buttons.
  double _lift() {
    if (!mounted || !_activity.value) return 0;
    return switch (_viewMode) {
      ViewMode.stop || ViewMode.spot || ViewMode.zone || ViewMode.way => _covered,
      // Over a sheet that fills the screen a message has nowhere better to stand than at the bottom.
      ViewMode.journey || ViewMode.layers when _sheet.isAttached && _sheet.size <= MapSheet.half + 0.02 => _covered,
      _ => 0,
    };
  }

  EdgeInsets get _mapPadding =>
      _searchOpen ? EdgeInsets.only(top: _headerBottom + 40) : EdgeInsets.only(top: _headerBottom, bottom: _foot);

  /// Moves the map so that [points] stand in its open part: under the bar and above the card.
  void _fit(List<LatLng> points, {double zoom = 16}) {
    final c = _mapController;
    if (c == null || points.isEmpty || !mounted) return;
    final to = cameraFor(points, map: _mapSize, padding: _mapPadding, covered: _covered, maxZoom: zoom);
    unawaited(c.animateCamera(CameraUpdate.newCameraPosition(to)).catchError((_) {}));
  }

  /// [_fit] once the card that has just been opened has its height.
  void _fitUnderCard(List<LatLng> points, {double zoom = 16}) {
    final gen = _openGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && gen == _openGen) _fit(points, zoom: zoom);
    });
  }

  LatLng? _pointOf(Map<String, dynamic> stop) {
    final lat = (stop['latitude'] as num?)?.toDouble(), lng = (stop['longitude'] as num?)?.toDouble();
    return lat == null || lng == null || (lat == 0 && lng == 0) ? null : LatLng(lat, lng);
  }

  /// The traveller and the whole trip, or the day that is picked.
  void _fitEverything() {
    if (_day case final day? when _dayStops == null) return _fitDay(day);
    _fit([?_currentPosition, for (final d in _itinerary) ?_pointOf(d)], zoom: 14);
  }

  /// A day's places and the ways between them; today with the traveller when they are close.
  void _fitDay(DateTime day) {
    final points = [
      for (final s in _tripStops)
        if (_isOn(s.stop, day)) s.at,
      for (final w in _ways)
        if (w.on(day)) ...[w.a, w.b],
    ];
    final me = _currentPosition;
    final close =
        me != null &&
        day == dayMeant(DateTime.now()) &&
        points.any((p) => distanceM(p.latitude, p.longitude, me.latitude, me.longitude) < 30000);
    _fit([...points, if (close) me], zoom: 15);
  }

  /// A stop belongs to its day; a stay to each day from the way in to the way out.
  static bool _isOn(Map<String, dynamic> stop, DateTime day) {
    final from = tripDay('${stop['date_range_start'] ?? ''}'), to = tripDay('${stop['date_range_end'] ?? ''}');
    return from != null && !day.isBefore(from) && !day.isAfter(to ?? from);
  }

  /// The days on which something begins, for the strip.
  List<DateTime> get _days => {
    for (final s in _tripStops) ?tripDay('${s.stop['date_range_start'] ?? ''}'),
    for (final w in _ways) ?w.day,
  }.toList()..sort();

  void _pickDay(DateTime? day) {
    setState(() => _day = day);
    _drawPins();
    _drawWays();
    _fitEverything();
  }

  /// Today's places, else what is still to come, else the whole trip.
  void _fitTrip() {
    final now = DateTime.now();
    List<LatLng> of(bool Function(TripPhase p) which) => [
      for (final d in _itinerary)
        if (which(tripPhaseOf(d['date_range_start'], d['date_range_end'], now: now))) ?_pointOf(d),
    ];
    final today = of((p) => p == TripPhase.current);
    final left = today.isNotEmpty ? today : of((p) => p != TripPhase.past);
    final points = left.isNotEmpty ? left : of((_) => true);
    final me = _currentPosition;
    final close =
        me != null && points.any((p) => distanceM(p.latitude, p.longitude, me.latitude, me.longitude) < 60000);
    _fit([...points, if (close || points.isEmpty) ?me], zoom: 15);
  }

  /// A way chosen in chat: drawn, and the camera fits it.
  void _onShownRoute() {
    if (!mounted) return;
    setState(() {});
    _drawPins();
    _fitShownRoute();
  }

  /// The places of a day that was opened from the chat. While they are shown the trip's own numbers step back: two places with
  /// a 1 would tell nothing.
  List<RouteStop>? get _dayStops => switch (ShownRoute.current.value?.stops) {
    final s? when s.length > 1 => s,
    _ => null,
  };

  void _drawPins() {
    final day = _dayStops;
    _pins.show([
      if (day != null)
        for (final (i, s) in day.indexed) (at: s.at, number: i + 1, behind: false)
      else
        for (final s in _shownStops) (at: s.at, number: s.number, behind: s.behind),
    ], open: _openPin);
    unawaited(_drawOtherDays());
  }

  /// The places of the days that are not picked: a dot each, there to find and to tap.
  Future<void> _drawOtherDays() async {
    final day = _dayStops == null ? _day : null, dpr = MediaQuery.devicePixelRatioOf(context), color = AppColors.primary;
    if (day == null && _otherDays.isEmpty) return;
    final dots = day == null
        ? const <Marker>{}
        : {
            for (final s in _stopsShown)
              if (!_isOn(s.stop, day))
                Marker(
                  markerId: MarkerId('other_${s.number}'),
                  position: s.at,
                  icon: await MarkerIconCache.instance.painted(
                    'dot|${color.toARGB32()}',
                    Rect.fromCircle(center: Offset.zero, radius: 14), // as large as a finger needs
                    dpr,
                    (canvas) => canvas
                      ..drawCircle(Offset.zero, 5.5, Paint()..color = Colors.white)
                      ..drawCircle(Offset.zero, 4, Paint()..color = color.withValues(alpha: 0.55)),
                  ),
                  anchor: const Offset(0.5, 0.5),
                  consumeTapEvents: true,
                  onTap: () => _openStop(s.stop),
                ),
          };
    if (mounted && day == (_dayStops == null ? _day : null)) setState(() => _otherDays = dots);
  }

  /// Whose card is open, among the numbered places.
  int? get _openPin {
    final day = _dayStops, spot = _spot;
    final i = switch (_viewMode) {
      ViewMode.spot when day != null && spot != null => day.indexWhere((s) => s.at == spot.at),
      ViewMode.stop when day == null => _shownStops.indexWhere((s) => '${s.stop['id']}' == _stopId),
      _ => -1,
    };
    return i < 0 ? null : i;
  }

  /// A numbered pin was tapped. One that stands for several opens them up, or lists them when they are at one place.
  Future<void> _openStops(List<int> of) async {
    final day = _dayStops, stops = _shownStops;
    if (day == null && of.any((i) => i >= stops.length)) return; // the trip changed under the finger
    void open(int i) => day == null ? _openStop(stops[i].stop) : _openSpot(MapSpot.ofDay(day[i]));
    if (of.length == 1) return open(of.first);
    unawaited(HapticFeedback.selectionClick());
    final at = [for (final i in of) day == null ? stops[i].at : day[i].at];
    final wide = at.map((p) => distanceM(p.latitude, p.longitude, at.first.latitude, at.first.longitude)).reduce(math.max);
    if (wide > 30) return _fit(at, zoom: 19);
    final i = await showQuickCard<int>(
      context,
      padded: false,
      builder: (_) => _StopsHere([
        for (final i in of)
          (
            index: i,
            number: day == null ? stops[i].number : i + 1,
            name: day == null ? '${stops[i].stop['name'] ?? 'Stop'}' : day[i].name,
            when: day == null ? _whenOf(stops[i].stop) : null,
          ),
      ]),
    );
    if (i != null && mounted) open(i);
  }

  void _fitShownRoute() {
    final r = ShownRoute.current.value;
    if (r == null || r.line.length < 2) return;
    // After the tab switch settles: a camera move on a map that is not laid out yet is lost.
    Future<void>.delayed(const Duration(milliseconds: 350), () => _fit(r.line));
  }

  MapLines get _lines => MapLines(MediaQuery.devicePixelRatioOf(context));

  Set<Polyline> _shownRouteLines() {
    final r = ShownRoute.current.value;
    return r == null ? const {} : _lines.chosen(r.line, r.clear ? AppColors.success : AppColors.warning);
  }

  Set<Marker> _shownRouteMarkers() {
    final r = ShownRoute.current.value;
    if (r == null || r.stops.length > 1) return const {};
    return {
      Marker(
        markerId: const MarkerId('shown_route_dest'),
        position: r.destination.at,
        icon: BitmapDescriptor.defaultMarkerWithHue(r.clear ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueOrange),
        infoWindow: InfoWindow(title: r.destination.name),
        zIndexInt: 500,
      ),
    };
  }

  // ----------------------------------------------------------------------------------------------- the trip

  static DateTimeRange? _rangeOf(Map<String, dynamic> d) {
    final start = DateTime.tryParse('${d['date_range_start'] ?? ''}');
    final end = DateTime.tryParse('${d['date_range_end'] ?? ''}');
    return start != null && end != null ? DateTimeRange(start: start, end: end) : null;
  }

  /// The trip in date order, undated stops last (spec §5.18).
  static List<Map<String, dynamic>> _byTripDates(List<Map<String, dynamic>> list) => sortByTripDates(list, _rangeOf);

  /// The phone's copy of the plan, for the bar and the cards.
  Future<void> _keptTrip() async {
    final kept = await TripApi.instance.kept();
    final cleared = await TripChanges.instance.cleared();
    if (!mounted) return;
    setState(() {
      _trip = kept ?? _trip;
      _cleared = cleared;
    });
    unawaited(_recall());
    unawaited(_findWays());
  }

  /// The plan as the server has it now.
  Future<void> _loadTrip() async {
    if (_trip == null) await _keptTrip();
    try {
      final v = await TripApi.instance.get();
      final cleared = await TripChanges.instance.cleared();
      if (!mounted) return;
      setState(() {
        _trip = v;
        _cleared = cleared;
        _tripProblem = null;
      });
      unawaited(_recall());
      unawaited(_findWays());
    } catch (e) {
      debugPrint('[map] trip: $e');
      if (mounted) setState(() => _tripProblem = 'Your trip could not be read. Check the internet and try again.');
    }
  }

  void _onPlanChanged() {
    if (mounted) unawaited(_loadTrip());
  }

  /// The trip was saved somewhere (an import, a chat edit, a card here): the map shows it right away from the phone's
  /// copy, then checks the server.
  void _onTripChanged() {
    _tripReload?.cancel();
    _tripReload = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted) return;
      final before = _itinerary;
      await _loadItinerary();
      await _buildMapObjects();
      if (!mounted) return;
      unawaited(
        _syncItinerary().then((changed) async {
          if (changed && mounted) await _buildMapObjects();
        }),
      );
      if (_sameDestinations(before, _itinerary)) return; // only the profile changed
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (mounted && _viewMode == ViewMode.overview) _fitEverything();
      });
    });
  }

  /// Cache only (fast). The server is asked by [_syncItinerary].
  Future<void> _loadItinerary() async {
    try {
      final user = await _dbService.getUserProfile();
      if (user?.id == null) return;
      final local = await _dbService.getDestinations(user!.id!);
      if (mounted) setState(() => _itinerary = _byTripDates(local));
    } catch (e) {
      debugPrint('[map] stops not read: $e');
    }
  }

  /// Asks the server and makes the cache EXACTLY what it says, including "nothing".
  /// Returns true when the list changed.
  Future<bool> _syncItinerary() async {
    try {
      final response = await _apiService.getItineraryDestinations();
      if (response['success'] != true) return false;
      final destinations = _byTripDates(List<Map<String, dynamic>>.from(response['destinations'] ?? const []));
      final user = await _dbService.getUserProfile();
      if (user?.id != null) await _dbService.replaceDestinations(user!.id!, destinations);
      final changed = !_sameDestinations(_itinerary, destinations);
      if (mounted && changed) setState(() => _itinerary = destinations);
      return changed;
    } catch (e) {
      debugPrint('[map] stops not synced: $e (using the phone\'s copy)');
      return false;
    }
  }

  bool _sameDestinations(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (a.length != b.length) return false;
    const keys = [
      'id', 'name', 'latitude', 'longitude', 'date_range_start', 'date_range_end', 'safety_score', 'current_aqi', //
    ];
    for (var i = 0; i < a.length; i++) {
      for (final k in keys) {
        if (a[i][k] != b[i][k]) return false;
      }
    }
    return true;
  }

  Future<void> _refreshSafetyScores() async {
    if (_refreshingScores) return;
    setState(() => _refreshingScores = true);
    try {
      final response = await _apiService.recalculateAllSafetyScores();
      if (response['success'] == true) {
        await _syncItinerary(); // wait for the new scores (the cache alone still had the old ones)
        await _buildMapObjects();
        _say('Safety scores are up to date');
      }
    } catch (e) {
      _say('Could not refresh the safety scores. ${AppFeedback.friendly(e, fallback: 'Try again.')}', bad: true);
    } finally {
      if (mounted) setState(() => _refreshingScores = false);
    }
  }

  // ----------------------------------------------------------------------------------------------- what is drawn

  Future<void> _buildMapObjects() async {
    final now = DateTime.now();
    _tripStops = [
      for (final (i, dest) in _itinerary.indexed)
        if (_pointOf(dest) case final at?)
          (
            at: at,
            number: i + 1,
            behind: tripPhaseOf(dest['date_range_start'], dest['date_range_end'], now: now) == TripPhase.past,
            stop: dest,
          ),
    ];
    if (!mounted) return;
    _drawPins();
    await _findWays();
  }

  /// The ways between the places, from the plan with its trains and flights; without one from the places alone. First with the
  /// roads the phone has, then with those it asks for.
  Future<void> _findWays() async {
    final gen = ++_buildGen;
    final plan = _trip?.plan;
    final items = plan != null && !plan.isEmpty && _tripStops.any((s) => plan.items.any((i) => i.id == '${s.stop['id']}'))
        ? plan.items
        : [
            for (final s in _tripStops)
              TripItem(
                id: '${s.stop['id']}',
                kind: ItemKind.visit,
                place: TripSpot(name: '${s.stop['name'] ?? ''}', lat: s.at.latitude, lng: s.at.longitude),
                start: s.stop['date_range_start'] as String?,
                end: s.stop['date_range_end'] as String?,
              ),
          ];
    final ways = waysOf(items, DateTime.now()), asks = [for (final w in ways) w.ask];
    var roads = await TripRoads.instance.along(asks, ask: false);
    if (!mounted || gen != _buildGen) return;
    _ways = ways;
    _roads = roads;
    if (_day != null && !_days.contains(_day)) {
      _day = null; // nothing is left on it
      _drawPins();
    }
    _drawWays();
    if (![for (final (i, a) in asks.indexed) a != null && roads[i] == null].contains(true)) return;
    roads = await TripRoads.instance.along(asks);
    if (!mounted || gen != _buildGen) return;
    _roads = roads;
    _drawWays();
  }

  void _drawWays() {
    _drawnFor = _camZoom;
    final keep = [
      for (final (i, w) in _ways.indexed)
        if (_layers.done || w.when != LegWhen.done) i,
    ];
    final model = TripMapModel.of(
      [for (final i in keep) _ways[i]],
      [for (final i in keep) _roads.elementAtOrNull(i)],
      zoom: _camZoom,
      day: _day,
    );
    setState(() => _polylines = _lines.trip(model.lines, color: AppColors.primary, doneColor: AppColors.textHint));
    unawaited(_drawJourneys(model.journeys));
  }

  /// A small sign on the middle of each journey: the train, the flight, the bus. A tap opens it.
  Future<void> _drawJourneys(List<JourneyMark> marks) async {
    final gen = _buildGen, dpr = MediaQuery.devicePixelRatioOf(context);
    final out = {
      for (final m in marks)
        Marker(
          markerId: MarkerId('journey_${m.item.id}'),
          position: m.at,
          icon: await _journeySign(m, dpr),
          anchor: const Offset(0.5, 0.5),
          zIndexInt: 60,
          consumeTapEvents: true,
          onTap: () => unawaited(_openItem(m.item)),
        ),
    };
    if (mounted && gen == _buildGen) setState(() => _journeys = out);
  }

  Future<BitmapDescriptor> _journeySign(JourneyMark m, double dpr) {
    final done = m.when == LegWhen.done && !m.strong;
    final ink = done ? AppColors.textSecondary : AppColors.primary, back = AppColors.surface, icon = m.item.mode!.icon;
    return MarkerIconCache.instance.painted(
      'journey|${icon.codePoint}|${ink.toARGB32()}|${back.toARGB32()}',
      Rect.fromCircle(center: Offset.zero, radius: 17),
      dpr,
      (canvas) {
        canvas
          ..drawCircle(
            const Offset(0, 1),
            13,
            Paint()
              ..color = const Color(0x40000000)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
          )
          ..drawCircle(Offset.zero, 13, Paint()..color = ink)
          ..drawCircle(Offset.zero, 11.5, Paint()..color = back);
        final sign = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(fontSize: 15, height: 1, fontFamily: icon.fontFamily, package: icon.fontPackage, color: ink),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        sign
          ..paint(canvas, -sign.size.center(Offset.zero))
          ..dispose();
      },
    );
  }

  /// The way from where the traveller is to [to], by car and on foot: shown on its card, and the chosen one drawn on
  /// the map in blue.
  /// Somebody who [asked] for the way sees all of it, on foot at first when it is close (or by the [mode] they named).
  Future<void> _loadWay(LatLng to, {bool asked = false, String? mode}) async {
    final gen = ++_wayGen;
    if (asked && _currentPosition == null) {
      setState(() => _way = const StopWay(loading: true));
      await _getCurrentLocation(); // the first position is worth waiting for
      if (!mounted || gen != _wayGen) return;
    }
    final here = _currentPosition;
    if (here == null) {
      setState(() => _way = const StopWay(noLocation: true));
      return;
    }
    final far = distanceM(here.latitude, here.longitude, to.latitude, to.longitude);
    setState(() {
      _way = const StopWay(loading: true);
      if (asked) _wayMode = mode ?? (far < 1500 ? 'WALK' : 'DRIVE');
    });
    final got = await Future.wait([
      TripRoads.instance.from(here, to),
      far <= 6000 ? TripRoads.instance.from(here, to, mode: 'WALK') : Future<RoadLeg?>.value(null),
    ]);
    if (!mounted || gen != _wayGen) return;
    setState(() {
      _way = got[0] == null && got[1] == null
          ? StopWay(
              crow: '${metresText(far)} ${compassWord(here.latitude, here.longitude, to.latitude, to.longitude)}',
            )
          : StopWay(drive: got[0], walk: got[1]);
      if (_wayMode == 'WALK' && got[1] == null) _wayMode = 'DRIVE';
      _wayLines = _linesOfWay();
    });
    // Somebody planning from home looks at the place, not at half the country.
    if (asked || far <= 40000) _fit([here, to, ...?_way.leg(_wayMode)?.line]);
    if (_forWay) unawaited(_compare(to));
  }

  /// The ways there as they are now, the safest first and drawn, for the mode on the card.
  Future<void> _compare(LatLng to) async {
    final gen = _wayGen, mode = _wayMode, here = _currentPosition;
    if (here == null || !(_way.leg(mode)?.onRoad ?? false) || _way.choices.containsKey(mode)) return;
    final got = await WayChoice.ask(here, to, mode: mode);
    if (!mounted || gen != _wayGen || got == null || got.isEmpty) return;
    setState(() {
      _way = _way.taking(mode, got.first.leg, got);
      _wayLines = _linesOfWay();
    });
  }

  Set<Polyline> _linesOfWay() {
    final leg = _way.leg(_wayMode);
    return {
      if (_forWay) ..._lines.besides([for (final c in _way.choices[_wayMode] ?? const <WayChoice>[]) if (!identical(c.leg, leg)) c.leg]),
      ..._lines.way(leg),
    };
  }

  // ----------------------------------------------------------------------------------------------- on the way

  Future<void> _startWay() async {
    final s = _spot, leg = _way.leg(_wayMode);
    if (s == null || leg == null || !leg.onRoad) return;
    unawaited(HapticFeedback.lightImpact());
    if (!LocationSwitch.instance.current && !await LocationSwitch.instance.turnOn()) {
      return _say('Location is off', bad: true);
    }
    if (!mounted) return;
    WayOnMap.forget();
    LiveWay.instance.start(s, leg, others: [for (final c in _way.choices[_wayMode] ?? const <WayChoice>[]) c.leg]);
    _openLive();
  }

  void _openLive() {
    final live = LiveWay.instance, s = live.spot, here = _currentPosition;
    if (s == null) return;
    _alongside = true;
    _show(ViewMode.way, spot: s);
    if (_openPin == null) unawaited(_pin(s));
    if (live.state?.at == Follow.there || here == null) return _fitUnderCard([s.at]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _viewMode == ViewMode.way) _goAlong(here);
    });
  }

  void _goAlong(LatLng here) => _fit([here], zoom: LiveWay.instance.state?.way.mode == 'WALK' ? 17 : 15.5);

  /// They moved, left the way, arrived, or it ended.
  void _onLive() {
    if (!mounted) return;
    final live = LiveWay.instance, s = live.state, track = live.track, was = _liveAt;
    _liveAt = s?.at;
    if (was != null && s != null && was != s.at && _viewMode == ViewMode.way) {
      if (s.at == Follow.there) unawaited(HapticFeedback.mediumImpact());
      if (s.at == Follow.off) unawaited(HapticFeedback.lightImpact());
    }
    setState(() {
      if (s == null || track == null || s.at == Follow.there) {
        _liveLines = const {};
      } else {
        final (behind, ahead) = track.cut(s.along);
        _liveLines = _lines.live(behind, ahead);
      }
    });
    if (_viewMode != ViewMode.way) return;
    if (!live.isOn) return _show(ViewMode.overview);
    if (s?.here case final here? when _alongside && s!.at != Follow.there) _goAlong(here);
  }

  Future<void> _newWay() async {
    if (!await LiveWay.instance.again() && mounted) _say('No new way just now. This one stays on the map', bad: true);
  }

  /// The strongest zone the way on the card leads through now; [except] is told on the card already.
  ZoneV2? _riskOnWay({ZoneV2? except}) {
    final leg = _way.leg(_wayMode);
    if (leg == null || !leg.onRoad) return null;
    final store = ZonesV2Store.instance;
    if (_wayRisk?.leg != leg || _wayRisk?.zones != store.revision.value) {
      _wayRisk = (leg: leg, zones: store.revision.value, zone: zoneOnWay(leg.line, store.zones));
    }
    final zone = _wayRisk!.zone;
    return zone?.id == except?.id ? null : zone;
  }

  void _pickWayMode(String mode) {
    setState(() {
      _wayMode = mode;
      _wayLines = _linesOfWay();
    });
    if (_spot case final s? when _forWay) unawaited(_compare(s.at));
  }

  // ----------------------------------------------------------------------------------------------- what is open

  /// Opens one thing and closes everything else.
  void _show(
    ViewMode mode, {
    String? stop,
    MapSpot? spot,
    Map<String, dynamic>? alert,
    bool fromJourney = false,
    bool forWay = false,
    bool search = false,
  }) {
    setState(() {
      _openGen++;
      _wayGen++;
      _way = StopWay.none;
      _wayLines = {};
      _viewMode = mode;
      _stopId = stop;
      _spot = spot;
      _info = spot == null ? null : PlaceInfos.instance.known(spot);
      _spotMarker = null;
      _alert = alert;
      _fromJourney = fromJourney;
      _forWay = forWay;
      _cardWay = false;
      _searchOpen = search;
      _isSearching = false;
      _searchSuggestions = [];
      _cardKey = GlobalKey();
      if (mode == ViewMode.journey || mode == ViewMode.layers) _sheet = DraggableScrollableController();
    });
    _day == null ? _pins.open(_openPin) : _drawPins();
    _debounce?.cancel();
    _searchController.clear();
    if (!search) FocusScope.of(context).unfocus();
    MainShell.isNavBarVisible.value = mode == ViewMode.overview && !search;
  }

  /// Closes the open card: back to the day list when it was opened there, or to the screen the way was asked on. The map
  /// stays where it was moved.
  void _closeCard() {
    if (_cardWay) {
      setState(() => _forWay = _cardWay = false);
      if (_spot case final s?) _fitUnderCard([s.at]);
      return;
    }
    if (_fromJourney) return _openJourney();
    final asked = _forWay;
    _show(ViewMode.overview);
    if (asked) WayOnMap.goBack();
  }

  void _openJourney() {
    _show(ViewMode.journey);
    unawaited(_loadTrip());
    _fitUnderCard(const []);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _viewMode == ViewMode.journey) _fitTrip();
    });
  }

  void _openStop(Map<String, dynamic> stop, {bool fromJourney = false}) {
    final at = _pointOf(stop);
    if (at == null) return;
    final it = _itemOf('${stop['id']}'), p = it?.spot;
    final spot = p == null
        ? MapSpot(at: at, name: '${stop['name'] ?? 'Stop'}', city: stop['city'] as String?)
        : MapSpot.ofTrip(p, at, stay: it!.kind == ItemKind.stay);
    _show(ViewMode.stop, stop: '${stop['id']}', spot: spot, fromJourney: fromJourney);
    _fitUnderCard([at], zoom: 15);
    unawaited(_loadWay(at));
    unawaited(_loadInfo(spot));
  }

  /// The number each item has on the map.
  Map<String, int> get _numbers => {
    for (final (i, d) in _itinerary.indexed)
      if (_pointOf(d) != null) '${d['id']}': i + 1,
  };

  /// A line of the day list: a place opens on the map, a journey (or a place the map does not know) as its own card.
  Future<void> _openItem(TripItem it) async {
    final stop = _itinerary.where((d) => '${d['id']}' == it.id).firstOrNull;
    if (stop != null && it.kind != ItemKind.travel) return _openStop(stop, fromJourney: true);
    await _itemCard(it);
  }

  /// Everything about an item of the trip: booking, notes, price.
  Future<void> _itemCard(TripItem it) async {
    final looks = _trip?.forItem(it.id) ?? const <TripSuggestion>[];
    final act = await showQuickCard<String>(
      context,
      builder: (_) => TripItemSheet(item: it, suggestions: looks, rail: _trip?.rail[it.id]),
    );
    if (!mounted || act == null) return;
    switch (act) {
      case 'edit':
        await _editItem(_trip?.plan.items.where((i) => i.id == it.id).firstOrNull ?? it); // a check may have changed it
      case 'remove':
        await TripChanges.instance.remove(context, it);
      case final m when m.startsWith('m:'):
        await TripMarks.instance.set(context, it, TripMark.values.asNameMap()[m.substring(2)]);
      default:
        context.go(Routes.trip); // a suggestion: the Trip page does what it offers
    }
  }

  /// The place that is on now, or the next one, comes out from under the sheet when that has grown.
  void _onSheetHeight(double share) {
    if (share > MapSheet.half + 0.02 || _day != null) return;
    final items = _trip?.plan.items ?? const <TripItem>[], now = DateTime.now(), on = itemOnNow(items, now);
    final id = (on ?? nextItem(items, now))?.id, stop = _itinerary.where((d) => '${d['id']}' == id).firstOrNull;
    if (stop == null ? null : _pointOf(stop) case final at?) _keepInSight(at);
  }

  /// The map was taken in hand: the sheet makes room, but stays.
  void _makeRoom() {
    if (_viewMode != ViewMode.journey && _viewMode != ViewMode.layers || !_sheet.isAttached) return;
    final height = MediaQuery.sizeOf(context).height;
    final low = _viewMode == ViewMode.journey ? JourneySheet.low(context, height) : ShowSheet.low(context, height);
    if (_sheet.size > low + 0.02) unawaited(_sheet.animateTo(low, duration: AppMotion.medium, curve: AppMotion.standard));
  }

  /// How far a day leads over its roads and rails; null while one of them is not known.
  double? _kmOf(DateTime day) {
    var metres = 0.0, any = false;
    for (final (i, w) in _ways.indexed) {
      if (w.day != day) continue;
      any = true;
      if (w.ask == null) {
        metres += w.metres; // through the air, over water
      } else if (_roads.elementAtOrNull(i)?.metres case final m?) {
        metres += m;
      } else {
        return null;
      }
    }
    return any ? metres / 1000 : null;
  }

  /// A button of what is on now.
  void _onFace(FaceDo act, NowFace f) {
    switch (act) {
      case FaceDo.way:
        if (f.way case final to? when to.placed) _openSpot(MapSpot.ofTrip(to, LatLng(to.lat!, to.lng!)), forWay: true);
      case FaceDo.done:
        if (f.item case final it?) unawaited(TripMarks.instance.set(context, it, TripMark.done));
      case FaceDo.open:
        if (f.item case final it?) unawaited(_itemCard(it));
      case FaceDo.wake:
        if (f.item case final it?) unawaited(wakeBefore(context, it));
      case FaceDo.bed:
        _show(ViewMode.overview);
        unawaited(_findNear(NearKind.hotel));
      case FaceDo.add:
        _openSearch();
      case FaceDo.show:
        unawaited(context.push(Routes.flex));
      case FaceDo.ask:
        if (f.ask case final q?) AssistantScreen.ask(context, q);
    }
  }

  TripItem? _itemOf(String? id) => _trip?.plan.items.where((i) => i.id == id).firstOrNull;

  Future<void> _editItem(TripItem? it) async {
    final plan = _trip?.plan;
    if (it == null || plan == null) {
      _say('Your trip is still being read. Try again in a moment.', bad: true);
      return _loadTrip();
    }
    await TripChanges.instance.edit(context, it, plan);
  }

  Future<void> _removeStop(TripItem? it) async {
    if (it == null) return _editItem(null);
    final gen = _openGen;
    if (await TripChanges.instance.remove(context, it) && mounted && gen == _openGen) _closeCard();
  }

  // ----------------------------------------------------------------------------------------------- any other place

  /// Opens the card of [s] with its pin. [around]: what should be in sight with it. [forWay]: the traveller asked for the
  /// way there, by [mode].
  void _openSpot(
    MapSpot s, {
    List<LatLng> around = const [],
    double zoom = 16,
    bool forWay = false,
    String? mode,
  }) {
    // A stop of the trip opens as that, with its part in the trip.
    if (_stopOf(s) case final stop? when !forWay) return _openStop(stop);
    _show(ViewMode.spot, spot: s, forWay: forWay);
    if (_openPin == null) unawaited(_pin(s)); // a place of the day has its number
    _fitUnderCard([s.at, ...around], zoom: zoom);
    unawaited(_loadWay(s.at, asked: forWay, mode: mode));
    unawaited(_loadInfo(s));
  }

  /// The stop of the trip that [s] is, when it has its number on the map.
  Map<String, dynamic>? _stopOf(MapSpot s) {
    if (_dayStops != null) return null;
    final it = _onTrip(s);
    return it == null || it.kind == ItemKind.travel ? null : _tripStops.where((d) => '${d.stop['id']}' == it.id).firstOrNull?.stop;
  }

  /// What the guide on the phone knows of the open place at once, and what the server and Google say a moment later.
  Future<void> _loadInfo(MapSpot s) async {
    if (s.person || s.name == null || (s.held && s.googleId == null && s.placeId == null)) return;
    final gen = _openGen, had = _info != null;
    void add(PlaceInfo? i) {
      if (i == null || i.isEmpty || !mounted || gen != _openGen) return;
      setState(() => _info = _info?.and(i) ?? i);
      _keepInSight(s.at);
    }

    // The search that found it told the rest already: asking again would only cost.
    final told = s.near != null && !const {NearKind.hotel, NearKind.sight}.contains(s.kind);
    await Future.wait([
      PlaceInfos.instance.onPhone(s).then(add),
      if (!had && !told) PlaceInfos.instance.ask(s).then(add),
    ]);
  }

  /// The card grew: its place comes out from under it.
  void _keepInSight(LatLng at) {
    final gen = _openGen, c = _mapController;
    if (c == null) return;
    // Once it has its new height.
    Future<void>.delayed(AppMotion.medium, () async {
      if (!mounted || gen != _openGen || _forWay) return;
      try {
        final p = await c.getScreenCoordinate(at);
        if (!mounted || gen != _openGen) return;
        final y = p.y / MediaQuery.devicePixelRatioOf(context);
        if (y > _mapSize.height - _covered && y < _mapSize.height) _fit([at], zoom: _camZoom);
      } catch (_) {}
    });
  }

  /// "Directions" on the open card: the whole way, and the card makes room for it.
  void _wayFromCard() {
    final s = _spot;
    if (s == null) return;
    setState(() => _forWay = _cardWay = true);
    final leg = _way.leg(_wayMode), here = _currentPosition;
    if (leg == null || here == null) return unawaited(_loadWay(s.at, asked: true));
    _fitUnderCard([here, s.at, ...leg.line]);
    unawaited(_compare(s.at));
  }

  /// "Directions" was pressed somewhere in the app.
  void _onWayAsked() {
    final way = WayOnMap.asked.value;
    if (way == null || !mounted || _isLoading) return;
    WayOnMap.asked.value = null;
    // The tab is still sliding in: a camera move on a map that is not laid out yet is lost.
    Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (mounted) unawaited(_showWay(way));
    });
  }

  /// "Show on map" was pressed on an area's page.
  void _onZoneAsked() {
    final z = ZoneOnMap.asked.value;
    if (z == null || !mounted || _isLoading) return;
    ZoneOnMap.asked.value = null;
    // After the tab has slid in and a new map has had its first look at the whole trip (see _initialize).
    Future<void>.delayed(const Duration(milliseconds: 650), () {
      if (!mounted) return;
      _show(ViewMode.overview);
      final b = z.bbox;
      _fit(b.length == 4 && b.any((v) => v != 0) ? [LatLng(b[0], b[1]), LatLng(b[2], b[3])] : [z.center]);
    });
  }

  Future<void> _showWay(WayAsked way) async {
    if (way.spot case final s?) return _openSpot(s, forWay: true, mode: way.mode);
    // Known by name only: found first.
    _show(
      ViewMode.spot,
      spot: MapSpot(at: _camTarget ?? _currentPosition ?? const LatLng(0, 0)),
      forWay: true,
    );
    setState(() => _way = const StopWay(loading: true));
    final gen = _openGen;
    MapSpot? found;
    try {
      if (way.googleId case final id?) {
        final p = await _places.details(id);
        if (p != null) {
          found = MapSpot(
            at: LatLng(p.latitude, p.longitude),
            name: p.name.isEmpty ? way.name : p.name,
            address: p.formattedAddress,
            city: p.city,
            googleId: id,
          );
        }
      } else {
        final near = _currentPosition ?? _camTarget;
        final p = (await _places.searchText(
          way.name,
          maxResults: 1,
          nearLat: near?.latitude,
          nearLng: near?.longitude,
        )).firstOrNull;
        if (p != null) {
          found = MapSpot(at: LatLng(p.latitude, p.longitude), name: p.name, address: p.address, googleId: p.id);
        }
      }
    } catch (e) {
      debugPrint('[map] no way to a name: $e');
    }
    if (!mounted || gen != _openGen) return;
    if (found != null) return _openSpot(found, forWay: true, mode: way.mode);
    _show(ViewMode.overview);
    AppFeedback.error(
      context,
      'Could not find ${way.name} on the map.',
      action: SnackBarAction(label: 'Google Maps', onPressed: () => unawaited(searchGoogleMaps(way.name))),
    );
  }

  Future<void> _pin(MapSpot s) async {
    final gen = _openGen;
    final icon = await MarkerIconCache.instance.drop(
      s.kind?.color ?? AppColors.error,
      MediaQuery.devicePixelRatioOf(context),
    );
    if (!mounted || gen != _openGen) return;
    setState(
      () => _spotMarker = Marker(
        markerId: const MarkerId('spot'),
        position: s.at,
        icon: icon,
        anchor: const Offset(0.5, 1),
        zIndexInt: 900,
        consumeTapEvents: true,
      ),
    );
  }

  /// The tour holds the map by itself: a pin drops under its finger, the card opens, and a little later both go again.
  Future<void> _holdForTour(TourStage tour) async {
    if (!await tour.finger(TourHand.hold) || !mounted) return;
    final map = _mapController, from = _camTarget, zoom = _camZoom, tip = tour.tip;
    if (map == null || tip == null || _viewMode != ViewMode.overview) return;
    LatLng? at;
    try {
      // The map counts in the screen's own dots, from its own corner.
      final here = (context.findRenderObject()! as RenderBox).globalToLocal(tip) * MediaQuery.devicePixelRatioOf(context);
      at = await map.getLatLng(ScreenCoordinate(x: here.dx.round(), y: here.dy.round()));
    } catch (e) {
      debugPrint('[map] the point under the finger is not known: $e');
    }
    at ??= from;
    if (at == null || !tour.on || !mounted) return;
    unawaited(_holdMap(at));
    final gen = _openGen;
    try {
      if (!await tour.wait(const Duration(milliseconds: 900))) return;
      tour.look(Spots.mapCard);
      if (await tour.wait(const Duration(milliseconds: 4200))) tour.look(null);
    } finally {
      if (mounted && gen == _openGen) {
        _closeCard();
        if (from != null) unawaited(map.animateCamera(CameraUpdate.newLatLngZoom(from, zoom)));
      }
    }
  }

  /// A finger was held on the map: a pin drops there, and its card says what stands at that point.
  Future<void> _holdMap(LatLng at) async {
    unawaited(HapticFeedback.mediumImpact());
    _openSpot(MapSpot(at: at, held: true), zoom: math.max(_camZoom, 14));
    final gen = _openGen;
    final found = await lookUpSpot(at);
    if (!mounted || gen != _openGen) return;
    setState(() => _spot = found);
    unawaited(_loadInfo(found));
  }

  /// A place name printed on the map was tapped: the open card gives way to that place's card.
  Future<void> _openMapPlace(String placeId) => _openPlace(placeId);

  /// Reads a Google place and opens its card. [name] is what the search called it.
  Future<void> _openPlace(String placeId, {String? name, String? session}) async {
    final own = _dayStops != null ? null : _trip?.plan.items.where((i) => i.kind != ItemKind.travel && i.place?.gplace == placeId).firstOrNull;
    if (own != null) {
      final stop = _tripStops.where((d) => '${d.stop['id']}' == own.id).firstOrNull;
      if (stop != null) return _openStop(stop.stop);
    }
    _show(ViewMode.spot, spot: MapSpot(at: _camTarget ?? _currentPosition ?? const LatLng(0, 0)));
    setState(() => _way = const StopWay(loading: true));
    final gen = _openGen;
    PlaceDetails? found;
    try {
      found = await _places.details(placeId, sessionToken: session);
    } catch (e) {
      debugPrint('[map] place not read: $e');
    }
    if (!mounted || gen != _openGen) return;
    final called = found == null || found.name.isEmpty ? name : found.name;
    if (found == null || called == null) {
      _show(ViewMode.overview);
      return _say('Could not open that place. Check your connection and try again.', bad: true);
    }
    final s = MapSpot(
      at: LatLng(found.latitude, found.longitude),
      name: called,
      address: found.formattedAddress,
      city: found.city,
      googleId: placeId,
    );
    if (_stopOf(s) case final stop?) return _openStop(stop);
    // The card is open already: it takes the place in, nothing slides in twice.
    setState(() {
      _spot = s;
      _info = PlaceInfos.instance.known(s);
    });
    unawaited(_pin(s));
    _fitUnderCard([s.at]);
    unawaited(_loadWay(s.at));
    unawaited(_loadInfo(s));
  }

  /// The same place on the trip already: the same Google place, or the same name within 60 m.
  TripItem? _onTrip(MapSpot s) {
    for (final it in _trip?.plan.items ?? const <TripItem>[]) {
      final p = it.place;
      if (p == null) continue;
      if (s.googleId != null && p.gplace == s.googleId) return it;
      if (p.placed && p.name == s.name && distanceM(p.lat!, p.lng!, s.at.latitude, s.at.longitude) < 60) return it;
    }
    return null;
  }

  Future<void> _addSpot(MapSpot s) async {
    if (_adding) return;
    final item = await askWhen(
      context,
      spot: s.toTrip(),
      plan: _trip?.plan ?? const TripPlan(),
      stay: s.kind == NearKind.hotel,
    );
    if (item == null || !mounted) return;
    setState(() => _adding = true);
    final added = await TripChanges.instance.add(context, item);
    if (!mounted) return;
    setState(() => _adding = false);
    if (added != null) unawaited(_syncZones(force: true)); // a new place may have zones nobody fetched yet
  }

  Future<void> _renameSpot(MapSpot s) async {
    final to = await showTextCard(context, title: 'Name this place', initial: s.name ?? '', maxLength: 80);
    if (to == null || to.trim().isEmpty || !mounted || _spot != s) return;
    setState(() => _spot = s.renamed(to.trim()));
  }

  Future<void> _remindAt(MapSpot s) async {
    final saved = await showReminderSheet(
      context,
      place: ReminderPlace(s.name ?? 'Pinned place', s.at.latitude, s.at.longitude),
    );
    if (saved) _say('Reminder set');
  }

  // ----------------------------------------------------------------------------------------------- saved places

  void _onSaved() {
    if (!mounted) return;
    setState(() {}); // the bookmark on the open card
    if (_layers.saved || _savedMarks.isNotEmpty) unawaited(_drawSaved());
  }

  Future<void> _drawSaved() async {
    final dpr = MediaQuery.devicePixelRatioOf(context), all = _layers.saved ? SavedPlaces.instance.all.value : const <SavedPlace>[];
    final icon = all.isEmpty ? null : await MarkerIconCache.instance.disc(Icons.bookmark_rounded, AppColors.primary, dpr, d: 30);
    if (!mounted) return;
    setState(() {
      _savedMarks = {
        for (final p in all)
          Marker(
            markerId: MarkerId('saved_${p.key}'),
            position: LatLng(p.lat, p.lng),
            icon: icon!,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 280,
            consumeTapEvents: true,
            onTap: () => _openSpot(p.spot, zoom: math.max(_camZoom, 14)),
          ),
      };
    });
  }

  Future<void> _toggleSaved(MapSpot s) async {
    unawaited(HapticFeedback.lightImpact());
    final saved = SavedPlaces.instance, had = saved.all.value.where((p) => p.key == s.key).firstOrNull;
    await (had == null ? saved.save(SavedPlace.of(s, kind: _info?.guide?.category)) : saved.drop(s.key));
    if (!mounted) return;
    AppFeedback.show(
      context,
      had == null ? 'Saved' : 'No longer saved',
      kind: FeedbackKind.success,
      haptic: false,
      action: SnackBarAction(
        label: had == null ? 'See all' : 'Undo',
        onPressed: () => unawaited(had == null ? _listSaved() : saved.save(had)),
      ),
    );
  }

  /// The saved places as a list: one opens on the map, or all of them stand there.
  Future<void> _listSaved() async {
    final got = await showQuickCard<Object>(context, padded: false, builder: (_) => SavedList(here: _currentPosition));
    if (!mounted || got == null) return;
    if (got is SavedPlace) return _openSpot(got.spot);
    _show(ViewMode.overview);
    _setLayers(_layers.copyWith(saved: true));
    _fit([for (final p in SavedPlaces.instance.all.value) LatLng(p.lat, p.lng)], zoom: 14);
  }

  // ----------------------------------------------------------------------------------------------- what the card says

  /// From when to when a visit still goes into today, while the trip is on.
  String? _fitsToday(MapSpot s) {
    final items = _trip?.plan.items, now = DateTime.now(), minutes = _info?.minutes ?? (s.kind == NearKind.sight ? 60 : null);
    if (items == null || minutes == null || _info?.shut != null) return null;
    final ways = [?_way.walk?.seconds, ?_way.drive?.seconds];
    final days = [for (final i in items) ...[?tripDay(i.start), ?tripDay(i.end)]]..sort();
    if (ways.isEmpty || days.isEmpty || now.isBefore(days.first) || daysBetween(now, days.last) < 0) return null;
    final way = (ways.reduce(math.min) / 60).ceil();
    if (way > 90) return null;
    final room = roomToday(items, now, minutes: minutes, wayMin: way, opens: _info?.opens ?? s.near?.opens, closes: _info?.closes ?? s.near?.closes);
    return room == null ? null : '${clockText(wireTime(room.from))} to ${clockText(wireTime(room.to))}';
  }

  static final _stays = RegExp(r'hotel|lodg|resort|hostel|guest ?house|\binn\b|motel|homestay|bed (?:&|and) breakfast|cottage', caseSensitive: false);

  /// The nights to look for a room in this place to stay; null for any other place.
  ({DateTime from, DateTime to})? _nights(MapSpot s) =>
      s.person || !(s.kind == NearKind.hotel || _info?.guide?.category == 'accommodation' || _stays.hasMatch(_info?.type ?? ''))
      ? null
      : nightsFor(_trip?.plan.items ?? const [], s.city, DateTime.now());

  static String _nightsText(({DateTime from, DateTime to}) n) {
    final a = n.from, b = n.to, to = dayText(b).split(' ').skip(1).join(' ');
    return '${a.month == b.month ? a.day : dayText(a).split(' ').skip(1).join(' ')} to $to';
  }

  // ----------------------------------------------------------------------------------------------- search

  void _openSearch() => _show(ViewMode.overview, search: true);

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final text = value.trim();
      if (!mounted) return;
      if (text.isEmpty) {
        return setState(() {
          _searchSuggestions = [];
          _isSearching = false;
        });
      }
      setState(() => _isSearching = true);
      try {
        final near = _camTarget ?? _currentPosition;
        final results = await _places.autocomplete(
          text,
          sessionToken: _placesSession,
          biasLat: near?.latitude,
          biasLng: near?.longitude,
        );
        if (!mounted || _searchController.text.trim() != text) return; // a newer query is on its way
        setState(() {
          _searchSuggestions = results;
          _isSearching = false;
        });
      } catch (e) {
        debugPrint('[map] search: $e');
        if (mounted) setState(() => _isSearching = false);
      }
    });
  }

  Future<void> _pickSuggestion(PlaceSuggestion s) {
    final session = _placesSession;
    _placesSession = const Uuid().v4(); // a session ends with a details call
    return _openPlace(s.placeId, name: s.primaryText, session: session);
  }

  // ----------------------------------------------------------------------------------------------- near here

  /// Another screen asked for a kind of place on the map ("On the map" under Home's breakfast list).
  void _onNearAsked() {
    final kind = NearOnMap.asked.value;
    if (kind == null || !mounted || _isLoading) return;
    NearOnMap.asked.value = null;
    // The tab is still sliding in: a camera move on a map that is not laid out yet is lost.
    Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (mounted) unawaited(_findNear(kind));
    });
  }

  void _dropNear(NearKind kind) {
    setState(() {
      _near.remove(kind);
      if (_latest == kind) _latest = null;
    });
    if (_viewMode == ViewMode.spot && _spot?.kind == kind) _show(ViewMode.overview);
    unawaited(_drawNear());
  }

  /// Around the traveller when they are on the visible map, else around its middle: another town can be explored too.
  Future<({LatLng at, bool here})?> _lookFrom() async {
    LatLngBounds? seen;
    try {
      seen = await _mapController?.getVisibleRegion();
    } catch (_) {}
    final me = _currentPosition, middle = _camTarget;
    if (middle != null && me != null && seen != null && !seen.contains(me)) return (at: middle, here: false);
    final p = await AppLocation.here();
    if (p != null) return (at: LatLng(p.lat, p.lon), here: true);
    return middle == null ? null : (at: middle, here: false);
  }

  /// The nearest one opens at once, unless they only join what the map shows ([open] false).
  Future<void> _findNear(NearKind kind, {bool open = true}) async {
    setState(() => _near[kind] = null);
    final from = await _lookFrom();
    if (!mounted || !_near.containsKey(kind)) return;
    if (from == null) {
      _dropNear(kind);
      return _say('Turn on Location to see what is near you', bad: true);
    }
    try {
      final got = await NearApi.instance.find(kind, from.at.latitude, from.at.longitude, limit: 20);
      if (!mounted || !_near.containsKey(kind)) return;
      if (got.places.isEmpty) {
        _dropNear(kind);
        return _say('${kind.label}: nothing found around here', bad: true);
      }
      final found = from.here
          ? got
          : NearFound([for (final p in got.places) p.withoutWay()], got.source, credit: got.credit, flow: got.flow);
      setState(() => _near[kind] = found);
      unawaited(_drawNear());
      unawaited(MapMemory.use(kind));
      final around = [if (from.here) from.at, for (final p in found.places.take(5)) LatLng(p.lat, p.lng)];
      if (open) return _openSpot(MapSpot.near(found.places.first, kind), around: around);
      setState(() => _latest = kind);
      _fit(around);
    } on NearException catch (e) {
      if (!mounted) return;
      _dropNear(kind);
      _say(e.message, bad: true);
    }
  }

  int _nearGen = 0;

  Future<void> _drawNear() async {
    final gen = ++_nearGen;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final out = <Marker>{};
    for (final MapEntry(key: kind, value: found) in {..._near}.entries) {
      if (found == null) continue;
      final icon = await MarkerIconCache.instance.disc(kind.icon, kind.color, dpr);
      for (final (i, p) in found.places.indexed) {
        out.add(
          Marker(
            markerId: MarkerId('near_${kind.name}_$i'),
            position: LatLng(p.lat, p.lng),
            icon: icon,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 300,
            onTap: () => _openSpot(MapSpot.near(p, kind)),
          ),
        );
      }
    }
    if (mounted && gen == _nearGen) setState(() => _nearMarkers = out);
  }

  /// The places behind a chip as a list, nearest first; a tap opens one on the map.
  Future<void> _listNear(NearKind kind) async {
    final found = _near[kind];
    if (found == null) return;
    final p = await showQuickCard<NearPlace>(
      context,
      padded: false,
      builder: (_) => _NearPlaces(kind: kind, found: found),
    );
    if (p != null && mounted) _openSpot(MapSpot.near(p, kind));
  }

  // ----------------------------------------------------------------------------------------------- show on map

  void _openLayers() {
    _latest = null;
    _show(ViewMode.layers);
    unawaited(
      MapMemory.used().then((k) {
        if (mounted) setState(() => _used = k);
      }),
    );
    unawaited(_loadPeople());
  }

  /// What was chosen for the trip that is on (or comes next).
  Future<void> _recall() async {
    final trip = _trip?.tripOn(dayMeant(DateTime.now()))?.id ?? '';
    if (trip == _layersOf) return;
    _layersOf = trip;
    final kept = await MapMemory.of(trip);
    if (mounted && trip == _layersOf) _drawLayers(kept);
  }

  void _setLayers(MapLayers l) {
    unawaited(MapMemory.keep(_layersOf ?? '', l));
    _drawLayers(l);
  }

  void _drawLayers(MapLayers l) {
    final was = _layers;
    setState(() => _layers = l);
    if (was.stops != l.stops || was.done != l.done) _drawPins();
    if (was.done != l.done) _drawWays();
    if (was.saved != l.saved) unawaited(_drawSaved());
    if (was.people != l.people) unawaited(l.people && _people == null ? _loadPeople() : _drawPeople());
  }

  void _clearLayers() {
    setState(() {
      _near.clear();
      _latest = null;
      _zoneTime = null;
    });
    unawaited(_drawNear());
    _setLayers(const MapLayers());
    _onZonesV2();
  }

  MapCounts get _counts => (
    stops: _tripStops.length,
    roads: _ways.length,
    done: _tripStops.where((s) => s.behind).length,
    saved: SavedPlaces.instance.all.value.length,
    zones: {for (final p in _zonePolygons) p.polygonId.value.split('_').first}.length + _geofenceCircles.length,
    notes: _pastMarks.length,
    people: _people?.length,
  );

  /// Who shares their location now, for their number and, when they are shown, their places.
  Future<void> _loadPeople() async {
    if (_askingPeople) return;
    setState(() => _askingPeople = true);
    final got = await peopleSharing();
    if (!mounted) return;
    setState(() {
      _askingPeople = false;
      _people = got ?? _people;
    });
    await _drawPeople();
  }

  Future<void> _drawPeople() async {
    final dpr = MediaQuery.devicePixelRatioOf(context), now = DateTime.now();
    final marks = {
      if (_layers.people)
        for (final p in _people ?? const <PersonOnMap>[])
          Marker(
            markerId: MarkerId('person_${p.id}'),
            position: LatLng(p.lat, p.lng),
            icon: await MarkerIconCache.instance.initials(p.name, p.color, dpr),
            anchor: const Offset(0.5, 0.5),
            alpha: p.old(now) ? 0.55 : 1,
            zIndexInt: 550,
            consumeTapEvents: true,
            onTap: () => unawaited(_openPerson(p)),
          ),
    };
    if (mounted) setState(() => _peopleMarks = _layers.people ? marks : {});
  }

  Future<void> _togglePeople() async {
    if (_layers.people) return _setLayers(_layers.copyWith(people: false));
    if (_people == null) await _loadPeople();
    if (!mounted) return;
    final all = _people;
    if (all == null) return _say('Your groups could not be reached', bad: true);
    if (all.isEmpty) return _say('Nobody in your groups shares their location now', bad: true);
    _setLayers(_layers.copyWith(people: true));
    _fit([?_currentPosition, for (final p in all) LatLng(p.lat, p.lng)], zoom: 15);
  }

  Future<void> _openPerson(PersonOnMap p) async {
    final me = _currentPosition, at = LatLng(p.lat, p.lng);
    final what = await showPerson(
      context,
      p,
      metres: me == null ? null : distanceM(me.latitude, me.longitude, p.lat, p.lng),
    );
    if (!mounted) return;
    switch (what) {
      case PersonDo.way:
        _openSpot(MapSpot(at: at, name: p.name, person: true), forWay: true);
      case PersonDo.group:
        unawaited(context.push(Routes.groupMap(p.groupId)));
      case null:
    }
  }

  // ----------------------------------------------------------------------------------------------- zones

  void _startGeofenceAutoRefresh() {
    _geofenceRefreshTimer?.cancel();
    _geofenceRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || _searchOpen) return;
      _refreshTick++;
      unawaited(_reloadZones()); // drops zones that expired (cheap, local)
      _onZonesV2(); // levels follow the clock (a zone that turns red at 6 pm)
      if (_layers.people) unawaited(_loadPeople());
      if (_refreshTick % 10 == 0) unawaited(_syncZones()); // network at most every 10 min
    });
  }

  /// Zones near the traveller and near upcoming destinations -> DB (the DB listener redraws).
  Future<void> _syncZones({bool spinner = false, bool force = false}) async {
    if (spinner && mounted) setState(() => _isLoadingGeofences = true);
    try {
      await GeofenceRepository.instance.syncAround(
        fix: _fix ?? LocationService.instance.lastFix.value,
        itinerary: _itinerary,
        force: force,
      );
    } finally {
      if (spinner && mounted) setState(() => _isLoadingGeofences = false);
    }
  }

  /// Redraw from the cache. One row shape everywhere (DB: latitude/longitude).
  Future<void> _reloadZones() async {
    final rows = await _dbService.getAllGeofences(); // only zones still in force
    if (!mounted) return;
    setState(() {
      _activeGeofences = rows;
      _geofenceCircles = _buildCircles(rows);
    });
    final open = _alert;
    if (open != null && _viewMode == ViewMode.zone && !rows.any((r) => '${r['id']}' == '${open['id']}')) {
      _show(ViewMode.overview); // the alert was removed or expired while its card was open
      _say('This alert is no longer active');
    }
  }

  /// The map was moved somewhere new: fetch zones around the new centre (throttled, 5 km).
  void _onCameraIdle() {
    final target = _camTarget;
    if (target == null || _isLoading) return;
    _viewportDebounce?.cancel();
    _viewportDebounce = Timer(const Duration(milliseconds: 900), () async {
      final last = _lastViewportSync;
      if (last != null && distanceM(last.latitude, last.longitude, target.latitude, target.longitude) < 5000) return;
      _lastViewportSync = target;
      unawaited(ZonesV2Store.instance.syncAround([(target.latitude, target.longitude)]));
      final fetched = await ZoneSync.syncAround(
        lat: target.latitude,
        lon: target.longitude,
        markKey: 'viewport',
        force: true,
      );
      if (fetched && mounted) await _reloadZones();
    });
  }

  /// SSEManager has already saved the zone; the DB listener redraws. Here: only the notices.
  void _setupSSEListeners(WidgetRef ref) {
    ref.listen(geofenceStreamProvider, (previous, next) {
      next.whenData((g) {
        if (mounted && _activity.value) _say('New danger zone: ${g['title'] ?? 'nearby'}', bad: true);
      });
    });
    ref.listen(authorityAlertStreamProvider, (previous, next) {
      next.whenData((a) {
        if (a['event'] == 'deleted' || !mounted || !_activity.value) return;
        _say('Authority alert: ${a['title'] ?? ''}', bad: true);
      });
    });
    // Internet back, server back, or live stream reopened: all coalesced.
    ref.listen(resyncProvider, (previous, next) {
      if (next.hasValue && mounted) {
        unawaited(_syncZones(force: true));
        unawaited(_syncItinerary().then((c) => c ? _buildMapObjects() : Future.value()));
      }
    });
  }

  LatLng? _zoneCenter(Map<String, dynamic> g) =>
      _pointOf({'latitude': g['latitude'] ?? g['lat'], 'longitude': g['longitude'] ?? g['lng']});

  /// Zones v2 changed, or the time shown did: draw their shapes again, and drop the circles the server
  /// also sends for them (older app versions draw those).
  void _onZonesV2() {
    if (!mounted) return;
    final store = ZonesV2Store.instance;
    final now = DateTime.now();
    if (_zoneTime?.isBefore(now) ?? false) _zoneTime = null; // chosen long ago: that hour has passed
    final at = _zoneTime ?? now;
    final out = <Polygon>{};
    for (final z in store.zones) {
      final until = z.validUntil;
      if (z.past || (until != null && until.isBefore(now))) continue;
      final level = z.levelAt(at);
      final color = zoneColor(level);
      for (final (i, p) in z.polygons.indexed) {
        if (p.isEmpty || p.first.length < 3) continue;
        out.add(
          Polygon(
            polygonId: PolygonId('z${z.id}_$i'),
            points: p.first,
            holes: [
              for (final h in p.skip(1))
                if (h.length >= 3) h,
            ],
            fillColor: color.withValues(alpha: level == null ? 0.05 : (z.checking ? 0.12 : 0.22)),
            strokeColor: color.withValues(alpha: level == null ? 0.45 : 0.9),
            strokeWidth: level == null || z.checking ? 1 : 2,
            zIndex: (level?.index ?? -1) + 2,
            consumeTapEvents: true,
            onTap: () => showZoneSheet(context, z, at: _zoneTime),
          ),
        );
      }
    }
    setState(() {
      _zonePolygons = out;
      _hasTimedZones = store.zones.any((z) => z.timed);
      _geofenceCircles = _buildCircles(_activeGeofences);
    });
    unawaited(_markPast([
      for (final z in store.zones)
        if (z.past && (z.validUntil?.isAfter(now) ?? true)) z,
    ]));
  }

  Future<void> _markPast(List<ZoneV2> past) async {
    if (past.isEmpty && _pastMarks.isEmpty) return;
    final seen = ZonesV2Store.instance.revision.value;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final marks = <Marker>{
      for (final z in past)
        Marker(
          markerId: MarkerId('past_${z.id}'),
          position: z.center,
          icon: await MarkerIconCache.instance.disc(cardIcon(z.icon), pastColor, dpr, d: 26),
          anchor: const Offset(0.5, 0.5),
          consumeTapEvents: true,
          onTap: () => showZoneSheet(context, z),
        ),
    };
    if (mounted && seen == ZonesV2Store.instance.revision.value) setState(() => _pastMarks = marks);
  }

  Set<Circle> _buildCircles(List<Map<String, dynamic>> rows) {
    final out = <Circle>{};
    final v2 = {for (final z in ZonesV2Store.instance.zones) z.id + legacyZoneIdOffset};
    for (final g in rows) {
      if (v2.contains(int.tryParse('${g['id']}'))) continue; // drawn as its real shape
      if (g['category'] case 'past' || 'note') continue; // good to know: no area
      final center = _zoneCenter(g);
      final radius = (g['radius'] as num?)?.toDouble();
      if (center == null || radius == null || radius <= 0) continue;
      final color = alertColor(alertLevelOfRisk(g['risk_level']));
      out.add(
        Circle(
          circleId: CircleId('zone_${g['id']}'),
          center: center,
          radius: radius,
          fillColor: color.withValues(alpha: 0.2),
          strokeColor: color,
          strokeWidth: 2,
          consumeTapEvents: true,
          onTap: () => _openAlert(g),
        ),
      );
    }
    return out;
  }

  /// Metres from the traveller to the zone's edge (negative = inside); null without a position.
  double? _distanceToZone(Map<String, dynamic> g) {
    final c = _zoneCenter(g), me = _currentPosition;
    if (c == null || me == null) return null;
    return distanceM(me.latitude, me.longitude, c.latitude, c.longitude) - ((g['radius'] as num?)?.toDouble() ?? 0);
  }

  void _openAlert(Map<String, dynamic> alert) {
    _show(ViewMode.zone, alert: alert);
    final c = _zoneCenter(alert);
    final m = (alert['radius'] as num?)?.toDouble() ?? 100;
    if (c != null) {
      _fitUnderCard(
        [c],
        zoom: m <= 150
            ? 16
            : m <= 500
            ? 15
            : m <= 1500
            ? 14
            : 13,
      );
    }
  }

  // ----------------------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _setupSSEListeners(ref);
    final top = _headerBottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      // expand: every layer is positioned, so the stack must take the screen itself (a 0x0 stack draws nothing).
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (!_isLoading) _map(),
          IgnorePointer(
            ignoring: _drawn,
            child: AnimatedSwitcher(
              duration: AppMotion.long,
              child: _drawn ? const SizedBox.shrink() : const MapLoading(),
            ),
          ),

          // The open map between its buttons: what the tour lights to show how a place is added.
          if (!_isLoading)
            Positioned(
              top: top + 40,
              bottom: _foot + 90,
              left: AppSpacing.lg,
              right: 84,
              child: IgnorePointer(
                child: TourSpot(Spots.mapPage, ready: _drawn, show: _holdForTour, child: const SizedBox.expand()),
              ),
            ),

          // While searching the map steps back.
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: AppMotion.medium,
                opacity: _searchOpen && (_searchController.text.isNotEmpty || _searchSuggestions.isNotEmpty) ? 0.4 : 0,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),

          // Top bar, positioned so the tour highlights the bar, not the screen.
          Positioned(top: 0, left: 0, right: 0, child: _unlessSearching(_topBar())),
          if (_searchOpen) ...[
            const Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: TopScrim())),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: MapSearchBar(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    searching: _isSearching,
                    suggestions: _searchSuggestions,
                    onPick: _pickSuggestion,
                    saved: SavedPlaces.instance.all.value,
                    onSaved: (p) => _openSpot(p.spot),
                    onAllSaved: _listSaved,
                    onCancel: _closeCard,
                  ),
                ),
              ),
            ),
          ],

          if (!_isLoading) ...[
            Positioned(top: top, right: AppSpacing.lg, child: _unlessSearching(_buttons())),
            Positioned(
              bottom: _foot + 28,
              left: AppSpacing.lg,
              child: _unlessSearching(
                Material(
                  color: AppColors.surface,
                  shape: CircleBorder(side: BorderSide(color: AppColors.warning, width: 2)),
                  elevation: 2,
                  // Taken off the map, one tap brings the zones back.
                  child: IconButton(
                    tooltip: _layers.zones ? 'What the colours mean' : 'Show risk zones again',
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      _layers.zones ? unawaited(showZoneLegend(context)) : _setLayers(_layers.copyWith(zones: true));
                    },
                    icon: Icon(_layers.zones ? Iconsax.warning_2 : Iconsax.eye_slash, color: AppColors.warning, size: 20),
                  ),
                ),
              ),
            ),
            if (_days case final days when days.length > 1 && _dayStops == null)
              Positioned(
                bottom: _foot + 28 + 6,
                left: AppSpacing.lg + 48 + AppSpacing.sm,
                right: AppSpacing.lg,
                child: AnimatedSlide(
                  duration: AppMotion.medium,
                  curve: AppMotion.standard,
                  offset: Offset(0, _viewMode == ViewMode.overview ? 0 : 0.6),
                  child: AnimatedOpacity(
                    duration: AppMotion.medium,
                    opacity: _viewMode == ViewMode.overview && !_searchOpen ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: _viewMode != ViewMode.overview || _searchOpen,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: MapDays(days: days, picked: _day, onPick: _pickDay),
                      ),
                    ),
                  ),
                ),
              ),
            // Small notes under the bar: the map stays usable below them.
            Positioned(top: top, left: AppSpacing.lg, right: 80, child: _unlessSearching(_notes())),
            _cards(),
          ],
        ],
      ),
    );
  }

  Widget _unlessSearching(Widget child) => AnimatedOpacity(
    duration: AppMotion.medium,
    opacity: _searchOpen ? 0 : 1,
    child: IgnorePointer(ignoring: _searchOpen, child: child),
  );

  /// Where a finger went down on the map while the journey is open.
  Offset? _down;

  Widget _map() => Listener(
    onPointerDown: (e) => _down = e.position,
    onPointerMove: (e) {
      _handled = DateTime.now();
      final from = _down;
      if (from == null || (e.position - from).distance < 24) return;
      _down = null;
      _alongside = false;
      _makeRoom();
    },
    child: _googleMap(),
  );

  Widget _googleMap() => GoogleMap(
    style: _mapStyle,
    onMapCreated: (controller) {
      _mapController = controller;
      _fitShownRoute();
      // Its first tiles are drawn a moment after it is there.
      Future.delayed(AppMotion.medium, () {
        if (mounted) setState(() => _drawn = true);
      });
    },
    initialCameraPosition: CameraPosition(target: _currentPosition ?? const LatLng(28.6139, 77.2090), zoom: 14),
    markers: {
      if (_layers.notes) ..._pastMarks,
      if (_dayStops == null) ...[if (_layers.roads) ..._journeys, ..._otherDays],
      ..._pins.markers,
      ..._savedMarks,
      ..._nearMarkers,
      ..._peopleMarks,
      ?_spotMarker,
      ..._shownRouteMarkers(),
      if (_showOwnDot) _ownMarker(),
    },
    polylines: {if (_dayStops == null && _layers.roads) ..._polylines, ..._wayLines, ..._shownRouteLines(), ..._liveLines},
    circles: {if (_layers.zones) ..._geofenceCircles, if (_showOwnDot) _ownAccuracyCircle()},
    polygons: _layers.zones ? _zonePolygons : const {},
    mapType: _layers.look.type,
    trafficEnabled: _layers.traffic,
    myLocationEnabled: _canShowLocation && _activity.value && !_showOwnDot,
    myLocationButtonEnabled: false,
    zoomControlsEnabled: false,
    compassEnabled: false,
    mapToolbarEnabled: false,
    onTap: (_) {
      if (_viewMode != ViewMode.way) _show(ViewMode.overview); // the way ends with its own button
    },
    onLongPress: (at) => unawaited(_holdMap(at)),
    // A name printed on the map takes the tap for itself (onTap stays silent): without this an open card stayed, and
    // the place could not be opened.
    onPointOfInterestTap: (id) => unawaited(_openMapPlace(id.value)),
    onCameraMove: (p) {
      _cam = p;
      _camTarget = p.target;
      _camZoom = p.zoom;
      _pins.look(p);
    },
    onCameraIdle: () {
      if (_cam case final at?) _pins.look(at, still: true);
      if (_ways.isNotEmpty && (_camZoom - _drawnFor).abs() >= 0.8) _drawWays();
      _onCameraIdle();
    },
    padding: _mapPadding,
  );

  Widget _buttons() {
    Widget button(String tag, String tip, IconData icon, VoidCallback onTap) => FloatingActionButton(
      mini: true,
      heroTag: tag,
      tooltip: tip,
      onPressed: onTap,
      child: Icon(icon, color: AppColors.primary),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TourSpot(Spots.near, ready: _drawn, child: button('near', 'Show on map', Iconsax.category, _openLayers)),
        const SizedBox(height: AppSpacing.md),
        button('location', 'My location', Icons.my_location, _centerOnMe),
        const SizedBox(height: AppSpacing.md),
        button('fit', 'Show everything', Iconsax.maximize_4, _fitEverything),
      ],
    );
  }

  Widget _notes() {
    final loading = _loadingLayers || _isLoadingGeofences;
    Widget gap(Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (LiveWay.instance.state case final s? when _viewMode != ViewMode.way)
          gap(WayChip(name: LiveWay.instance.spot?.name ?? 'the place', state: s, onTap: _openLive, onEnd: LiveWay.instance.end)),
        if (ShownRoute.current.value case final r?)
          gap(ShownRouteChip(route: r, onClose: () => ShownRoute.current.value = null)),
        if (_near.isNotEmpty || _layers.saved && _savedMarks.isNotEmpty)
          gap(
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final MapEntry(key: kind, value: found) in _near.entries)
                  NearChip(
                    kind: kind,
                    loading: found == null,
                    count: found?.places.length,
                    onTap: () => unawaited(_listNear(kind)),
                    onClose: () => _dropNear(kind),
                  ),
                if (_layers.saved && _savedMarks.isNotEmpty)
                  NearChip.of(
                    icon: Icons.bookmark_rounded,
                    color: AppColors.primary,
                    label: 'Saved',
                    count: SavedPlaces.instance.all.value.length,
                    onTap: () => unawaited(_listSaved()),
                    onClose: () => _setLayers(_layers.copyWith(saved: false)),
                  ),
              ],
            ),
          ),
        IgnorePointer(
          child: AnimatedSwitcher(
            duration: AppMotion.medium,
            child: loading ? gap(const LayersLoadingPill()) : const SizedBox.shrink(),
          ),
        ),
        LocationAccuracyPill(onGetExact: _centerOnMe, again: _askedWhere),
        if (_hasTimedZones && _layers.zones)
          TourSpot(
            Spots.mapTime,
            child: ZoneTimeButton(
              selected: _zoneTime,
              onSelected: (t) {
                _zoneTime = t;
                _onZonesV2();
              },
            ),
          ),
      ],
    );
  }

  /// The line under "Your journey": what comes next and when, or how to begin.
  String get _barLine {
    final me = MeStore.instance.on ? MeStore.instance.state.value : null;
    if (me != null && me.phase.underway && me.sure >= 0.6) {
      if (MeWords.of(me) case final w?) return w.title.startsWith('To ') ? 'On the way to ${w.title.substring(3)}' : w.title;
    }
    final plan = _trip?.plan;
    final now = DateTime.now();
    final next = plan == null ? null : nextItem(plan.items, now, after: itemOnNow(plan.items, now));
    final day = next == null ? null : dayAhead(next, now);
    if (next != null && day != null) {
      if (!hasClock(next.start)) return '${_dayWord(day)}: ${next.label}';
      final at = tripTime(next.start)!, clock = clockText(next.start);
      if (day == DateUtils.dateOnly(now)) return '$clock: ${next.label}';
      // The train at two is tonight's, whatever the calendar says.
      if (at.hour < 5 && at.difference(now) < const Duration(hours: 18)) return 'Tonight $clock: ${next.label}';
      return '${_dayWord(day)}: ${next.label}';
    }
    final n = _itinerary.length;
    return n == 0 ? 'Hold the map to add a place' : '$n place${n == 1 ? '' : 's'}, tap to see them';
  }

  /// The journey bar: the app's floating top bar, with what comes next, the network chip and a small "Add" pill.
  Widget _topBar() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final open = _viewMode == ViewMode.journey;
    return SaarthiTopBar(
      title: 'Your journey',
      fitTitle: false,
      compactStatus: true,
      leading: Padding(
        padding: const EdgeInsetsDirectional.only(start: 4),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(Iconsax.map, color: scheme.primary, size: 18),
        ),
      ),
      titleWidget: ValueListenableBuilder(
        valueListenable: MeStore.instance.state,
        builder: (context, _, child) => Semantics(button: true, label: 'Your journey. $_barLine', excludeSemantics: true, child: child),
        child: TourSpot(
          Spots.journey,
          ready: _drawn && _itinerary.isNotEmpty,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              open ? _show(ViewMode.overview) : _openJourney();
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'Your journey',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 2),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: AppMotion.medium,
                      child: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
                ValueListenableBuilder(
                  valueListenable: MeStore.instance.state,
                  builder: (context, _, _) => Text(
                    _barLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: BarPill(icon: Iconsax.add, label: 'Add', onTap: _openSearch, semanticLabel: 'Add a place'),
        ),
      ],
    );
  }

  /// When a stop is, in words: from its item on the plan, else from its own days.
  String _whenOf(Map<String, dynamic> stop) {
    final it = _itemOf('${stop['id']}');
    final start = it?.start ?? stop['date_range_start'] as String?;
    final end = it?.end ?? stop['date_range_end'] as String?;
    final from = tripDay(start), to = tripDay(end);
    final day = from ?? to;
    if (day == null) return 'No day yet';
    if (it == null || it.kind == ItemKind.stay) {
      return to == null || to == day ? _dayWord(day) : '${dayText(day)} to ${dayText(to)}';
    }
    if (it.kind == ItemKind.travel) {
      final at = end ?? start;
      final clock = hasClock(at) ? ', ${clockText(at)}' : '';
      return '${end == null ? '' : 'Arrive '}${_dayWord(tripDay(at) ?? day)}$clock';
    }
    if (!hasClock(start)) return _dayWord(day);
    final until = from == to && hasClock(end) ? ' to ${clockText(end)}' : '';
    return '${_dayWord(day)}, ${clockText(start)}$until';
  }

  static String _dayWord(DateTime d) => switch (daysBetween(dayMeant(DateTime.now()), d)) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => dayText(d),
  };

  /// What the card of stop number [i] says about the trip.
  StopPart _partOf(int i) {
    final stop = _itinerary[i], it = _itemOf(_stopId);
    return StopPart(
      number: i + 1,
      when: _whenOf(stop),
      phase: stop['date_range_start'] == null ? TripPhase.undated : tripPhaseOf(stop['date_range_start'], stop['date_range_end']),
      item: it,
      hint: it == null ? null : _trip?.forItem(it.id).firstOrNull,
      score: (stop['safety_score'] as num?)?.round(),
      scoreWord: stop['safety_category'] as String?,
      aqi: (stop['current_aqi'] as num?)?.round(),
      degrees: (stop['current_temperature'] as num?)?.toDouble(),
      onMark: it != null && canMark(it, DateTime.now()) ? (m) => unawaited(TripMarks.instance.set(context, it, m)) : null,
      onItem: it == null ? null : () => unawaited(_itemCard(it)),
      onEdit: () => unawaited(_editItem(it)),
      onRemove: () => unawaited(_removeStop(it)),
      onRefresh: _refreshingScores ? null : _refreshSafetyScores,
    );
  }

  /// What is open, over the map. Each slides in from below and out again.
  Widget _cards() => AnimatedSwitcher(
    duration: AppMotion.medium,
    reverseDuration: AppMotion.short,
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    layoutBuilder: (now, before) => Stack(fit: StackFit.expand, children: [...before, ?now]),
    transitionBuilder: (child, a) => AnimatedBuilder(
      animation: a,
      // On its way out it takes no more taps.
      builder: (_, child) => IgnorePointer(ignoring: a.status == AnimationStatus.reverse, child: child),
      child: FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.16), end: Offset.zero).animate(a),
          child: child,
        ),
      ),
    ),
    child: KeyedSubtree(key: ValueKey(_openGen), child: _open()),
  );

  Widget _open() {
    Widget card(Widget child) => Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.paddingOf(context).bottom,
        ),
        child: ConstrainedBox(key: _cardKey, constraints: const BoxConstraints(maxWidth: 560), child: child),
      ),
    );

    switch (_viewMode) {
      case ViewMode.overview:
        return const SizedBox.shrink();
      case ViewMode.journey:
        return JourneySheet(
          view: _trip,
          numbers: _numbers,
          controller: _sheet,
          maxSize: 1 - _headerBottom / MediaQuery.sizeOf(context).height,
          problem: _tripProblem,
          onRetry: () => unawaited(_loadTrip()),
          cleared: _cleared,
          onBringBack: () async {
            final c = _cleared;
            if (c != null) await TripChanges.instance.bringBack(context, c);
          },
          onOpen: (it) => unawaited(_openItem(it)),
          onMark: (it, m) => unawaited(TripMarks.instance.set(context, it, m)),
          onFace: _onFace,
          onDay: (day) => _pickDay(day != null && _days.contains(day) ? day : null),
          kmOf: _kmOf,
          onHeight: _onSheetHeight,
          onAdd: _openSearch,
          onImport: () => unawaited(context.push(Routes.tripImport)),
          onPage: (part) {
            askedTripPart.value = part;
            context.go(Routes.trip);
          },
          onClear: () async {
            await TripChanges.instance.clear(context);
          },
          onClose: () => _show(ViewMode.overview),
        );
      case ViewMode.layers:
        final nearest = _near[_latest]?.places.firstOrNull, kind = _latest, tonight = _hasTimedZones ? zonesTonight(DateTime.now()) : null;
        return ShowSheet(
          layers: _layers,
          counts: _counts,
          near: {..._near},
          used: _used,
          controller: _sheet,
          maxSize: 1 - _headerBottom / MediaQuery.sizeOf(context).height,
          onLayers: _setLayers,
          onKind: (k) => _near.containsKey(k) ? _dropNear(k) : unawaited(_findNear(k, open: false)),
          latest: kind == null || nearest == null ? null : (kind, nearest),
          onLatest: kind == null || nearest == null ? null : () => _openSpot(MapSpot.near(nearest, kind)),
          onPeople: _askingPeople ? null : () => unawaited(_togglePeople()),
          tonight: tonight,
          isTonight: tonight != null && _zoneTime == tonight,
          onTonight: (on) {
            _zoneTime = on ? tonight : null;
            _onZonesV2();
          },
          onSearch: (words) {
            _openSearch();
            _searchController.text = words;
            _onSearchChanged(words);
          },
          onClear: _clearLayers,
          onClose: () => _show(ViewMode.overview),
        );
      case ViewMode.way:
        final live = LiveWay.instance, s = live.spot, now = live.state;
        if (s == null || now == null) return const SizedBox.shrink();
        final it = _onTrip(s), ahead = live.ahead;
        return card(
          WayBar(
            name: s.name ?? 'the place',
            state: now,
            ahead: ahead,
            paused: live.paused,
            finding: live.finding,
            onEnd: live.end,
            onMaps: () => unawaited(openGoogleMaps(s.at, googleId: s.googleId, mode: now.way.mode)),
            onNew: () => unawaited(_newWay()),
            onResume: live.resume,
            onZone: ahead == null ? null : () => showZoneSheet(context, ahead.zone),
            onPlace: () {
              live.end();
              _openSpot(s);
            },
            onDone: it == null || it.mark == TripMark.done || !canMark(it, DateTime.now())
                ? null
                : () {
                    live.end();
                    unawaited(TripMarks.instance.set(context, it, TripMark.done));
                  },
          ),
        );
      case ViewMode.zone:
        final a = _alert;
        if (a == null) return const SizedBox.shrink();
        return card(ZoneAlertCard(geofence: a, distanceMeters: _distanceToZone(a), onClose: _closeCard));
      case ViewMode.spot || ViewMode.stop:
        final s = _spot;
        if (s == null) return const SizedBox.shrink();
        final i = _viewMode == ViewMode.spot ? -1 : _itinerary.indexWhere((d) => '${d['id']}' == _stopId);
        if (_viewMode == ViewMode.stop && i < 0) return const SizedBox.shrink();
        final part = i < 0 ? null : _partOf(i), on = part == null ? _onTrip(s) : null;
        final stop = on == null ? null : _itinerary.where((d) => '${d['id']}' == on.id).firstOrNull;
        final zone = s.name == null ? null : zoneAt(s.at, ZonesV2Store.instance.zones);
        final risk = _riskOnWay(except: zone);
        final nights = part == null ? _nights(s) : null, guide = _info?.guide, town = _info?.cityId;
        return card(
          TourSpot(
            Spots.mapCard,
            child: PlaceCard(
              spot: s,
              info: _info,
              trip: part,
              way: _way,
              mode: _wayMode,
              onMode: _pickWayMode,
              onClose: _closeCard,
              onChoice: (c) => setState(() {
                _way = _way.taking(_wayMode, c.leg);
                _wayLines = _linesOfWay();
              }),
              onDirections: s.name == null ? null : _wayFromCard,
              onStart: _currentPosition != null && (_way.leg(_wayMode)?.onRoad ?? false) ? () => unawaited(_startWay()) : null,
              adding: _adding,
              onAdd: () => unawaited(_addSpot(s)),
              onRemind: s.name == null ? null : () => unawaited(_remindAt(s)),
              onAsk: s.name == null ? null : () => AssistantScreen.ask(context, 'Tell me about ${[?s.name, ?s.city].join(', ')}'),
              onRename: () => unawaited(_renameSpot(s)),
              saved: SavedPlaces.instance.has(s.key),
              onSave: () => unawaited(_toggleSaved(s)),
              zone: zone,
              onZone: zone == null ? null : () => showZoneSheet(context, zone, at: _zoneTime),
              onTrip: on,
              onSeeStop: stop == null ? _openJourney : () => _openStop(stop),
              risk: risk,
              onRisk: risk == null ? null : () => showZoneSheet(context, risk),
              fits: part == null && on == null ? _fitsToday(s) : null,
              rooms: nights == null ? null : _nightsText(nights),
              onRooms: nights == null
                  ? null
                  : () => unawaited(
                      launchUrl(roomsPage([?s.name, ?s.city].join(', '), nights.from, nights.to), mode: LaunchMode.externalApplication),
                    ),
              onGuide: guide == null || town == null ? null : () => unawaited(context.push(Routes.guidePlace(town, guide.id))),
              forWay: _forWay,
              back: _cardWay || _fromJourney || (_forWay && WayOnMap.canGoBack),
            ),
          ),
        );
    }
  }
}

/// Several places of the trip that stand at one point: which of them?
class _StopsHere extends StatelessWidget {
  const _StopsHere(this.stops);

  final List<({int index, int number, String name, String? when})> stops;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
        child: Text('${stops.length} stops at this place', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      ),
      Flexible(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            for (final s in stops)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                leading: StopPinIcon(s.number, side: 38),
                title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: s.when == null ? null : Text(s.when!),
                onTap: () => Navigator.pop(context, s.index),
              ),
          ],
        ),
      ),
    ],
  );
}

/// The places of one kind that stand on the map, as a list.
class _NearPlaces extends StatelessWidget {
  const _NearPlaces({required this.kind, required this.found});

  final NearKind kind;
  final NearFound found;

  @override
  Widget build(BuildContext context) {
    final line = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
          child: Row(
            children: [
              IconDisc(kind.icon, color: kind.color, size: 38),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(kind.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    NearFoot(kind: kind, found: found),
                  ],
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: found.places.length,
            separatorBuilder: (_, _) => Divider(height: 1, indent: 60, color: line),
            itemBuilder: (context, i) => NearRow(
              place: found.places[i],
              icon: kind.icon,
              color: kind.color,
              onTap: () => Navigator.pop(context, found.places[i]),
            ),
          ),
        ),
      ],
    );
  }
}
