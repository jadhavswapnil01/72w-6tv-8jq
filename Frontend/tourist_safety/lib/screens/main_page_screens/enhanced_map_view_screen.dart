// lib/screens/main_page_screens/enhanced_map_view_screen.dart
import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart' show Geocoding;
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:tourist_safety/core/location/geo.dart';
import 'package:tourist_safety/core/location/location_accuracy_pill.dart';
import 'package:tourist_safety/core/location/location_service.dart';
import 'package:tourist_safety/core/places/places_client.dart' as gp show PlacesClient, PlaceSuggestion;
import 'package:tourist_safety/features/guardian/zone_sync.dart';
import 'package:tourist_safety/features/home/home_alerts.dart' show HomeAlert, AlertLevel, alertLevelOfRisk;
import 'package:tourist_safety/features/map/geofence_repository.dart';
import 'package:tourist_safety/features/map/marker_icon_cache.dart';
import 'package:tourist_safety/features/map/zone_sheet.dart';
import 'package:tourist_safety/features/map/zones_v2.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'package:tourist_safety/main_screen.dart';
import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/shell/tab_activity.dart';
import 'package:tourist_safety/app/shell/edge_scrims.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/trip_dates.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import '../../utils/theme_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tourist_safety/providers/sse_providers.dart';
import 'package:tourist_safety/app/screen_tour.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/widgets/trip_dates_sheet.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/features/map/shown_route.dart';

// Enums
enum ViewMode { overview, editing, placeDetail, destinationDetail, geofenceDetail }

enum PlaceFilter { hotels, restaurants, attractions, hospitals }

// Models
class PlaceDetails {
  final String placeId;
  final String name;
  final String vicinity;
  final LatLng location;
  final double? rating;
  final List<String> types;
  final String? photoReference;

  PlaceDetails({
    required this.placeId,
    required this.name,
    required this.vicinity,
    required this.location,
    this.rating,
    required this.types,
    this.photoReference,
  });
}

class EnhancedMapViewScreen extends ConsumerStatefulWidget {
  const EnhancedMapViewScreen({super.key});

  @override
  ConsumerState<EnhancedMapViewScreen> createState() => _EnhancedMapViewScreenState();
}

class _EnhancedMapViewScreenState extends ConsumerState<EnhancedMapViewScreen>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin, ScreenTour<EnhancedMapViewScreen> {
  @override
  void onTourEnded() => _tour.finished();

  List<TourStep> get _tourSteps => [
        TourStep(
          _tourJourney,
          title: 'Your trip route',
          body: 'This header shows all the places in your itinerary.\n\n'
              'Tap "Your Journey" to open the full list — you can edit '
              'dates, check safety scores, or remove any stop.\n\n'
              'Tap "Add Place" to search for a new destination.',
        ),
        TourStep(
          _tourAddPlace,
          title: 'Add a destination',
          body: 'Tap "Add Place" then type any city, '
              'landmark, or attraction.\n\n'
              'Choose your visit dates and the stop gets '
              'added to your personal trip route on the '
              'map, with a safety score too.',
        ),
        TourStep(
          _tourFilter,
          title: 'Explore nearby places',
          body: 'Tap this to filter the map.\n\n'
              'Show hospitals, hotels, restaurants or '
              'tourist attractions near where you are.',
        ),
        TourStep(
          _tourGeofence,
          title: 'Danger zone circles',
          body: 'Coloured circles on the map are AI-detected risk areas.\n\n'
              'Red: critical danger\n'
              'Orange: take care\n'
              'Yellow: low risk\n\n'
              'Tap a circle to see why it was flagged and '
              'how serious it is.',
          circle: true,
        ),
      ];

  @override
  bool get wantKeepAlive => true;

  // Services
  final GlobalKey _tourAddPlace  = GlobalKey();
  final GlobalKey _tourFilter    = GlobalKey();
  final GlobalKey _tourJourney   = GlobalKey();
  final GlobalKey _tourGeofence  = GlobalKey();
  final TourRunner _tour = TourRunner();
  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();

  // Controllers
  GoogleMapController? _mapController;
  final TextEditingController _searchController = TextEditingController();
  late AnimationController _cardAnimationController;
  Timer? _debounce;
  bool _isRefreshingSafety = false;

  // State
  String? _mapStyle;
  bool _isLoading = true;
  bool _isSearching = false;
  ViewMode _viewMode = ViewMode.overview;
  LatLng? _currentPosition;
  List<Map<String, dynamic>> _itinerary = [];
  int? _selectedDestinationIndex;
  PlaceDetails? _selectedPlace;
  List<gp.PlaceSuggestion> _searchSuggestions = [];
  final Set<PlaceFilter> _activeFilters = {};
  bool _isAddingDestination = false; // Track if we're adding a destination
  bool _canShowLocation = false;
  // Geofence state (rebuilt as whole new sets, never mutated in place)
  Set<Circle> _geofenceCircles = {};
  List<Map<String, dynamic>> _activeGeofences = [];

  /// Zones v2: real shapes, coloured by their level at [_zoneTime] (null: now).
  Set<Polygon> _zonePolygons = {};
  DateTime? _zoneTime;
  bool _hasTimedZones = false;
  Timer? _geofenceRefreshTimer;
  LatLng? _camTarget;
  LatLng? _lastViewportSync;
  Timer? _viewportDebounce;
  bool _isLoadingGeofences = false;

  /// The plan and danger zones are still being read (the map itself is already showing).
  bool _loadingLayers = false;
  Map<String, dynamic>? _selectedGeofence;

  // Map Objects (rebuilt as whole new sets, never mutated in place)
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  final Map<PlaceFilter, List<PlaceDetails>> _cachedPlaces = {};

  StreamSubscription<void>? _zoneChanges; // the geofence cache changed -> redraw
  Timer? _zoneReloadDebounce;
  int _refreshTick = 0;
  int _buildGen = 0; // newest _buildMapObjects wins
  final gp.PlacesClient _places = gp.PlacesClient.shared;
  String _placesSession = const Uuid().v4();
  LocationFix? _fix;

  // Measured, not a 100 dp constant: where the header card ends.
  /// Where map controls start: just under the floating journey bar.
  double get _headerBottom =>
      MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.md;

@override
void initState() {
  super.initState();
  _cardAnimationController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  ThemeManager().addListener(_onThemeChanged);
  // The DB is the single source of truth for zones; anything that saves/deletes one redraws us.
  _zoneChanges = _dbService.geofenceChanges.listen((_) {
    _zoneReloadDebounce?.cancel();
    _zoneReloadDebounce = Timer(const Duration(milliseconds: 400), _reloadZones);
  });
  LocationService.instance.saverMode.addListener(_onSaverChanged);
  ZonesV2Store.instance.revision.addListener(_onZonesV2);
  unawaited(ZonesV2Store.instance.load());
  ShownRoute.current.addListener(_onShownRoute);

  // Kept alive behind other tabs: the location dot and the refresh run only while the map shows.
  _activity = TabActivity(tab: ShellTabs.map, current: MainShell.currentTab)..addListener(_onActivity);
  if (_activity.value) _startGeofenceAutoRefresh();
  _scheduleMapTour();
  TourService.replays.addListener(_scheduleMapTour);
    MainShell.currentTab.addListener(_onTabForTour); // ask again whenever this tab opens
  _initialize();
}

void _onSaverChanged() {
  if (mounted) setState(() {});
}

/// A way chosen in chat: drawn, and the camera fits it.
void _onShownRoute() {
  if (!mounted) return;
  setState(() {});
  _fitShownRoute();
}

void _fitShownRoute() {
  final r = ShownRoute.current.value;
  final c = _mapController;
  if (r == null || c == null || r.line.length < 2) return;
  final lats = r.line.map((p) => p.latitude), lngs = r.line.map((p) => p.longitude);
  final bounds = LatLngBounds(
    southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
    northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
  );
  // After the tab switch settles: a camera move on a map that is not laid out yet is lost.
  Future<void>.delayed(const Duration(milliseconds: 350), () {
    if (mounted) unawaited(c.animateCamera(CameraUpdate.newLatLngBounds(bounds, 64)).catchError((_) {}));
  });
}

Set<Polyline> _shownRouteLines() {
  final r = ShownRoute.current.value;
  if (r == null || r.line.length < 2) return const {};
  final color = r.clear ? AppColors.success : AppColors.warning;
  return {
    Polyline(polylineId: const PolylineId('shown_route_edge'), points: r.line, color: Colors.white, width: 9, zIndex: 3),
    Polyline(polylineId: const PolylineId('shown_route'), points: r.line, color: color, width: 6, zIndex: 4),
  };
}

Set<Marker> _shownRouteMarkers() {
  final r = ShownRoute.current.value;
  if (r == null) return const {};
  return {
    Marker(
      markerId: const MarkerId('shown_route_dest'),
      position: r.destination.at,
      icon: BitmapDescriptor.defaultMarkerWithHue(r.clear ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueOrange),
      infoWindow: InfoWindow(title: r.destination.name),
      zIndexInt: 5,
    ),
  };
}

  @override
  void dispose() {
    TourService.replays.removeListener(_scheduleMapTour);
    MainShell.currentTab.removeListener(_onTabForTour);
    ThemeManager().removeListener(_onThemeChanged);
    LocationService.instance.saverMode.removeListener(_onSaverChanged);
    ZonesV2Store.instance.revision.removeListener(_onZonesV2);
    ShownRoute.current.removeListener(_onShownRoute);
    _zoneChanges?.cancel();
    _zoneReloadDebounce?.cancel();
    _mapController?.dispose();
    _searchController.dispose();
    _cardAnimationController.dispose();
    _debounce?.cancel();
    _geofenceRefreshTimer?.cancel();
    _viewportDebounce?.cancel();
    _activity
      ..removeListener(_onActivity)
      ..dispose();
    super.dispose();
  }

  // ============================================================================
  // INITIALIZATION
  // ============================================================================

/// The map shows as soon as there is somewhere to centre it (the phone's last known position);
/// a fresh fix, the plan and the danger zones fill in after, each as it arrives.
Future<void> _initialize() async {
  await _updateMapStyle();
  await _lastKnownLocation(); // no radio wake-up
  if (!mounted) return;
  final hadPosition = _currentPosition != null;
  setState(() {
    _isLoading = false;
    _loadingLayers = true;
  });
  unawaited(_getCurrentLocation().then((_) {
    final fresh = _currentPosition;
    // Centred on the fallback city until now: move to where the user is.
    if (!hadPosition && fresh != null && mounted) {
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(fresh, 14));
    }
  }));
  await _loadItinerary(); // cache only: instant
  await _reloadZones(); // cache only: instant
  await _buildMapObjects();
  if (mounted) setState(() => _loadingLayers = false);

  // Then the server, each as it arrives. A changed plan redraws the map (it used to stay stale).
  unawaited(_syncItinerary().then((changed) async {
    if (changed) await _buildMapObjects();
    await _syncZones(spinner: true);
  }));
  Future.delayed(const Duration(milliseconds: 500), _zoomToFitAll);
}


  void _onTabForTour() {
    if (MainShell.currentTab.value == ShellTabs.map) _scheduleMapTour();
  }

void _scheduleMapTour() {
  PromptCoordinator.instance.enqueue(PromptTask(
    id: 'tour:map',
      maxWait: const Duration(hours: 1), // waits for the user to open this tab
    priority: 41,
    ready: () => mounted && !_isLoading && MainShell.currentTab.value == ShellTabs.map,
    run: () => _tour.run(() async {
      if (!mounted || !await TourService().shouldShow(TourService.mapTour)) {
        _tour.finished();
        return;
      }
      if (!startTour(_tourSteps, seenKey: TourService.mapTour, promptId: 'tour:map')) _tour.finished();
    }),
  ));
}

void _onThemeChanged() {
    _updateMapStyle();
    if (mounted) setState(() {});
  }

  // ✅ ADD: New method to update style dynamically
  Future<void> _updateMapStyle() async {
    final isDarkMode = ThemeManager().isDarkMode;
    final stylePath = isDarkMode
        ? 'assets/map_style_dark.json'
        : 'assets/map_style.json';
        
    try {
      final style = await rootBundle.loadString(stylePath);
      // GoogleMap(style:) applies it on the rebuild.
      if (mounted) {
        setState(() {
          _mapStyle = style;
        });
      }
    } catch (e) {
      debugPrint("Error updating map style: $e");
    }
  }

Future<void> _lastKnownLocation() async {
  final svc = LocationService.instance;
  await svc.init();
  final grant = await svc.grant(); // no prompt here
  final fix = svc.lastFix.value ?? await svc.lastKnown();
  if (!mounted) return;
  setState(() {
    _canShowLocation = grant == LocationGrant.precise || grant == LocationGrant.approximate;
    if (fix != null) {
      _fix = fix;
      _currentPosition = LatLng(fix.lat, fix.lon);
    }
  });
}

Future<void> _getCurrentLocation() async {
  final svc = LocationService.instance;
  final grant = await svc.grant(request: true);
  if (!mounted) return;
  final ok = grant == LocationGrant.precise || grant == LocationGrant.approximate;
  setState(() => _canShowLocation = ok);
  if (!ok) return;
  final fix = await svc.ambient(maxAge: const Duration(minutes: 2));
  if (fix != null && mounted) {
    setState(() {
      _fix = fix;
      _currentPosition = LatLng(fix.lat, fix.lon);
    });
  }
}

/// "Where am I" button: show what we know at once, then ONE exact fix (the user asked for it).
Future<void> _centerOnMe() async {
  final known = _currentPosition;
  if (known != null) _mapController?.animateCamera(CameraUpdate.newLatLngZoom(known, 15));
  final exact = await LocationService.instance.precise();
  if (!mounted) return;
  if (exact == null) {
    if (known == null) _showSnackBar('Could not get your location', isError: true);
    return;
  }
  setState(() {
    _fix = exact;
    _currentPosition = LatLng(exact.lat, exact.lon);
  });
  _mapController?.animateCamera(CameraUpdate.newLatLngZoom(_currentPosition!, 16));
}

/// Own dot drawn by us when battery saver is on or the position is only approximate (cell towers, Wi-Fi), so
/// Google's GPS-style layer (which would show a false pin-point) is off and the real uncertainty is the circle.
bool get _showOwnDot =>
    _fix != null && _canShowLocation && (LocationService.instance.saverMode.value || _fix!.isApproximate);

Marker _ownMarker() => Marker(
      markerId: const MarkerId('me'),
      position: LatLng(_fix!.lat, _fix!.lon),
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      consumeTapEvents: true,
    );

Circle _ownAccuracyCircle() => Circle(
      circleId: const CircleId('me_accuracy'),
      center: LatLng(_fix!.lat, _fix!.lon),
      radius: _fix!.accuracyM.clamp(20, 5000).toDouble(),
      fillColor: Colors.blue.withValues(alpha: 0.12),
      strokeColor: Colors.blue.withValues(alpha: 0.4),
      strokeWidth: 1,
    );

static DateTimeRange? _rangeOf(Map<String, dynamic> d) {
  final start = DateTime.tryParse('${d['date_range_start'] ?? ''}');
  final end = DateTime.tryParse('${d['date_range_end'] ?? ''}');
  return start != null && end != null ? DateTimeRange(start: start, end: end) : null;
}

/// The trip in date order, undated stops last (spec §5.18).
static List<Map<String, dynamic>> _byTripDates(List<Map<String, dynamic>> list) => sortByTripDates(list, _rangeOf);

/// "When will you be in …?" for a place joining the trip. Null when dismissed; a null range means "without dates".
Future<({DateTimeRange? range})?> _askTripDates(String place, String? city) async {
  final choice = await showTripDatesSheet(
    context,
    place: place,
    suggested: suggestTripDates(
      stops: [for (final d in _itinerary) (city: d['city'] as String?, dates: _rangeOf(d))],
      city: city,
    ),
  );
  return switch (choice) {
    null => null,
    Dated(:final range) => (range: range),
    Undated() => (range: null),
  };
}

/// Cache only (fast). The server is asked by [_syncItinerary].
Future<void> _loadItinerary() async {
  try {
    final user = await _dbService.getUserProfile();
    if (user?.id == null) return;
    final local = await _dbService.getDestinations(user!.id!);
    if (mounted) setState(() => _itinerary = _byTripDates(local));
  } catch (e) {
    debugPrint('Load itinerary error: $e');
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
    debugPrint('Itinerary sync failed: $e (using cached data)');
    return false;
  }
}

bool _sameDestinations(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
  if (a.length != b.length) return false;
  const keys = ['id', 'name', 'latitude', 'longitude', 'date_range_start', 'date_range_end', 'safety_score', 'current_aqi'];
  for (var i = 0; i < a.length; i++) {
    for (final k in keys) {
      if (a[i][k] != b[i][k]) return false;
    }
  }
  return true;
}

Future<void> _refreshSafetyScores() async {
  if (_isRefreshingSafety) return;
  setState(() => _isRefreshingSafety = true);
  try {
    final response = await _apiService.recalculateAllSafetyScores();
    if (response['success'] == true) {
      await _syncItinerary(); // wait for the new scores (the cache alone still had the old ones)
      await _buildMapObjects();
      _showSnackBar('Safety scores updated for ${response['updated_count'] ?? _itinerary.length} destinations', isError: false);
    }
  } catch (e) {
    _showSnackBar('Could not refresh the safety scores. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
  } finally {
    if (mounted) setState(() => _isRefreshingSafety = false);
  }
}

  // ============================================================================
  // MAP OBJECTS BUILDING
  // ============================================================================

Future<void> _buildMapObjects() async {
  final gen = ++_buildGen;
  final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 3.0;
  final icons = MarkerIconCache.instance; // decoded once, not per marker per rebuild

  final markers = <Marker>{};
  final polylines = <Polyline>{};
  final points = <LatLng>[];

  for (int i = 0; i < _itinerary.length; i++) {
    final dest = _itinerary[i];
    final lat = (dest['latitude'] as num?)?.toDouble();
    final lon = (dest['longitude'] as num?)?.toDouble();
    if (lat == null || lon == null || (lat == 0 && lon == 0)) continue;
    final pos = LatLng(lat, lon);
    points.add(pos);
    final hasDate = dest['date_range_start'] != null;
    final icon = i < 25
        ? await icons.asset('assets/icons/itinerary/${i + 1}.png', logicalWidth: 44, dpr: dpr)
        : await icons.numbered(i + 1, hasDate ? AppColors.primary : AppColors.warning, dpr);
    if (gen != _buildGen) return; // a newer build started while we waited
    markers.add(Marker(
      markerId: MarkerId('dest_$i'),
      position: pos,
      icon: icon,
      anchor: const Offset(0.5, 1.0),
      onTap: () => _selectDestination(i),
    ));
  }

  if (points.length > 1) {
    polylines.add(Polyline(
      polylineId: const PolylineId('route'),
      points: points,
      color: AppColors.primary,
      width: 4,
      patterns: [PatternItem.dash(20), PatternItem.gap(10)],
    ));
  }

  for (final filter in _activeFilters) {
    final icon = await icons.asset(_getFilterAssetPath(filter), logicalWidth: 39, dpr: dpr);
    for (final place in _cachedPlaces[filter] ?? const <PlaceDetails>[]) {
      markers.add(Marker(
        markerId: MarkerId('place_${place.placeId}'),
        position: place.location,
        icon: icon,
        anchor: const Offset(0.5, 0.5),
        onTap: () => _selectPlace(place),
      ));
    }
  }

  if (!mounted || gen != _buildGen) return;
  setState(() {
    _markers = markers;
    _polylines = polylines;
  });
}

// ============================================================================
// GEOFENCE MANAGEMENT
// ============================================================================

late final TabActivity _activity;

/// The map came on screen or left it (another tab, the app in the background).
void _onActivity() {
  if (!mounted) return;
  if (_activity.value) {
    _startGeofenceAutoRefresh();
    unawaited(_syncZones()); // catch up on what changed while away (throttled to every 5 min)
  } else {
    _geofenceRefreshTimer?.cancel();
    _viewportDebounce?.cancel();
    _geofenceRefreshTimer = null;
    // Leave no card (and no hidden bottom bar) behind another tab.
    if (_viewMode != ViewMode.overview || _isAddingDestination) _resetToOverview();
  }
  setState(() {}); // the location dot follows
}

void _startGeofenceAutoRefresh() {
  _geofenceRefreshTimer?.cancel();
  _geofenceRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
    if (!mounted || _isAddingDestination) return;
    _refreshTick++;
    unawaited(_reloadZones()); // drops zones that expired (cheap, local)
    _onZonesV2(); // levels follow the clock (a zone that turns red at 6 pm)
    if (_refreshTick % 10 == 0) unawaited(_syncZones()); // network at most every 10 min
  });
}

/// Zones near the user and near upcoming destinations -> DB (the DB listener redraws).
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
  final open = _selectedGeofence;
  if (open != null && _viewMode == ViewMode.geofenceDetail && !rows.any((r) => '${r['id']}' == '${open['id']}')) {
    _clearSelection(); // the alert was removed or expired while its card was open
    _showSnackBar('This alert is no longer active', isError: false);
  }
}

/// The user moved the map somewhere new: fetch zones around the new centre (throttled, 5 km).
void _onCameraIdle() {
  final target = _camTarget;
  if (target == null || _isLoading) return;
  _viewportDebounce?.cancel();
  _viewportDebounce = Timer(const Duration(milliseconds: 900), () async {
    final last = _lastViewportSync;
    if (last != null && distanceM(last.latitude, last.longitude, target.latitude, target.longitude) < 5000) return;
    _lastViewportSync = target;
    unawaited(ZonesV2Store.instance.syncAround([(target.latitude, target.longitude)]));
    final fetched = await ZoneSync.syncAround(lat: target.latitude, lon: target.longitude, markKey: 'viewport', force: true);
    if (fetched && mounted) await _reloadZones();
  });
}

/// SSEManager has already saved the zone; the DB listener redraws. Here: only the notices.
void _setupSSEListeners(WidgetRef ref) {
  ref.listen(geofenceStreamProvider, (previous, next) {
    next.whenData((g) {
      if (mounted && _activity.value) _showSnackBar('New danger zone: ${g['title'] ?? 'nearby'}', isError: true);
    });
  });
  ref.listen(authorityAlertStreamProvider, (previous, next) {
    next.whenData((a) {
      if (a['event'] == 'deleted' || !mounted || !_activity.value) return;
      _showSnackBar('Authority alert: ${a['title'] ?? ''}', isError: true);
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

// ---- zone drawing: HIGH and CRITICAL are both "high", exactly like Home ----

Color _levelColor(AlertLevel l) => switch (l) {
      AlertLevel.high => Colors.red,
      AlertLevel.medium => Colors.orange,
      AlertLevel.low => Colors.yellow.shade700,
    };

LatLng? _zoneCenter(Map<String, dynamic> g) {
  final lat = ((g['latitude'] ?? g['lat']) as num?)?.toDouble();
  final lng = ((g['longitude'] ?? g['lng']) as num?)?.toDouble();
  if (lat == null || lng == null || (lat == 0 && lng == 0)) return null;
  return LatLng(lat, lng);
}

/// Zones v2 changed, or the time shown did: draw their shapes again, and drop the circles the server
/// also sends for them (older app versions draw those).
void _onZonesV2() {
  if (!mounted) return;
  final store = ZonesV2Store.instance;
  final now = DateTime.now();
  final at = _zoneTime ?? now;
  final out = <Polygon>{};
  for (final z in store.zones) {
    final until = z.validUntil;
    if (until != null && until.isBefore(now)) continue;
    final level = z.levelAt(at);
    final color = zoneColor(level);
    for (final (i, p) in z.polygons.indexed) {
      if (p.isEmpty || p.first.length < 3) continue;
      out.add(Polygon(
        polygonId: PolygonId('z${z.id}_$i'),
        points: p.first,
        holes: [for (final h in p.skip(1)) if (h.length >= 3) h],
        fillColor: color.withValues(alpha: level == null ? 0.05 : (z.checking ? 0.12 : 0.22)),
        strokeColor: color.withValues(alpha: level == null ? 0.45 : 0.9),
        strokeWidth: level == null || z.checking ? 1 : 2,
        zIndex: (level?.index ?? -1) + 2,
        consumeTapEvents: true,
        onTap: () => showZoneSheet(context, z, at: _zoneTime),
      ));
    }
  }
  setState(() {
    _zonePolygons = out;
    _hasTimedZones = store.zones.any((z) => z.timed);
    _geofenceCircles = _buildCircles(_activeGeofences);
  });
}

Set<Circle> _buildCircles(List<Map<String, dynamic>> rows) {
  final out = <Circle>{};
  final v2 = {for (final z in ZonesV2Store.instance.zones) z.id + legacyZoneIdOffset};
  for (final g in rows) {
    if (v2.contains(int.tryParse('${g['id']}'))) continue; // drawn as its real shape
    final center = _zoneCenter(g);
    final radius = (g['radius'] as num?)?.toDouble();
    if (center == null || radius == null || radius <= 0) continue;
    final color = _levelColor(alertLevelOfRisk(g['risk_level']));
    out.add(Circle(
      circleId: CircleId('zone_${g['id']}'),
      center: center,
      radius: radius,
      fillColor: color.withValues(alpha: 0.2),
      strokeColor: color,
      strokeWidth: 2,
      consumeTapEvents: true,
      onTap: () => _showGeofenceDetails(g),
    ));
  }
  return out;
}

double _zoomForRadius(double meters) => meters <= 150 ? 16 : meters <= 500 ? 15 : meters <= 1500 ? 14 : 13;

/// Metres from the user to the zone's edge (negative = inside); null without a position.
double? _distanceToZone(Map<String, dynamic> g) {
  final c = _zoneCenter(g);
  final me = _currentPosition;
  if (c == null || me == null) return null;
  return Geolocator.distanceBetween(me.latitude, me.longitude, c.latitude, c.longitude) -
      ((g['radius'] as num?)?.toDouble() ?? 0);
}

void _showGeofenceDetails(Map<String, dynamic> geofence) {
  setState(() {
    _resetSelection();
    _selectedGeofence = geofence;
    _viewMode = ViewMode.geofenceDetail; // its own mode: no more shadowing the other cards
    _isAddingDestination = false;
  });
  _cardAnimationController.forward(from: 0.0);
  MainShell.isNavBarVisible.value = false;
  final c = _zoneCenter(geofence); // works for cached rows (latitude/longitude) as well
  if (c != null) {
    _mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(c, _zoomForRadius((geofence['radius'] as num?)?.toDouble() ?? 100)),
    );
  }
}


String _getFilterAssetPath(PlaceFilter filter) {
  switch (filter) {
    case PlaceFilter.hotels:
      return 'assets/icons/hotel.png';
    case PlaceFilter.restaurants:
      return 'assets/icons/restaurant.png';
    case PlaceFilter.attractions:
      return 'assets/icons/attraction.png';
    case PlaceFilter.hospitals:
      return 'assets/icons/hospital.png';
  }
}



void _zoomToFitAll() {
    if (_mapController == null || !mounted) return;

    final points = <LatLng>[];

    if (_currentPosition != null) {
      points.add(_currentPosition!);
    }

    for (final dest in _itinerary) {
      final lat = dest['latitude']?.toDouble();
      final lon = dest['longitude']?.toDouble();
      if (lat != null && lon != null) {
        points.add(LatLng(lat, lon));
      }
    }

    if (points.isEmpty) return;

    try {
      if (points.length == 1) {
        _mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(points.first, 14.0),
        );
        return;
      }

      final bounds = LatLngBounds(
        southwest: LatLng(
          points.map((p) => p.latitude).reduce(math.min),
          points.map((p) => p.longitude).reduce(math.min),
        ),
        northeast: LatLng(
          points.map((p) => p.latitude).reduce(math.max),
          points.map((p) => p.longitude).reduce(math.max),
        ),
      );

      _mapController!.animateCamera(CameraUpdate.newLatLngBounds(bounds, 80));
    } catch (e) {
      debugPrint("Error animating camera: $e");
    }

  }
  // ============================================================================
  // PLACE SEARCH & FILTERS
  // ============================================================================

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final text = value.trim();
      if (text.isEmpty) {
        if (mounted) {
          setState(() {
            _searchSuggestions = [];
            _isSearching = false;
          });
        }
        return;
      }
      if (mounted) setState(() => _isSearching = true);
      try {
        final results = await _places.autocomplete(
          text,
          sessionToken: _placesSession,
          biasLat: _currentPosition?.latitude,
          biasLng: _currentPosition?.longitude,
        );
        if (!mounted || _searchController.text.trim() != text) return; // a newer query is on its way
        setState(() {
          _searchSuggestions = results;
          _isSearching = false;
        });
      } catch (e) {
        debugPrint('Search error: $e');
        if (mounted) setState(() => _isSearching = false);
      }
    });
  }

  Future<void> _selectSearchSuggestion(gp.PlaceSuggestion suggestion) async {
    try {
      final place = await _places.details(suggestion.placeId, sessionToken: _placesSession);
      _placesSession = const Uuid().v4(); // a session ends with a details call
      if (place == null || !mounted) {
        _showSnackBar('Could not load that place. Try another result.', isError: true);
        return;
      }
      final name = place.name.isNotEmpty ? place.name : suggestion.primaryText;
      final asked = await _askTripDates(name, place.city);
      if (asked == null || !mounted) return;
      await _addDestination(
        name: name,
        latitude: place.latitude,
        longitude: place.longitude,
        placeId: suggestion.placeId,
        city: place.city,
        dateRangeStart: asked.range?.start.toIso8601String(),
        dateRangeEnd: asked.range?.end.toIso8601String(),
      );
      _searchController.clear();
      if (mounted) {
        setState(() {
          _searchSuggestions = [];
          _isAddingDestination = false;
        });
      }
    } catch (e) {
      _showSnackBar('Could not add the place. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
    }
  }

// 1. Action for "Add Place" button (Search Only)
  void _startAddingPlace() {
    setState(() {
      _resetSelection();
      _isAddingDestination = true; // Show Search Bar
      _viewMode = ViewMode.overview; // Keep logic in overview (Hides the List Card)
    });
    // HIDE the bottom card (Itinerary List) so it doesn't build up
    _cardAnimationController.reverse(); 
    MainShell.isNavBarVisible.value = false;
  }

 void _toggleFilter(PlaceFilter filter) async {
  setState(() {
    if (_activeFilters.contains(filter)) {
      _activeFilters.remove(filter);
    } else {
      _activeFilters.add(filter);
    }
  });

  if (_activeFilters.contains(filter) && !_cachedPlaces.containsKey(filter)) {
    await _fetchNearbyPlaces(filter); // This calls _buildMapObjects internally if you modify it, or we call it after
  } else {
    await _buildMapObjects();
  }

  // NEW LOGIC: Decide how to zoom based on state
  if (_activeFilters.isNotEmpty) {
    _zoomToRefinedFilters(); // The new "1/3" zoom
  } else {
    _zoomToFitAll(); // Reset to overview if no filters are active
  }
}
void _zoomToRefinedFilters() {
  if (_mapController == null || !mounted) return;

  final points = <LatLng>[];

  // 1. Collect all points from active filters
  for (final filter in _activeFilters) {
    if (_cachedPlaces.containsKey(filter)) {
      for (final place in _cachedPlaces[filter]!) {
        points.add(place.location);
      }
    }
  }

  // 2. If no filter results, fall back to itinerary or current location
  if (points.isEmpty) {
    if (_itinerary.isNotEmpty) {
      _zoomToFitAll();
    } else if (_currentPosition != null) {
      _mapController!.animateCamera(CameraUpdate.newLatLngZoom(_currentPosition!, 13.5));
    }
    return;
  }

  // 3. Calculate the center (Centroid) of the points
  double sumLat = 0;
  double sumLng = 0;
  for (final point in points) {
    sumLat += point.latitude;
    sumLng += point.longitude;
  }
  
  final center = LatLng(sumLat / points.length, sumLng / points.length);

  // 4. Animate to the center with "Mid-Range" zoom
  // Zoom 10-11 = City Overview (_zoomToFitAll)
  // Zoom 16-17 = Specific Place Detail
  // Zoom 13.5 = The "1/3" sweet spot you requested
  _mapController!.animateCamera(
    CameraUpdate.newLatLngZoom(center, 13.5), 
  );
}
  Future<void> _fetchNearbyPlaces(PlaceFilter filter) async {
    final center = _currentPosition;
    if (center == null) return;
    try {
      final found = await _places.searchNearby(
        latitude: center.latitude,
        longitude: center.longitude,
        includedTypes: [_getFilterTypeKeyword(filter)],
        radiusMeters: 5000,
      );
      _cachedPlaces[filter] = [
        for (final p in found)
          PlaceDetails(
            placeId: p.id,
            name: p.name,
            vicinity: p.address ?? '',
            location: LatLng(p.latitude, p.longitude),
            rating: p.rating,
            types: p.types,
            photoReference: p.photoNames.isEmpty ? null : p.photoNames.first,
          ),
      ];
      await _buildMapObjects();
    } catch (e) {
      debugPrint('Fetch places error: $e');
    }
  }

  String _getFilterTypeKeyword(PlaceFilter filter) {
    switch (filter) {
      case PlaceFilter.hotels:
        return 'lodging';
      case PlaceFilter.restaurants:
        return 'restaurant';
      case PlaceFilter.attractions:
        return 'tourist_attraction';
      case PlaceFilter.hospitals:
        return 'hospital';
    }
  }


  // ============================================================================
  // DESTINATION MANAGEMENT
  // ============================================================================

Future<String?> _cityFor(double lat, double lng) async {
  try {
    final marks = await Geocoding().placemarkFromCoordinates(lat, lng).timeout(const Duration(seconds: 6));
    if (marks.isEmpty) return null;
    final m = marks.first;
    for (final n in [m.locality, m.subAdministrativeArea, m.administrativeArea]) {
      final t = n?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
  } catch (e) {
    debugPrint('[map] city lookup failed: $e');
  }
  return null;
}

Future<void> _addDestination({
  required String name,
  required double latitude,
  required double longitude,
  String? placeId,
  String? city,
  String? dateRangeStart,
  String? dateRangeEnd,
}) async {
  try {
    setState(() => _isAddingDestination = true); // also pauses the zone timer
    var resolvedCity = city;
    if (resolvedCity == null && placeId != null) {
      resolvedCity = (await _places.details(placeId))?.city; // place cards carry no city
    }
    resolvedCity ??= await _cityFor(latitude, longitude);
    final response = await _apiService.addItineraryDestination(
      name: name,
      latitude: latitude,
      longitude: longitude,
      placeId: placeId,
      city: resolvedCity,
      dateRangeStart: dateRangeStart,
      dateRangeEnd: dateRangeEnd,
    );
    if (response['success'] == true) {
      final warning = response['safety_warning'] as String?;
      if (warning != null && mounted) _showSafetyWarningDialog(warning);

      await _syncItinerary(); // the server list, awaited
      await _buildMapObjects();
      unawaited(_syncZones(force: true)); // a new place may have zones nobody fetched yet

      if (_itinerary.isNotEmpty) {
        final added = _itinerary.lastWhere(
          (d) => d['place_id'] == placeId && d['name'] == name,
          orElse: () => _itinerary.last,
        );
        final lat = (added['latitude'] as num?)?.toDouble();
        final lon = (added['longitude'] as num?)?.toDouble();
        if (lat != null && lon != null) {
          await _mapController?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(lat, lon), 14));
        }
      }
      _showSnackBar('Destination added successfully', isError: false);
    }
  } catch (e) {
    _showSnackBar('Could not add it. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
  } finally {
    MainShell.isNavBarVisible.value = true; // the bar stayed hidden after adding via search
    if (mounted) setState(() => _isAddingDestination = false);
  }
}

// ADD this method after _addDestination:

/// What the zone circles' colours mean (the same words as the map tour).
void _showZoneLegend() {
  HapticFeedback.selectionClick();
  showQuickCard<void>(
    context,
    builder: (sheet) {
      final theme = Theme.of(sheet);
      Widget row(Color c, String name, String what) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.withValues(alpha: 0.25),
                border: Border.all(color: c, width: 2),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '$name  ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: what, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Zone colours', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            'Coloured circles on the map are AI-detected risk areas.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          row(_levelColor(AlertLevel.high), 'Red', 'High or critical danger'),
          row(_levelColor(AlertLevel.medium), 'Orange', 'Take care'),
          row(_levelColor(AlertLevel.low), 'Yellow', 'Low risk'),
          const SizedBox(height: 8),
          Text(
            'Tap a circle to see why it was flagged and how serious it is.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      );
    },
  );
}

void _showSafetyWarningDialog(String warning) {
  AppSheet.info(
    context,
    icon: Iconsax.warning_2,
    color: AppColors.warning,
    title: 'Safety notice',
    message: warning,
    note: 'Refresh safety scores any time from Your Journey.',
  );
}

  Future<void> _updateDestination(
    int index,
    Map<String, dynamic> updates,
  ) async {
    try {
      final destId = _itinerary[index]['id'];

      await _apiService.updateItineraryDestination(
        destinationId: destId,
        name: updates['name'],
        dateRangeStart: updates['date_range_start'],
        dateRangeEnd: updates['date_range_end'],
      );

      setState(() {
        _itinerary[index] = {..._itinerary[index], ...updates};
        _itinerary = _byTripDates(_itinerary);
        if (_selectedDestinationIndex != null) {
          final at = _itinerary.indexWhere((d) => d['id'] == destId);
          if (at != -1) _selectedDestinationIndex = at;
        }
      });

      await _buildMapObjects();
      unawaited(_syncItinerary());
      _showSnackBar('Updated successfully', isError: false);
    } catch (e) {
      _showSnackBar('Could not save the change. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
    }
  }

Future<void> _deleteDestination(int index) async {
    final destination = _itinerary[index];
    final String? destinationId = destination['id'];

    if (destinationId == null) {
      _showSnackBar('This place is not saved yet. Pull to refresh and try again.', isError: true);
      return;
    }

    // Show Confirmation Dialog
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Iconsax.warning_2, color: AppColors.error, size: 24),
            SizedBox(width: 10),
            Text('Delete Destination?'),
          ],
        ),
        content: Text(
          'Are you sure you want to remove "${destination['name']}" from your itinerary?',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child:  Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

if (confirmed == true) {
  try {
    final result = await _apiService.deleteItineraryDestination(destinationId);
    if (!mounted) return;
    if (result['success'] == true) {
      await _dbService.deleteDestination(destinationId); // the cache kept it before
      setState(() {
        _itinerary.removeAt(index);
        if (_selectedDestinationIndex == index) {
          _selectedDestinationIndex = null;
          _viewMode = ViewMode.overview;
          _cardAnimationController.reverse();
          MainShell.isNavBarVisible.value = true;
        } else if (_selectedDestinationIndex != null && index < _selectedDestinationIndex!) {
          _selectedDestinationIndex = _selectedDestinationIndex! - 1;
        }
      });
      if (_itinerary.isEmpty) {
        _exitEditMode();
      } else {
        _zoomToFitAll();
      }
      await _buildMapObjects();
      _showSnackBar('Destination removed successfully', isError: false);
    }
  } catch (e) {
    if (mounted) _showSnackBar('Could not delete it. ${AppFeedback.friendly(e, fallback: 'Try again.')}', isError: true);
  }
}
}

void _selectDestination(int index) {
    setState(() {
      _resetSelection();
      _selectedDestinationIndex = index;
      _viewMode = ViewMode.destinationDetail;
      _isAddingDestination = false;
    });
    _cardAnimationController.forward(from: 0.0);
    MainShell.isNavBarVisible.value = false;

    final dest = _itinerary[index];
    final lat = dest['latitude']?.toDouble();
    final lon = dest['longitude']?.toDouble();
    if (lat != null && lon != null) {
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(lat, lon), 15),
      );
    }
  }

void _selectPlace(PlaceDetails place) {
    setState(() {
      _resetSelection();
      _selectedPlace = place;
      _viewMode = ViewMode.placeDetail;
      _isAddingDestination = false;
    });
    _cardAnimationController.forward(from: 0.0);
    MainShell.isNavBarVisible.value = false;

    _mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(place.location, 16),
    );
  }


  /// One selection at a time; every transition goes through here.
  void _resetSelection() {
    _selectedDestinationIndex = null;
    _selectedPlace = null;
    _selectedGeofence = null;
  }

  /// Back to the plain map without moving the camera (used when the tab is left).
  void _resetToOverview() {
    setState(() {
      _resetSelection();
      _viewMode = ViewMode.overview;
      _isAddingDestination = false;
      _searchSuggestions = [];
    });
    _cardAnimationController.value = 0;
    MainShell.isNavBarVisible.value = true;
    FocusScope.of(context).unfocus();
  }

  void _clearSelection() {
    final hadSomething = _viewMode != ViewMode.overview || _isAddingDestination;
    setState(() {
      _resetSelection();
      _viewMode = ViewMode.overview;
      _isAddingDestination = false;
    });
    _cardAnimationController.reverse();
    MainShell.isNavBarVisible.value = true;
    _searchController.clear();
    if (!hadSomething) return;
    if (_activeFilters.isNotEmpty) {
      _zoomToRefinedFilters();
    } else {
      _zoomToFitAll();
    }
  }


void _exitEditMode() {
    setState(() {
      _viewMode = ViewMode.overview;
      _isAddingDestination = false;
      _selectedGeofence = null;
      _searchController.clear();
      _searchSuggestions = [];
    });
    _cardAnimationController.reverse(); // Hide cards
    MainShell.isNavBarVisible.value = true;
    
    // Unfocus keyboard
    FocusScope.of(context).unfocus();
    _zoomToFitAll();
  }

  void _showSnackBar(String message, {required bool isError}) {
    if (!mounted) return;
    AppFeedback.show(context, message, kind: isError ? FeedbackKind.error : FeedbackKind.success);
  }

  // ============================================================================
  // UI BUILD
  // ============================================================================

// Update the build method in EnhancedMapViewScreen
@override
  Widget build(BuildContext context) {
    super.build(context);
    _setupSSEListeners(ref);
    final double buttonTopPosition = _headerBottom; // measured; was padding.top + a 100 dp guess
 
    return Scaffold(
      resizeToAvoidBottomInset: false,
      // expand: every layer is positioned, so the stack must take the screen itself (a 0x0 stack draws nothing).
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Map Layer ─────────────────────────────────────────────────
          Positioned.fill(
            child: _isLoading
                ? Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primary,
                    ),
                  )
                : GoogleMap(
                    style: _mapStyle,
                    onMapCreated: (controller) {
                      _mapController = controller;
                      _fitShownRoute();
                    },
                    initialCameraPosition: CameraPosition(
                      target: _currentPosition ??
                          const LatLng(28.6139, 77.2090),
                      zoom: 14,
                    ),
                    markers: {..._markers, ..._shownRouteMarkers(), if (_showOwnDot) _ownMarker()},
                    polylines: {..._polylines, ..._shownRouteLines()},
                    circles: {..._geofenceCircles, if (_showOwnDot) _ownAccuracyCircle()},
                    polygons: _zonePolygons,
                    myLocationEnabled: _canShowLocation && _activity.value && !_showOwnDot,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    compassEnabled: false,
                    mapToolbarEnabled: false,
                    onTap: (_) => _clearSelection(),
                    onCameraMove: (position) => _camTarget = position.target,
                    onCameraIdle: _onCameraIdle,
                    padding: EdgeInsets.only(
                      top: _isAddingDestination ? 180 : _headerBottom,
                      bottom: _isAddingDestination ? 0 : 100,
                    ),
                  ),
          ),
 
          if (_showOwnDot && _fix!.isApproximate)
            Positioned(
              left: 16,
              bottom: 112,
              child: Semantics(
                label: 'Approximate position, ${_fix!.accuracyLabel}',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6, offset: Offset(0, 2))],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Iconsax.radar_2, size: 14, color: Color(0xFF6366F1)),
                      const SizedBox(width: 6),
                      Text(
                        _fix!.accuracyM >= 800 ? 'approx. · cell towers · ${_fix!.accuracyLabel}' : 'approx. · Wi-Fi and towers · ${_fix!.accuracyLabel}',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // 2. Black overlay when searching ──────────────────────────────
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_isAddingDestination,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: (_isAddingDestination &&
                        (_searchController.text.isNotEmpty ||
                            _searchSuggestions.isNotEmpty))
                    ? 0.4
                    : 0.0,
                child: Container(color: Colors.black),
              ),
            ),
          ),

      // 3. Top bar (Your journey / Add), positioned so the tour highlights the bar, not the screen.
      Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              opacity: _isAddingDestination ? 0.0 : 1.0,
              child: IgnorePointer(
                ignoring: _isAddingDestination,
                child: _buildTopControls(),
              ),
            ),
          ),

       // 4. Search bar when adding ────────────────────────────────────
          if (_isAddingDestination)
            const Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: TopScrim())),
          if (_isAddingDestination)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _SearchBar(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    isSearching: _isSearching,
                    suggestions: _searchSuggestions,
                    onSuggestionTap: _selectSearchSuggestion,
                    onCancel: _exitEditMode,
                  ),
                ),
              ),
            ),
 
          // 5. Floating Action Buttons (right side) ──────────────────────
          if (!_isLoading)
            Positioned(
              top: buttonTopPosition,
              right: 16,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: _isAddingDestination ? 0.0 : 1.0,
                child: IgnorePointer(
                  ignoring: _isAddingDestination,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ── SHOWCASE: Filter FAB ────────────────────────
                      KeyedSubtree(
                        key: _tourFilter,
                        child: FloatingActionButton(
                          mini: true,
                          heroTag: 'filter',
                          tooltip: 'Filter places',
                          onPressed: _showFilterDialog,
                          child: Icon(
                            Iconsax.setting_4,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FloatingActionButton(
                        mini: true,
                        heroTag: 'location',
                        tooltip: 'My location',
                        onPressed: _centerOnMe,
                        child: Icon(
                          Icons.my_location,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FloatingActionButton(
                        mini: true,
                        heroTag: 'fit',
                        tooltip: 'Show everything',
                        onPressed: _zoomToFitAll,
                        child: Icon(
                          Iconsax.maximize_4,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
 
          // 6. ── SHOWCASE: Geofence explainer (invisible anchor) ────────
          //    Placed bottom-left so it doesn't obstruct content.
          if (!_isLoading)
            Positioned(
              bottom: 160,
              left: 16,
              child: KeyedSubtree(
                key: _tourGeofence,
                child: Material(
                  color: AppColors.surface,
                  shape: CircleBorder(side: BorderSide(color: AppColors.warning, width: 2)),
                  elevation: 2,
                  child: IconButton(
                    tooltip: 'Zone colours',
                    onPressed: _showZoneLegend,
                    icon: Icon(Iconsax.warning_2, color: AppColors.warning, size: 20),
                  ),
                ),
              ),
            ),
 
          // Layers still loading + accuracy pill: a small note under the search bar, the map stays usable.
          if (!_isLoading)
            Positioned(
              top: buttonTopPosition,
              left: 16,
              right: 80,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ShownRoute.current.value case final r? when !_isAddingDestination) ...[
                    _ShownRouteChip(route: r, onClose: () => ShownRoute.current.value = null),
                    const SizedBox(height: 8),
                  ],
                  IgnorePointer(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: _loadingLayers || _isLoadingGeofences
                          ? const _LayersLoadingPill(key: ValueKey('layers-loading'))
                          : const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  LocationAccuracyPill(onGetExact: _centerOnMe),
                  if (_hasTimedZones && !_isAddingDestination) ...[
                    const SizedBox(height: 8),
                    _ZoneTimeChips(
                      selected: _zoneTime,
                      onSelected: (t) {
                        HapticFeedback.selectionClick();
                        _zoneTime = t;
                        _onZonesV2();
                      },
                    ),
                  ],
                ],
              ),
            ),

          // 7. Bottom info cards ─────────────────────────────────────────
          if (!_isLoading) _buildBottomCards(),
        ],
      ),
    );
  }

/// The journey bar: the app's floating top bar, with the trip's name and count, the network chip and a
/// small "Add" pill (spec §5.17). It clears the status bar and draws its scrim itself.
Widget _buildTopControls() {
  final n = _itinerary.length;
  final editing = _viewMode == ViewMode.editing;
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final action = editing
      ? _BarPill(
          icon: Icons.check_rounded,
          label: 'Done',
          tonal: true,
          onTap: _exitEditMode,
        )
      : _BarPill(icon: Iconsax.add, label: 'Add', onTap: _startAddingPlace, semanticLabel: 'Add place');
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
    titleWidget: KeyedSubtree(
      key: _tourJourney,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: editing ? null : _viewItinerary,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your journey',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(
            n == 0 ? 'No places yet' : '$n place${n != 1 ? 's' : ''} · Tap to view',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        ),
      ),
    ),
    actions: [
      if (!editing)
        IconButton(
          tooltip: 'Trip plan',
          onPressed: () => context.push(Routes.trip),
          icon: const Icon(Iconsax.routing_2, size: 20),
        ),
      Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: KeyedSubtree(key: editing ? null : _tourAddPlace, child: action),
      ),
    ],
  );
}

Widget _buildBottomCards() {
  return AnimatedBuilder(
    animation: _cardAnimationController,
    builder: (context, child) {
      if (_viewMode == ViewMode.overview || _isAddingDestination) return const SizedBox.shrink();

      final Widget card;
      switch (_viewMode) {
        case ViewMode.editing:
          card = _ItineraryListCard(
            itinerary: _itinerary,
            onEdit: (index) => _showEditSheet(index),
            onDelete: _deleteDestination,
            onTap: _selectDestination,
            onRefreshScores: _refreshSafetyScores,
            isRefreshing: _isRefreshingSafety,
          );
        case ViewMode.geofenceDetail:
          final g = _selectedGeofence;
          if (g == null) return const SizedBox.shrink();
          card = _GeofenceDetailCard(geofence: g, distanceMeters: _distanceToZone(g), onClose: _clearSelection);
        case ViewMode.placeDetail:
          final place = _selectedPlace;
          if (place == null) return const SizedBox.shrink();
          card = _PlaceDetailCard(
            place: place,
            onClose: _clearSelection,
            onAddToItinerary: () async {
              final asked = await _askTripDates(place.name, null);
              if (asked == null || !mounted) return;
              await _addDestination(
                name: place.name,
                latitude: place.location.latitude,
                longitude: place.location.longitude,
                placeId: place.placeId,
                dateRangeStart: asked.range?.start.toIso8601String(),
                dateRangeEnd: asked.range?.end.toIso8601String(),
              );
              _clearSelection();
            },
          );
        case ViewMode.destinationDetail:
          final i = _selectedDestinationIndex;
          if (i == null || i >= _itinerary.length) return const SizedBox.shrink();
          card = _buildDestinationDetailCard(
            destination: _itinerary[i],
            index: i,
            onClose: _clearSelection,
            onEdit: () => _showEditSheet(i),
            onDelete: () => _deleteDestination(i),
          );
        case ViewMode.overview:
          return const SizedBox.shrink();
      }

      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 24),
          child: Transform.translate(
            offset: Offset(0, 100 * (1 - Curves.easeOut.transform(_cardAnimationController.value))),
            child: Opacity(opacity: _cardAnimationController.value, child: card),
          ),
        ),
      );
    },
  );
}

  void _showFilterDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder:
          (context) => _FilterSheet(
            activeFilters: _activeFilters,
            onToggle: (filter) {
              _toggleFilter(filter);
              Navigator.pop(context);
            },
          ),
    );
  }

  Future<void> _showEditSheet(int index) async {
    final dest = _itinerary[index];

    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _EditDestinationSheet(destination: dest),
    );

    if (result != null) {
      await _updateDestination(index, result);
    }
  }



void _viewItinerary() {
    setState(() {
      _resetSelection();
      _viewMode = ViewMode.editing; // Show Itinerary List Card
      _isAddingDestination = false; // Hide Search Bar
    });
    // SHOW the bottom card
    _cardAnimationController.forward(from: 0.0);
    MainShell.isNavBarVisible.value = false;
  }


Widget _buildDestinationDetailCard({
  required Map<String, dynamic> destination,
  required int index,
  required VoidCallback onClose,
  required VoidCallback onEdit,
  required VoidCallback onDelete,
}) {
  final hasDate = destination['date_range_start'] != null;
  final safetyScore = (destination['safety_score'] as num?)?.round();
  final safetyCategory = destination['safety_category'] as String?;
  final currentAqi = (destination['current_aqi'] as num?)?.round();
  final currentTemp = (destination['current_temperature'] as num?)?.toDouble();

  return ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
    child: Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 30,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
        // Header Row
        Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: hasDate ? AppColors.primary : AppColors.warning,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: (hasDate ? AppColors.primary : AppColors.warning)
                        .withValues(alpha: 0.4),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Center(
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    destination['name'] ?? 'Destination',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (destination['city'] != null)
                    Text(
                      destination['city'],
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: onClose,
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                padding: const EdgeInsets.all(8),
              ),
              icon: const Icon(Icons.close, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // SAFETY SCORE SECTION (NEW)
        if (safetyScore != null) _buildSafetyScoreSection(
          score: safetyScore,
          category: safetyCategory ?? 'Unknown',
          aqi: currentAqi,
          temperature: currentTemp,
        ),

        const SizedBox(height: 16),

        // Dates Info
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: hasDate
                ? AppColors.primary.withValues(alpha: 0.05)
                : AppColors.warning.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: hasDate
                  ? AppColors.primary.withValues(alpha: 0.1)
                  : AppColors.warning.withValues(alpha: 0.1),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Iconsax.calendar_1,
                color: hasDate ? AppColors.primary : AppColors.warning,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasDate
                          ? switch (tripPhaseOf(destination['date_range_start'], destination['date_range_end'])) {
                              TripPhase.current => 'Happening now',
                              TripPhase.past => 'Past visit',
                              _ => 'Scheduled visit',
                            }
                          : 'Dates not set',
                      style: TextStyle(
                        color: hasDate ? AppColors.primary : AppColors.warning,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatDateRange(
                        destination['date_range_start'],
                        destination['date_range_end'],
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Action Buttons Row
        Row(
          children: [
            // Refresh Safety Score Button (NEW)
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isRefreshingSafety ? null : _refreshSafetyScores,
                icon: _isRefreshingSafety
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh all'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: BorderSide(color: AppColors.primary),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            
            // Edit Button
            Expanded(
              child: ElevatedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Iconsax.edit_2, size: 18),
                label: const Text('Edit'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Delete Button
            Container(
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: IconButton(
                onPressed: onDelete,
                icon: const Icon(Iconsax.trash, color: AppColors.error),
                padding: const EdgeInsets.all(14),
                tooltip: 'Delete',
              ),
            ),
          ],
        ),
              ],
            ),
          ),
        ),
      ],
    ),
  ),
);
}

Widget _buildSafetyScoreSection({
  required int score,
  required String category,
  int? aqi,
  double? temperature,
}) {
  // Determine colors based on score
  Color scoreColor;
  Color bgColor;
  Color borderColor;
  
  if (score >= 85) {
    scoreColor = Colors.green;
    bgColor = Colors.green.withValues(alpha: 0.1);
    borderColor = Colors.green.withValues(alpha: 0.3);
  } else if (score >= 70) {
    scoreColor = Colors.amber;
    bgColor = Colors.amber.withValues(alpha: 0.1);
    borderColor = Colors.amber.withValues(alpha: 0.3);
  } else if (score >= 50) {
    scoreColor = Colors.orange;
    bgColor = Colors.orange.withValues(alpha: 0.1);
    borderColor = Colors.orange.withValues(alpha: 0.3);
  } else {
    scoreColor = AppColors.error;
    bgColor = AppColors.error.withValues(alpha: 0.1);
    borderColor = AppColors.error.withValues(alpha: 0.3);
  }

  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: bgColor,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: borderColor, width: 2),
    ),
    child: Column(
      children: [
        // Score Display
        Row(
          children: [
            // Score Circle
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: scoreColor.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Icon(
                  score >= 70 ? Iconsax.shield_tick : Iconsax.shield_cross,
                  color: scoreColor,
                  size: 28,
                ),
              ),
            ),
            const SizedBox(width: 16),
            
            // Score Details
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Safety score',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scoreColor.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          category.toUpperCase(),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: scoreColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$score / 100',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: scoreColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        
        // Environmental Data
        if (aqi != null || temperature != null) ...[
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          
          Row(
            children: [
              if (aqi != null) ...[
                Expanded(
                  child: _buildEnvironmentalStat(
                    icon: Iconsax.wind_2,
                    label: 'Air quality',
                    value: 'AQI $aqi',
                    color: _getAqiColor(aqi),
                  ),
                ),
              ],
              if (aqi != null && temperature != null)
                Container(
                  width: 1,
                  height: 40,
                  color: AppColors.border,
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                ),
              if (temperature != null) ...[
                Expanded(
                  child: _buildEnvironmentalStat(
                    icon: Iconsax.sun_1,
                    label: 'Temperature',
                    value: '${temperature.toInt()}°C',
                    color: _getTempColor(temperature),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    ),
  );
}


Widget _buildEnvironmentalStat({
  required IconData icon,
  required String label,
  required String value,
  required Color color,
}) {
  return Column(
    children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(height: 4),
      Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        value,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    ],
  );
}

Color _getAqiColor(int aqi) {
  if (aqi <= 50) return Colors.green;
  if (aqi <= 100) return Colors.amber;
  if (aqi <= 150) return Colors.orange;
  return AppColors.error;
}

Color _getTempColor(double temp) {
  if (temp < 10) return Colors.blue;
  if (temp < 25) return Colors.green;
  if (temp < 35) return Colors.amber;
  return AppColors.error;
}

String _formatDateRange(String? start, String? end) {
  if (start == null) return 'No dates selected';
  try {
    final startDate = DateTime.parse(start);
    final formatter = DateFormat('MMM d, yyyy');
    if (end == null) return formatter.format(startDate);
    final endDate = DateTime.parse(end);
    return '${DateFormat('MMM d').format(startDate)} - ${formatter.format(endDate)}';
  } catch (e) {
    return 'Invalid date';
  }
}
}



class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool isSearching;
  final List<gp.PlaceSuggestion> suggestions;
  final ValueChanged<gp.PlaceSuggestion> onSuggestionTap;
  final VoidCallback onCancel;

  const _SearchBar({
    required this.controller,
    required this.onChanged,
    required this.isSearching,
    required this.suggestions,
    required this.onSuggestionTap,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.15),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    // 1. BACK BUTTON TO CANCEL SEARCH
                    IconButton(
                      tooltip: 'Back',
                      icon:  Icon(Icons.arrow_back, color: AppColors.textPrimary),
                      onPressed: onCancel,
                    ),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        onChanged: onChanged,
                        autofocus: true,
                        style:  TextStyle(
                          fontSize: 16,
                          color: AppColors.textPrimary,
                        ),
                        decoration:  InputDecoration(
                          hintText: 'Search places...',
                          hintStyle: TextStyle(
                            color: AppColors.textHint,
                            fontSize: 16,
                          ),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    if (isSearching)
                      const SizedBox(
                        width: 40,
                        height: 40,
                        child: Center(
                          child: SizedBox(
                            width: 20, 
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (controller.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear search',
                        icon:  Icon(Icons.close, color: AppColors.textSecondary),
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                        },
                      ),
                  ],
                ),
              ),
              
              // Suggestions list
              if (suggestions.isNotEmpty)
                Container(
                  constraints: const BoxConstraints(maxHeight: 300),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: AppColors.border.withValues(alpha: 0.3),
                      ),
                    ),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: suggestions.length,
                    itemBuilder: (context, index) {
                      final suggestion = suggestions[index];
                      final mainText = suggestion.primaryText;
                      final secondaryText = suggestion.secondaryText;
                      
                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => onSuggestionTap(suggestion),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child:  Icon(
                                    Iconsax.location,
                                    color: AppColors.primary,
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        mainText,
                                        style:  TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                          color: AppColors.textPrimary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (secondaryText.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          secondaryText,
                                          style:  TextStyle(
                                            fontSize: 13,
                                            color: AppColors.textSecondary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                 Icon(
                                  Icons.arrow_forward_ios,
                                  size: 14,
                                  color: AppColors.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        
        // Helper text
        if (controller.text.isEmpty && suggestions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(
                    Iconsax.info_circle,
                    color: AppColors.primary,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Search for a place, then select dates to add to your itinerary',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ItineraryListCard extends StatelessWidget {
  final List<Map<String, dynamic>> itinerary;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDelete;
  final ValueChanged<int> onTap;
  final VoidCallback? onRefreshScores; // NEW
  final bool isRefreshing; // NEW

  const _ItineraryListCard({
    required this.itinerary,
    required this.onEdit,
    required this.onDelete,
    required this.onTap,
    this.onRefreshScores, // NEW
    this.isRefreshing = false, // NEW
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.5,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag Handle
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Your Itinerary",
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "${itinerary.length} destination${itinerary.length != 1 ? 's' : ''}",
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                
                // Refresh Button (NEW)
                if (onRefreshScores != null)
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: IconButton(
                      onPressed: isRefreshing ? null : onRefreshScores,
                      icon: isRefreshing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.refresh, color: AppColors.primary),
                      tooltip: 'Refresh safety scores',
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),

          // List content
          Flexible(
            child: itinerary.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(40.0),
                    child: Column(
                      children: [
                        Icon(Iconsax.map_1, size: 64, color: AppColors.border),
                        const SizedBox(height: 16),
                        const Text(
                          "Your journey starts here.",
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "Tap 'Add Place' above to search for destinations.",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.textHint),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    shrinkWrap: true,
                    itemCount: itinerary.length,
                    itemBuilder: (context, index) {
                      final dest = itinerary[index];
                      final isLast = index == itinerary.length - 1;
                      final hasDate = dest['date_range_start'] != null;
                      final safetyScore = (dest['safety_score'] as num?)?.round();

                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Timeline Logic
                            SizedBox(
                              width: 30,
                              child: Column(
                                children: [
                                  if (index != 0)
                                    Container(width: 2, height: 15, color: AppColors.border)
                                  else
                                    const SizedBox(height: 15),

                                  // Dot
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: hasDate ? AppColors.primary : AppColors.surface,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: hasDate ? AppColors.primary : AppColors.warning,
                                        width: 2,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        "${index + 1}",
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: hasDate ? Colors.white : AppColors.warning,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Bottom line
                                  Expanded(
                                    child: isLast
                                        ? const SizedBox()
                                        : Container(width: 2, color: AppColors.border),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),

                            // Card Content
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: InkWell(
                                  onTap: () => onTap(index),
                                  borderRadius: BorderRadius.circular(16),
                                  child: Opacity(
                                    opacity: tripPhaseOf(dest['date_range_start'], dest['date_range_end']) == TripPhase.past
                                        ? 0.6
                                        : 1,
                                    child: Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: AppColors.surfaceVariant,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(color: AppColors.border),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      dest['name'] ?? 'Unknown',
                                                      style: const TextStyle(
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 15,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                    const SizedBox(height: 4),
                                                    Row(
                                                      children: [
                                                        Icon(
                                                          Iconsax.calendar_1,
                                                          size: 12,
                                                          color: hasDate
                                                              ? AppColors.primary
                                                              : AppColors.warning,
                                                        ),
                                                        const SizedBox(width: 4),
                                                        Text(
                                                          hasDate
                                                              ? '${_formatDate(dest['date_range_start'])} · ${tripPhaseOf(dest['date_range_start'], dest['date_range_end']).label}'
                                                              : 'No date',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: AppColors.textSecondary,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            
                                            // Safety Score Badge (NEW)
                                            if (safetyScore != null) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _getSafetyColor(safetyScore)
                                                      .withValues(alpha: 0.15),
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(
                                                    color: _getSafetyColor(safetyScore)
                                                        .withValues(alpha: 0.3),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Container(
                                                      width: 8,
                                                      height: 8,
                                                      decoration: BoxDecoration(
                                                        color: _getSafetyColor(safetyScore),
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      '$safetyScore',
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.bold,
                                                        color: _getSafetyColor(safetyScore),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        
                                        // Action Buttons
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          children: [
                                            IconButton(
                                              icon: const Icon(Iconsax.edit, size: 18),
                                              color: AppColors.textHint,
                                              onPressed: () => onEdit(index),
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(),
                                            ),
                                            const SizedBox(width: 8),
                                            IconButton(
                                              icon: const Icon(Iconsax.trash, size: 18),
                                              color: AppColors.error,
                                              onPressed: () => onDelete(index),
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _formatDate(String? start) {
    if (start == null) return '';
    try {
      return DateFormat('MMM d').format(DateTime.parse(start));
    } catch (e) {
      return '';
    }
  }
  
  Color _getSafetyColor(int score) {
    if (score >= 85) return Colors.green;
    if (score >= 70) return Colors.amber;
    if (score >= 50) return Colors.orange;
    return AppColors.error;
  }
}

class _PlaceDetailCard extends StatelessWidget {
  final PlaceDetails place;
  final VoidCallback onClose;
  final VoidCallback onAddToItinerary;
  const _PlaceDetailCard({
    required this.place,
    required this.onClose,
    required this.onAddToItinerary,
  });
  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 120),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 20),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child:  Icon(Iconsax.location, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        place.name,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (place.rating != null)
                        Row(
                          children: [
                            const Icon(
                              Icons.star,
                              color: Colors.amber,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              place.rating.toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close)),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              place.vicinity,
              style:  TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onAddToItinerary,
                icon: const Icon(Iconsax.add_circle, size: 18),
                label: const Text('Add to Itinerary'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// class _DestinationDetailCard extends StatelessWidget {
//   final Map<String, dynamic> destination;
//   final int index;
//   final VoidCallback onClose;
//   final VoidCallback onEdit;
//   final VoidCallback onDelete; // Added callback

//   const _DestinationDetailCard({
//     required this.destination,
//     required this.index,
//     required this.onClose,
//     required this.onEdit,
//     required this.onDelete, // Required
//   });

//   @override
//   Widget build(BuildContext context) {
//   final hasDate = destination['date_range_start'] != null;
//   final safetyScore = destination['safety_score'] as int?;
//   final safetyCategory = destination['safety_category'] as String?;
//   final safetyEmoji = destination['safety_emoji'] as String?;
//   final currentAqi = destination['current_aqi'] as int?;
//   final currentTemp = destination['current_temperature'] as double?;

//   return Container(
//     padding: const EdgeInsets.all(24),
//     decoration: BoxDecoration(
//       color: AppColors.surface,
//       borderRadius: BorderRadius.circular(24),
//       boxShadow: [
//         BoxShadow(
//           color: Colors.black.withValues(alpha: 0.1),
//           blurRadius: 30,
//           offset: const Offset(0, 10),
//         ),
//       ],
//     ),
//     child: Column(
//       mainAxisSize: MainAxisSize.min,
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         // Header Row
//         Row(
//           children: [
//             Container(
//               width: 46,
//               height: 46,
//               decoration: BoxDecoration(
//                 color: hasDate ? AppColors.primary : AppColors.warning,
//                 shape: BoxShape.circle,
//                 boxShadow: [
//                   BoxShadow(
//                     color: (hasDate ? AppColors.primary : AppColors.warning)
//                         .withValues(alpha: 0.4),
//                     blurRadius: 10,
//                     offset: const Offset(0, 4),
//                   ),
//                 ],
//               ),
//               child: Center(
//                 child: Text(
//                   '${index + 1}',
//                   style: const TextStyle(
//                     fontWeight: FontWeight.bold,
//                     fontSize: 18,
//                     color: Colors.white,
//                   ),
//                 ),
//               ),
//             ),
//             const SizedBox(width: 16),
//             Expanded(
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.start,
//                 children: [
//                   Text(
//                     destination['name'] ?? 'Destination',
//                     style: TextStyle(
//                       fontSize: 18,
//                       fontWeight: FontWeight.w800,
//                       color: AppColors.textPrimary,
//                     ),
//                   ),
//                   if (destination['city'] != null)
//                     Text(
//                       destination['city'],
//                       style: TextStyle(
//                         color: AppColors.textSecondary,
//                         fontSize: 13,
//                       ),
//                     ),
//                 ],
//               ),
//             ),
//             IconButton(
//               onPressed: onClose,
//               style: IconButton.styleFrom(
//                 backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
//                 padding: const EdgeInsets.all(8),
//               ),
//               icon: const Icon(Icons.close, size: 20),
//             ),
//           ],
//         ),
//         const SizedBox(height: 20),

//         // SAFETY SCORE SECTION (NEW)
//         if (safetyScore != null) _buildSafetyScoreSection(
//           score: safetyScore,
//           category: safetyCategory ?? 'Unknown',
//           emoji: safetyEmoji ?? '⚪',
//           aqi: currentAqi,
//           temperature: currentTemp,
//         ),

//         const SizedBox(height: 16),

//         // Dates Info
//         Container(
//           padding: const EdgeInsets.all(16),
//           decoration: BoxDecoration(
//             color: hasDate
//                 ? AppColors.primary.withValues(alpha: 0.05)
//                 : AppColors.warning.withValues(alpha: 0.05),
//             borderRadius: BorderRadius.circular(16),
//             border: Border.all(
//               color: hasDate
//                   ? AppColors.primary.withValues(alpha: 0.1)
//                   : AppColors.warning.withValues(alpha: 0.1),
//             ),
//           ),
//           child: Row(
//             children: [
//               Icon(
//                 Iconsax.calendar_1,
//                 color: hasDate ? AppColors.primary : AppColors.warning,
//               ),
//               const SizedBox(width: 12),
//               Expanded(
//                 child: Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   children: [
//                     Text(
//                       hasDate ? 'Scheduled visit' : 'Dates not set',
//                       style: TextStyle(
//                         color: hasDate ? AppColors.primary : AppColors.warning,
//                         fontSize: 11,
//                         fontWeight: FontWeight.bold,
//                       ),
//                     ),
//                     const SizedBox(height: 2),
//                     Text(
//                       _formatDateRange(
//                         destination['date_range_start'],
//                         destination['date_range_end'],
//                       ),
//                       style: const TextStyle(
//                         fontWeight: FontWeight.w600,
//                         fontSize: 14,
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ],
//           ),
//         ),
//         const SizedBox(height: 20),

//         // Action Buttons Row
//         Row(
//           children: [
//             // Refresh Safety Score Button (NEW)
//             Expanded(
//               child: OutlinedButton.icon(
//                 onPressed: _isRefreshingSafety ? null : _refreshSafetyScores,
//                 icon: _isRefreshingSafety
//                     ? const SizedBox(
//                         width: 16,
//                         height: 16,
//                         child: CircularProgressIndicator(strokeWidth: 2),
//                       )
//                     : const Icon(Icons.refresh, size: 18),
//                 label: const Text('Refresh all'),
//                 style: OutlinedButton.styleFrom(
//                   foregroundColor: AppColors.primary,
//                   side: BorderSide(color: AppColors.primary),
//                   padding: const EdgeInsets.symmetric(vertical: 14),
//                   shape: RoundedRectangleBorder(
//                     borderRadius: BorderRadius.circular(12),
//                   ),
//                 ),
//               ),
//             ),
//             const SizedBox(width: 8),
            
//             // Edit Button
//             Expanded(
//               child: ElevatedButton.icon(
//                 onPressed: onEdit,
//                 icon: const Icon(Iconsax.edit_2, size: 18),
//                 label: const Text('Edit'),
//                 style: ElevatedButton.styleFrom(
//                   backgroundColor: AppColors.primary,
//                   foregroundColor: Colors.white,
//                   padding: const EdgeInsets.symmetric(vertical: 14),
//                   elevation: 0,
//                   shape: RoundedRectangleBorder(
//                     borderRadius: BorderRadius.circular(12),
//                   ),
//                 ),
//               ),
//             ),
//             const SizedBox(width: 8),

//             // Delete Button
//             Container(
//               decoration: BoxDecoration(
//                 color: AppColors.error.withValues(alpha: 0.1),
//                 borderRadius: BorderRadius.circular(12),
//               ),
//               child: IconButton(
//                 onPressed: onDelete,
//                 icon: const Icon(Iconsax.trash, color: AppColors.error),
//                 padding: const EdgeInsets.all(14),
//                 tooltip: 'Delete',
//               ),
//             ),
//           ],
//         ),
//       ],
//     ),
//   );
// }


// Widget _buildSafetyScoreSection({
//   required int score,
//   required String category,
//   required String emoji,
//   int? aqi,
//   double? temperature,
// }) {
//   // Determine colors based on score
//   Color scoreColor;
//   Color bgColor;
//   Color borderColor;
  
//   if (score >= 85) {
//     scoreColor = Colors.green;
//     bgColor = Colors.green.withValues(alpha: 0.1);
//     borderColor = Colors.green.withValues(alpha: 0.3);
//   } else if (score >= 70) {
//     scoreColor = Colors.amber;
//     bgColor = Colors.amber.withValues(alpha: 0.1);
//     borderColor = Colors.amber.withValues(alpha: 0.3);
//   } else if (score >= 50) {
//     scoreColor = Colors.orange;
//     bgColor = Colors.orange.withValues(alpha: 0.1);
//     borderColor = Colors.orange.withValues(alpha: 0.3);
//   } else {
//     scoreColor = AppColors.error;
//     bgColor = AppColors.error.withValues(alpha: 0.1);
//     borderColor = AppColors.error.withValues(alpha: 0.3);
//   }

//   return Container(
//     padding: const EdgeInsets.all(16),
//     decoration: BoxDecoration(
//       color: bgColor,
//       borderRadius: BorderRadius.circular(16),
//       border: Border.all(color: borderColor, width: 2),
//     ),
//     child: Column(
//       children: [
//         // Score Display
//         Row(
//           children: [
//             // Score Circle
//             Container(
//               width: 60,
//               height: 60,
//               decoration: BoxDecoration(
//                 color: scoreColor.withValues(alpha: 0.2),
//                 shape: BoxShape.circle,
//               ),
//               child: Center(
//                 child: Text(
//                   emoji,
//                   style: const TextStyle(fontSize: 28),
//                 ),
//               ),
//             ),
//             const SizedBox(width: 16),
            
//             // Score Details
//             Expanded(
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.start,
//                 children: [
//                   Row(
//                     children: [
//                       Text(
//                         'Safety score',
//                         style: TextStyle(
//                           fontSize: 12,
//                           color: AppColors.textSecondary,
//                           fontWeight: FontWeight.w500,
//                         ),
//                       ),
//                       const SizedBox(width: 8),
//                       Container(
//                         padding: const EdgeInsets.symmetric(
//                           horizontal: 8,
//                           vertical: 2,
//                         ),
//                         decoration: BoxDecoration(
//                           color: scoreColor.withValues(alpha: 0.2),
//                           borderRadius: BorderRadius.circular(8),
//                         ),
//                         child: Text(
//                           category.toUpperCase(),
//                           style: TextStyle(
//                             fontSize: 10,
//                             fontWeight: FontWeight.bold,
//                             color: scoreColor,
//                           ),
//                         ),
//                       ),
//                     ],
//                   ),
//                   const SizedBox(height: 4),
//                   Text(
//                     '$score / 100',
//                     style: TextStyle(
//                       fontSize: 24,
//                       fontWeight: FontWeight.bold,
//                       color: scoreColor,
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ],
//         ),
        
//         // Environmental Data
//         if (aqi != null || temperature != null) ...[
//           const SizedBox(height: 12),
//           const Divider(height: 1),
//           const SizedBox(height: 12),
          
//           Row(
//             children: [
//               if (aqi != null) ...[
//                 Expanded(
//                   child: _buildEnvironmentalStat(
//                     icon: Iconsax.wind_2,
//                     label: 'Air quality',
//                     value: 'AQI $aqi',
//                     color: _getAqiColor(aqi),
//                   ),
//                 ),
//               ],
//               if (aqi != null && temperature != null)
//                 Container(
//                   width: 1,
//                   height: 40,
//                   color: AppColors.border,
//                   margin: const EdgeInsets.symmetric(horizontal: 12),
//                 ),
//               if (temperature != null) ...[
//                 Expanded(
//                   child: _buildEnvironmentalStat(
//                     icon: Iconsax.sun_1,
//                     label: 'Temperature',
//                     value: '${temperature.toInt()}°C',
//                     color: _getTempColor(temperature),
//                   ),
//                 ),
//               ],
//             ],
//           ),
//         ],
//       ],
//     ),
//   );
// }


// Widget _buildEnvironmentalStat({
//   required IconData icon,
//   required String label,
//   required String value,
//   required Color color,
// }) {
//   return Column(
//     children: [
//       Icon(icon, size: 20, color: color),
//       const SizedBox(height: 4),
//       Text(
//         label,
//         style: TextStyle(
//           fontSize: 10,
//           color: AppColors.textSecondary,
//         ),
//       ),
//       const SizedBox(height: 2),
//       Text(
//         value,
//         style: TextStyle(
//           fontSize: 14,
//           fontWeight: FontWeight.bold,
//           color: color,
//         ),
//       ),
//     ],
//   );
// }

// Color _getAqiColor(int aqi) {
//   if (aqi <= 50) return Colors.green;
//   if (aqi <= 100) return Colors.amber;
//   if (aqi <= 150) return Colors.orange;
//   return AppColors.error;
// }

// Color _getTempColor(double temp) {
//   if (temp < 10) return Colors.blue;
//   if (temp < 25) return Colors.green;
//   if (temp < 35) return Colors.amber;
//   return AppColors.error;
// }

// String _formatDateRange(String? start, String? end) {
//   if (start == null) return 'No dates selected';
//   try {
//     final startDate = DateTime.parse(start);
//     final formatter = DateFormat('MMM d, yyyy');
//     if (end == null) return formatter.format(startDate);
//     final endDate = DateTime.parse(end);
//     return '${DateFormat('MMM d').format(startDate)} - ${formatter.format(endDate)}';
//   } catch (e) {
//     return 'Invalid date';
//   }
// }
  
//   // Keep your existing _formatDateRange method inside the class or globally
//   // String _formatDateRange(String? start, String? end) {
//   //   if (start == null) return 'No dates selected';
//   //   try {
//   //     final startDate = DateTime.parse(start);
//   //     final formatter = DateFormat('MMM d, yyyy');
//   //     if (end == null) return formatter.format(startDate);
//   //     final endDate = DateTime.parse(end);
//   //     return '${DateFormat('MMM d').format(startDate)} - ${formatter.format(endDate)}';
//   //   } catch (e) {
//   //     return 'Invalid date';
//   //   }
//   // }
// }

class _FilterSheet extends StatelessWidget {
  final Set<PlaceFilter> activeFilters;
  final ValueChanged<PlaceFilter> onToggle;
  const _FilterSheet({required this.activeFilters, required this.onToggle});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration:  BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Show on Map',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              _FilterChip(
                filter: PlaceFilter.hotels,
                label: 'Hotels',
                icon: Iconsax.building,
                isActive: activeFilters.contains(PlaceFilter.hotels),
                onTap: () => onToggle(PlaceFilter.hotels),
              ),
              _FilterChip(
                filter: PlaceFilter.restaurants,
                label: 'Restaurants',
                icon: Iconsax.cup,
                isActive: activeFilters.contains(PlaceFilter.restaurants),
                onTap: () => onToggle(PlaceFilter.restaurants),
              ),
              _FilterChip(
                filter: PlaceFilter.attractions,
                label: 'Attractions',
                icon: Iconsax.camera,
                isActive: activeFilters.contains(PlaceFilter.attractions),
                onTap: () => onToggle(PlaceFilter.attractions),
              ),
              _FilterChip(
                filter: PlaceFilter.hospitals,
                label: 'Hospitals',
                icon: Iconsax.hospital,
                isActive: activeFilters.contains(PlaceFilter.hospitals),
                onTap: () => onToggle(PlaceFilter.hospitals),
              ),
            ],
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final PlaceFilter filter;
  final String label;
  final IconData icon;
  final bool isActive;
  final VoidCallback onTap;
  const _FilterChip({
    required this.filter,
    required this.label,
    required this.icon,
    required this.isActive,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final color = _getColor();
    return FilterChip(
      label: Text(label),
      avatar: Icon(icon, color: isActive ? Colors.white : color, size: 18),
      selected: isActive,
      onSelected: (_) => onTap(),
      selectedColor: color,
      checkmarkColor: Colors.white,
      labelStyle: TextStyle(
        color: isActive ? Colors.white : AppColors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      backgroundColor: AppColors.surfaceVariant,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  }

  Color _getColor() {
    switch (filter) {
      case PlaceFilter.hotels:
        return AppColors.primary;
      case PlaceFilter.restaurants:
        return AppColors.success;
      case PlaceFilter.attractions:
        return AppColors.warning;
      case PlaceFilter.hospitals:
        return AppColors.error;
    }
  }
}

class _EditDestinationSheet extends StatefulWidget {
  final Map<String, dynamic> destination;
  const _EditDestinationSheet({required this.destination});
  @override
  State<_EditDestinationSheet> createState() => _EditDestinationSheetState();
}

class _EditDestinationSheetState extends State<_EditDestinationSheet> {
  late TextEditingController _nameController;
  DateTime? _startDate;
  DateTime? _endDate;
  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.destination['name']);
    if (widget.destination['date_range_start'] != null) {
      _startDate = DateTime.parse(widget.destination['date_range_start']);
    }
    if (widget.destination['date_range_end'] != null) {
      _endDate = DateTime.parse(widget.destination['date_range_end']);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _selectDateRange() async {
    final range = await pickTripDates(
      context,
      initial: _startDate != null && _endDate != null
          ? DateTimeRange(start: _startDate!, end: _endDate!)
          : null,
    );
    if (range != null) {
      setState(() {
        _startDate = range.start;
        _endDate = range.end;
      });
    }
  }

  void _save() {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a name')));
      return;
    }
    Navigator.pop(context, {
      'name': _nameController.text.trim(),
      'date_range_start': _startDate?.toIso8601String(),
      'date_range_end': _endDate?.toIso8601String(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        left: 24,
        right: 24,
        top: 20,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Edit destination',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),
          TextField(
  controller: _nameController,
  decoration: InputDecoration(
    labelText: 'Destination name',
    labelStyle: TextStyle(color: AppColors.textSecondary), // ADDED
    prefixIcon: const Icon(Iconsax.location),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AppColors.border), // ADDED
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AppColors.border), // ADDED
    ),
  ),
  style: TextStyle(color: AppColors.textPrimary), // ADDED
),
          const SizedBox(height: 16),
          InkWell(
            onTap: _selectDateRange,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                   Icon(Iconsax.calendar, color: AppColors.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _startDate != null
                          ? '${DateFormat('MMM d, yyyy').format(_startDate!)} - ${DateFormat('MMM d, yyyy').format(_endDate ?? _startDate!)}'
                          : 'Select dates',
                      style: TextStyle(
                        color:
                            _startDate != null
                                ? AppColors.textPrimary
                                : AppColors.textHint,
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_forward_ios, size: 16),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.onPrimary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'Save Changes',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
// ============================================================================
// GEOFENCE DETAIL CARD
// ============================================================================

class _GeofenceDetailCard extends StatelessWidget {
  final Map<String, dynamic> geofence;
  final double? distanceMeters; // to the zone's edge, negative = inside
  final VoidCallback onClose;

  const _GeofenceDetailCard({required this.geofence, required this.onClose, this.distanceMeters});

  @override
  Widget build(BuildContext context) {
    final alert = HomeAlert.fromRow(geofence);
    final level = alertLevelOfRisk(geofence['risk_level']);
    final authority = alert?.fromAuthority ?? false;
    final (Color color, IconData icon, String label) = switch (level) {
      AlertLevel.high => (AppColors.error, Iconsax.danger, 'High'),
      AlertLevel.medium => (AppColors.warning, Iconsax.warning_2, 'Medium'),
      AlertLevel.low => (AppColors.info, Iconsax.info_circle, 'Low'),
    };
    final title = alert?.title ?? (geofence['title'] as String? ?? 'Danger zone');
    final city = (geofence['city'] as String?) ?? '';
    final details = alert?.summary ?? '';
    final severity = (((geofence['severity_score'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0)).toDouble();
    final radius = (geofence['radius'] as num?)?.toInt();

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 30, offset: const Offset(0, 10))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
                    Text('${city.isEmpty ? '' : '$city • '}$label risk${authority ? ' • Authority' : ''}',
                        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: onClose,
                icon: const Icon(Icons.close),
                style: IconButton.styleFrom(backgroundColor: AppColors.surfaceVariant),
              ),
            ],
          ),
          if (distanceMeters != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Iconsax.routing, size: 18, color: color),
                const SizedBox(width: 8),
                Text(
                  distanceMeters! <= 0
                      ? 'You are inside this zone'
                      : distanceMeters! < 1000
                          ? 'You are ${distanceMeters!.round()} m from this zone'
                          : 'You are ${(distanceMeters! / 1000).toStringAsFixed(1)} km from this zone',
                  style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600, fontSize: 14),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (!authority)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: 0.3), width: 2),
              ),
              child: Row(
                children: [
                  CircularProgressIndicator(
                    value: severity,
                    backgroundColor: color.withValues(alpha: 0.2),
                    valueColor: AlwaysStoppedAnimation(color),
                    strokeWidth: 6,
                  ),
                  const SizedBox(width: 16),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Severity score',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 4),
                      Text('${(severity * 100).round()}%',
                          style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(authority ? 'Details' : 'Why this zone was created',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppColors.surfaceVariant, borderRadius: BorderRadius.circular(12)),
              child: Text(details, style: TextStyle(color: AppColors.textPrimary, fontSize: 14, height: 1.5)),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              if (radius != null && radius > 0) _meta(Iconsax.radar_2, 'About $radius m around the spot'),
              if (alert?.issued != null) _meta(Iconsax.clock, 'Issued ${_ago(alert!.issued!)}'),
              if (alert?.expires != null) _meta(Iconsax.timer_1, 'Until ${DateFormat('d MMM, HH:mm').format(alert!.expires!.toLocal())}'),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onClose,
              style: FilledButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Got it'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        ],
      );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.isNegative || d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }
}

class _LayersLoadingPill extends StatelessWidget {
  const _LayersLoadingPill({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Loading your trip and risk zones',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// A small pill button for a floating bar: an icon and a short word, as tall as a chip (36 dp) with a
/// 48 dp touch target.
class _BarPill extends StatelessWidget {
  const _BarPill({required this.icon, required this.label, required this.onTap, this.tonal = false, this.semanticLabel});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool tonal;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = tonal ? scheme.secondaryContainer : scheme.primary;
    final fg = tonal ? scheme.onSecondaryContainer : scheme.onPrimary;
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        // widthFactor 1: in the bar's Row the width is unbounded, and a plain Center would ask for all of it.
        child: Center(
          widthFactor: 1,
          child: Material(
            color: bg,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 14, 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "See the zones as they will be": now, in 3 hours, tonight, tomorrow morning. Zones v2 change
/// with the time of day (a market that is risky after dark, a rally from 4 pm).
class _ZoneTimeChips extends StatelessWidget {
  const _ZoneTimeChips({required this.selected, required this.onSelected});

  final DateTime? selected;
  final ValueChanged<DateTime?> onSelected;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final options = <(String, DateTime?)>[
      ('Now', null),
      ('In 3 hours', now.add(const Duration(hours: 3))),
      if (now.hour < 21) ('Tonight', today.add(const Duration(hours: 22))),
      ('Tomorrow 9 am', today.add(const Duration(days: 1, hours: 9))),
    ];
    final scheme = Theme.of(context).colorScheme;
    bool isSelected(DateTime? t) {
      final s = selected;
      if (t == null || s == null) return t == s;
      return (t.difference(s).inMinutes).abs() < 90;
    }

    return Material(
      color: scheme.surface.withValues(alpha: 0.96),
      elevation: 2,
      shadowColor: const Color(0x33000000),
      borderRadius: AppRadii.pillAll,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, right: 4),
                child: Icon(Iconsax.clock, size: 14, color: AppColors.textSecondary),
              ),
              for (final (label, t) in options)
                Semantics(
                  button: true,
                  selected: isSelected(t),
                  label: 'Show zones ${label.toLowerCase()}',
                  child: InkWell(
                    borderRadius: AppRadii.pillAll,
                    onTap: () => onSelected(t),
                    child: AnimatedContainer(
                      duration: AppMotion.short,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected(t) ? AppColors.primary : Colors.transparent,
                        borderRadius: AppRadii.pillAll,
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isSelected(t) ? AppColors.onPrimary : AppColors.textPrimary,
                        ),
                      ),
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


/// The way chosen in chat, on the map: where to, time and distance, whether it passes risk zones, and
/// "Go" (Google Maps along this way). Closing it takes the line off the map.
class _ShownRouteChip extends StatelessWidget {
  const _ShownRouteChip({required this.route, required this.onClose});

  final ShownRoute route;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = route.clear ? AppColors.success : AppColors.warning;
    final zones = route.zones == 0
        ? 'no risk zones'
        : '${route.zones} zone${route.zones == 1 ? '' : 's'} on the way';
    return Material(
      color: scheme.surface,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
              child: Icon(route.clear ? Iconsax.shield_tick : Iconsax.routing, size: 18, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${route.label} to ${route.destination.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${route.minutes} min · ${route.km.toStringAsFixed(route.km < 10 ? 1 : 0)} km · $zones',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: () => unawaited(route.openInMaps()), child: const Text('Go')),
            IconButton(
              tooltip: 'Close route',
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
