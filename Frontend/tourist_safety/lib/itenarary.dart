// lib/itinerary.dart
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:tourist_safety/core/net/restore_hub.dart';
import 'package:tourist_safety/core/places/places_client.dart';
import 'package:tourist_safety/utils/trip_dates.dart';
import 'package:uuid/uuid.dart';
// import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:tourist_safety/app/screen_tour.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/widgets/marker_icons.dart';
import 'package:tourist_safety/widgets/trip_dates_sheet.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';

// Data model for a destination
class TripDestination {
  final String id;
  String name;
  LatLng latLng;
  DateTimeRange? dateRange;
  String? city;
  String? placeId;

  TripDestination({
    required this.id,
    required this.name,
    required this.latLng,
    this.dateRange,
    this.city,
    this.placeId,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'latitude': latLng.latitude,
      'longitude': latLng.longitude,
      'date_range_start': dateRange?.start.toIso8601String(),
      'date_range_end': dateRange?.end.toIso8601String(),
      'city': city,
      'place_id': placeId,
      'is_ai_suggestion': false,
    };
  }

  factory TripDestination.fromJson(Map<String, dynamic> json) {
    return TripDestination(
      id: json['id'],
      name: json['name'],
      latLng: LatLng(
        (json['latitude'] as num).toDouble(),
        (json['longitude'] as num).toDouble(),
      ),
      dateRange:
          json['date_range_start'] != null && json['date_range_end'] != null
          ? DateTimeRange(
              start: DateTime.parse(json['date_range_start']),
              end: DateTime.parse(json['date_range_end']),
            )
          : null,
      city: json['city'],
      placeId: json['place_id'],
    );
  }
}

class TripItineraryScreen extends StatefulWidget {
  final VoidCallback onNext;
  final List<Map<String, dynamic>>? initialDestinations;
  final Function(List<Map<String, dynamic>>)? onDestinationsUpdated;

  const TripItineraryScreen({
    super.key,
    required this.onNext,
    this.initialDestinations,
    this.onDestinationsUpdated,
  });

  @override
  State<TripItineraryScreen> createState() => _TripItineraryScreenState();
}

class _TripItineraryScreenState extends State<TripItineraryScreen>
    with
        OnNetworkRestored<TripItineraryScreen>,
        ScreenTour<TripItineraryScreen> {
  @override
  void onNetworkRestored() => _loadInitialDestinations();
  GoogleMapController? _mapController;
  bool _aiSuggestionsEnabled = true;
  final PlacesClient _places = PlacesClient.shared;
  String _placesSession = const Uuid().v4();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = [];
  bool _isSearchFocused = false;
  final List<TripDestination> _destinations = [];
  String? _editingDestinationId;
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};
  String? _mapStyle;
  final GlobalKey _topPanelKey = GlobalKey();
  final GlobalKey _bottomPanelKey = GlobalKey();
  double _mapTopPadding = 0;
  double _mapBottomPadding = 0;
  final GlobalKey _tourSearch = GlobalKey();
  final GlobalKey _tourList = GlobalKey();
  final GlobalKey _tourAIToggle = GlobalKey();
  final GlobalKey _tourNextBtn = GlobalKey();
  // Loading states
  bool _isMapLoading = true;
  bool _isSearchLoading = false;
  bool _isAddingLocation = false;

  @override
  void initState() {
    super.initState();
    ThemeManager().addListener(_onThemeChanged);
    _initializeScreen();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 600));
      _maybeStartItineraryTour();
    });
  }

  Future<void> _initializeScreen() async {
    await _initializePlacesAPI();
    await _loadMapStyle();
    await _loadInitialDestinations();
    _setupListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateMapPadding());
  }

  Future<void> _initializePlacesAPI() async {}

  Future<void> _loadMapStyle() async {
    try {
      final isDarkMode = ThemeManager().isDarkMode;
      final stylePath = isDarkMode
          ? 'assets/map_style_dark.json'
          : 'assets/map_style.json';

      final style = await rootBundle.loadString(stylePath);
      if (!mounted) return;
      // GoogleMap(style:) applies it on the rebuild.
      setState(() {
        _mapStyle = style;
      });
    } catch (e) {
      debugPrint('Could not load map style: $e');
    }
  }

  Future<void> _loadInitialDestinations() async {
    if (widget.initialDestinations != null) {
      for (final destData in widget.initialDestinations!) {
        final destination = TripDestination.fromJson(destData);
        _destinations.add(destination);
      }
      setState(_sortDestinations);
      await _buildMarkersAndPolylines();
    }
  }

  void _setupListeners() {
    _searchFocusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _mapController?.dispose();
    _debounce?.cancel();
    ThemeManager().removeListener(_onThemeChanged);
    _searchController.dispose();
    _searchFocusNode.removeListener(_onFocusChange);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    _loadMapStyle();
  }

  void _updateMapPadding() {
    final RenderBox? topBox =
        _topPanelKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? bottomBox =
        _bottomPanelKey.currentContext?.findRenderObject() as RenderBox?;
    double newTopPadding = (topBox?.hasSize ?? false)
        ? topBox!.size.height
        : _mapTopPadding;
    double newBottomPadding = (bottomBox?.hasSize ?? false)
        ? bottomBox!.size.height
        : _mapBottomPadding;
    if (mounted &&
        (newTopPadding != _mapTopPadding ||
            newBottomPadding != _mapBottomPadding)) {
      setState(() {
        _mapTopPadding = newTopPadding;
        _mapBottomPadding = newBottomPadding;
      });
    }
  }

  List<TourStep> get _tourSteps => [
    TourStep(
      _tourSearch,
      title: 'Search for a place',
      body:
          'Type any city, landmark, or attraction here.\n\n'
          'For example: "Hawa Mahal", "Udaipur Lake", or '
          '"Jaipur airport".\n\n'
          'Pick from the suggestions that appear below. Saarthi '
          'suggests dates for it, and you can change them before '
          'it joins your trip, or any time after from its row.',
    ),
    TourStep(
      _tourAIToggle,
      title: 'Smart suggestions',
      body:
          'When this is on, Saarthi suggests hidden gems, '
          'must-see spots, and local tips along your route — '
          'tailored to your trip.\n\n'
          'Keep it on for a richer travel experience.',
    ),
    TourStep(
      _tourNextBtn,
      title: 'Ready to continue?',
      body:
          'Once you\'ve added at least one destination, tap '
          'this button to move to the next step.\n\n'
          'Saarthi then suggests popular attractions, '
          'restaurants, and safe routes along your journey.',
    ),
  ];

  Future<void> _maybeStartItineraryTour() async {
    final should = await TourService().shouldShow(TourService.itineraryTour);
    if (!should || !mounted) return;
    // The tour takes what is on screen; seen only once it has shown.
    if (!startTour(_tourSteps)) return;
    await TourService().markSeen(TourService.itineraryTour);
  }

  void _onFocusChange() {
    if (mounted && _isSearchFocused != _searchFocusNode.hasFocus) {
      setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
    }
  }

  Future<void> _buildMarkersAndPolylines() async {
    if (_destinations.isEmpty) {
      setState(() {
        _markers.clear();
        _polylines.clear();
      });
      return;
    }

    Set<Marker> newMarkers = {};
    List<LatLng> polylinePoints = [];

    // ✅ CHANGED: Use index loop to handle 1-25 logic
    for (int i = 0; i < _destinations.length; i++) {
      final dest = _destinations[i];
      final bool hasDate = dest.dateRange != null;

      final icon = await MarkerIcons.itinerary(context, i, hasDate: hasDate);
      if (!mounted) return;

      newMarkers.add(
        Marker(
          markerId: MarkerId(dest.id),
          position: dest.latLng,
          icon: icon,
          // ✅ CHANGED: Set Anchor to bottom center (0.5, 1.0) for pins
          anchor: const Offset(0.5, 1.0),
          infoWindow: InfoWindow(
            title: dest.name,
            snippet: dest.city ?? 'Unknown location',
          ),
          // Optional: Add tap handler to start editing this pin
          onTap: () => _startEditing(dest.id),
        ),
      );

      polylinePoints.add(dest.latLng);
    }

    Set<Polyline> newPolylines = {};
    if (polylinePoints.length > 1) {
      newPolylines.add(
        Polyline(
          polylineId: const PolylineId('trip_route'),
          color: AppColors.primary,
          width: 3,
          // Optional: Add dashed pattern if you want it to match map view screen exactly
          patterns: [PatternItem.dash(20), PatternItem.gap(10)],
          points: polylinePoints,
        ),
      );
    }

    if (mounted) {
      setState(() {
        _markers.clear();
        _markers.addAll(newMarkers);
        _polylines.clear();
        _polylines.addAll(newPolylines);
      });
    }

    await _zoomToFitDestinations();
  }

  Future<void> _zoomToFitDestinations() async {
    if (_mapController == null || _destinations.isEmpty) return;

    if (_destinations.length == 1) {
      await _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(_destinations.first.latLng, 14.0),
      );
    } else {
      LatLngBounds bounds = LatLngBounds(
        southwest: LatLng(
          _destinations
              .map((d) => d.latLng.latitude)
              .reduce((a, b) => a < b ? a : b),
          _destinations
              .map((d) => d.latLng.longitude)
              .reduce((a, b) => a < b ? a : b),
        ),
        northeast: LatLng(
          _destinations
              .map((d) => d.latLng.latitude)
              .reduce((a, b) => a > b ? a : b),
          _destinations
              .map((d) => d.latLng.longitude)
              .reduce((a, b) => a > b ? a : b),
        ),
      );
      await _mapController!.animateCamera(
        CameraUpdate.newLatLngBounds(bounds, 60.0),
      );
    }
  }

  void _onSearchChanged(String value) {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
    }

    _debounce = Timer(const Duration(milliseconds: 500), () async {
      if (value.isEmpty) {
        if (mounted) {
          setState(() {
            _suggestions = [];
            _isSearchLoading = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _isSearchLoading = true;
        });
      }

      try {
        final results = await _places.autocomplete(
          value,
          sessionToken: _placesSession,
        );

        if (!mounted) {
          return;
        }

        setState(() {
          _suggestions = results;
          _isSearchLoading = false;
        });
      } catch (e, st) {
        debugPrint('Search error: $e\n$st');
        if (mounted) {
          setState(() {
            _suggestions = [];
            _isSearchLoading = false;
          });
        }
        _showSnackBar(
          'Search failed. Check your connection or API key.',
          isError: true,
        );
      }
    });
  }

  Future<void> _addOrUpdateLocation(PlaceSuggestion suggestion) async {
    if (mounted) setState(() => _isAddingLocation = true);
    try {
      final place = await _places.details(
        suggestion.placeId,
        sessionToken: _placesSession,
      );
      _placesSession = const Uuid().v4(); // a session ends with a details call
      if (!mounted) return;
      if (place == null) {
        _showSnackBar('Could not load that place. Try another result.', isError: true);
        return;
      }

      final newLatLng = LatLng(place.latitude, place.longitude);
      final newName = place.name.isNotEmpty
          ? place.name
          : suggestion.primaryText;
      final editing = _editingDestinationId != null;
      DateTimeRange? dates;
      if (!editing) {
        // A new stop: ask when, with dates that fit the trip so far. Dismissing adds nothing.
        final choice = await showTripDatesSheet(
          context,
          place: newName,
          suggested: suggestTripDates(
            stops: [for (final d in _destinations) (city: d.city, dates: d.dateRange)],
            city: place.city,
          ),
        );
        if (!mounted || choice == null) return;
        dates = switch (choice) {
          Dated(:final range) => range,
          Undated() => null,
        };
      }

      setState(() {
        if (editing) {
          // Changing the place keeps its dates; they change from the row.
          final index = _destinations.indexWhere(
            (d) => d.id == _editingDestinationId,
          );
          if (index != -1) {
            _destinations[index]
              ..name = newName
              ..latLng = newLatLng
              ..city = place.city
              ..placeId =
                  suggestion.placeId; // the id stays: edits keep their row
          }
        } else {
          _destinations.add(
            TripDestination(
              id: const Uuid().v4(), // NOT the place id
              name: newName,
              latLng: newLatLng,
              dateRange: dates,
              city: place.city,
              placeId: suggestion.placeId,
            ),
          );
        }
        _sortDestinations();
      });
      _clearAndResetInputs();
      await _buildMarkersAndPolylines();
      _saveDestinations();
    } catch (e, st) {
      debugPrint('Error adding location: $e\n$st');
      _showSnackBar('Could not add the place. Try again.', isError: true);
    } finally {
      if (mounted) setState(() => _isAddingLocation = false);
    }
  }

  void _startEditing(String destinationId) {
    final destination = _destinations.firstWhere((d) => d.id == destinationId);
    setState(() {
      _editingDestinationId = destinationId;
      _searchController.text = destination.name;
      _searchFocusNode.requestFocus();
    });
  }

  void _clearAndResetInputs() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    if (mounted) {
      setState(() {
        _suggestions = [];
        _editingDestinationId = null;
        _isSearchFocused = false;
      });
    }
  }

  void _sortDestinations() {
    final sorted = sortByTripDates(_destinations, (d) => d.dateRange);
    _destinations
      ..clear()
      ..addAll(sorted);
  }

  /// A row's "Add dates" chip or its dates: pick, save at once, keep the list in date order.
  Future<void> _changeDates(String id) async {
    final destination = _destinations.firstWhere((d) => d.id == id);
    HapticFeedback.selectionClick();
    final picked = await pickTripDates(
      context,
      initial:
          destination.dateRange ??
          suggestTripDates(
            stops: [
              for (final d in _destinations)
                if (d.id != id) (city: d.city, dates: d.dateRange),
            ],
            city: destination.city,
          ),
      helpText: 'When will you be in ${destination.name}?',
    );
    if (picked == null || !mounted) return;
    setState(() {
      destination.dateRange = picked;
      _sortDestinations();
    });
    await _buildMarkersAndPolylines();
    _saveDestinations();
  }

  Future<void> _removeLocation(String id) async {
    setState(() {
      _destinations.removeWhere((dest) => dest.id == id);
      if (_editingDestinationId == id) _clearAndResetInputs();
    });
    await _buildMarkersAndPolylines();
    _saveDestinations();
  }

  void _saveDestinations() {
    if (widget.onDestinationsUpdated != null) {
      final destinationsData = _destinations
          .map((dest) => dest.toJson())
          .toList();
      widget.onDestinationsUpdated!(destinationsData);
    }
  }

  void _showSnackBar(String message, {required bool isError}) =>
      AppFeedback.show(
        context,
        message,
        kind: isError ? FeedbackKind.error : FeedbackKind.success,
      );

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateMapPadding());

    return PopScope(
      canPop: !_isSearchFocused,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isSearchFocused) _clearAndResetInputs();
      },
      child: Scaffold(
        body: Stack(
          children: [
            // Map with loading overlay (unchanged) ─────────────────────
            Stack(
              children: [
                GoogleMap(
                  style: _mapStyle,
                  padding: EdgeInsets.only(
                    top: _mapTopPadding,
                    bottom: _mapBottomPadding,
                  ),
                  onMapCreated: (GoogleMapController controller) async {
                    _mapController = controller;
                    await _buildMarkersAndPolylines();
                    setState(() => _isMapLoading = false);
                  },
                  initialCameraPosition: const CameraPosition(
                    target: LatLng(28.6139, 77.2090),
                    zoom: 4,
                  ),
                  markers: _markers,
                  polylines: _polylines,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  myLocationButtonEnabled: false,
                  onTap: (_) {
                    if (_isSearchFocused || _editingDestinationId != null) {
                      _clearAndResetInputs();
                    }
                  },
                ),
                if (_isMapLoading)
                  Container(
                    color: AppColors.background.withValues(alpha: 0.8),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircularProgressIndicator(
                            valueColor: AlwaysStoppedAnimation<Color>(
                              AppColors.primary,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Loading map...',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),

            // Top panel (step indicator): the app's top bar, which clears the status bar itself.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Column(
                key: _topPanelKey,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 300),
                    opacity: _isSearchFocused ? 0.0 : 1.0,
                    child: IgnorePointer(
                      ignoring: _isSearchFocused,
                      child: const RegistrationHeader(step: RegistrationSteps.itinerary),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom panel ─────────────────────────────────────────────
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: 16.0,
                    right: 16.0,
                    bottom: 16.0,
                  ),
                  child: Column(
                    key: _bottomPanelKey,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ── The search + date card ──────────────────────
                      _AddDestinationCard(
                        searchController: _searchController,
                        searchFocusNode: _searchFocusNode,
                        onSearchChanged: _onSearchChanged,
                        suggestions: _suggestions,
                        onSuggestionTap: _addOrUpdateLocation,
                        isEditing: _editingDestinationId != null,
                        onCancelEditing: _clearAndResetInputs,
                        isSearchLoading: _isSearchLoading,
                        isAddingLocation: _isAddingLocation,
                        // ↓ pass tour keys so the card can wrap them
                        tourSearchKey: _tourSearch,
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        transitionBuilder:
                            (Widget child, Animation<double> animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SizeTransition(
                                    sizeFactor: animation,
                                    alignment: AlignmentDirectional.topStart,
                                    child: child,
                                  ),
                                ),
                        child: !_isSearchFocused
                            ? Padding(
                                padding: const EdgeInsets.only(top: 12.0),
                                child: _ItineraryOverviewCard(
                                  destinations: _destinations,
                                  onRemoveDestination: _removeLocation,
                                  editingDestinationId: _editingDestinationId,
                                  onStartEditing: _startEditing,
                                  onChangeDates: _changeDates,
                                  aiSuggestionsEnabled: _aiSuggestionsEnabled,
                                  onAiToggle: (value) {
                                    setState(
                                      () => _aiSuggestionsEnabled = value,
                                    );
                                  },
                                  onNext: widget.onNext,
                                  // ↓ pass tour keys
                                  tourAIKey: _tourAIToggle,
                                  tourNextKey: _tourNextBtn,
                                  tourListKey: _tourList,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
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

// Add Destination Card
class _AddDestinationCard extends StatelessWidget {
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final ValueChanged<String> onSearchChanged;
  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion> onSuggestionTap;
  final bool isEditing;
  final VoidCallback onCancelEditing;
  final bool isSearchLoading;
  final bool isAddingLocation;
  final GlobalKey? tourSearchKey;
  const _AddDestinationCard({
    required this.searchController,
    required this.searchFocusNode,
    required this.onSearchChanged,
    required this.suggestions,
    required this.onSuggestionTap,
    required this.isEditing,
    required this.onCancelEditing,
    this.isSearchLoading = false,
    this.isAddingLocation = false,
    this.tourSearchKey,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          tourSearchKey != null
              ? KeyedSubtree(
                  key: tourSearchKey!,
                  child: _StyledTextField(
                    controller: searchController,
                    focusNode: searchFocusNode,
                    onChanged: onSearchChanged,
                    hint: isEditing
                        ? 'Update destination...'
                        : 'Add a destination...',
                    icon: Icons.location_on_outlined,
                    trailingIcon: isEditing ? Icons.close : null,
                    onTrailingIconTap: onCancelEditing,
                    isLoading: isAddingLocation,
                  ),
                )
              : _StyledTextField(
                  controller: searchController,
                  focusNode: searchFocusNode,
                  onChanged: onSearchChanged,
                  hint: isEditing
                      ? 'Update destination...'
                      : 'Add a destination...',
                  icon: Icons.location_on_outlined,
                  trailingIcon: isEditing ? Icons.close : null,
                  onTrailingIconTap: onCancelEditing,
                  isLoading: isAddingLocation,
                ),

          if (suggestions.isNotEmpty || isSearchLoading)
            _SuggestionsList(
              suggestions: suggestions,
              onTap: onSuggestionTap,
              isLoading: isSearchLoading,
            ),

        ],
      ),
    );
  }
}

// Itinerary Overview Card
class _ItineraryOverviewCard extends StatelessWidget {
  final List<TripDestination> destinations;
  final ValueChanged<String> onRemoveDestination;
  final String? editingDestinationId;
  final ValueChanged<String> onStartEditing;
  final ValueChanged<String> onChangeDates;
  final bool aiSuggestionsEnabled;
  final ValueChanged<bool> onAiToggle;
  final VoidCallback onNext;
  final GlobalKey? tourAIKey;
  final GlobalKey? tourNextKey;
  final GlobalKey? tourListKey;
  const _ItineraryOverviewCard({
    required this.destinations,
    required this.onRemoveDestination,
    this.editingDestinationId,
    required this.onStartEditing,
    required this.onChangeDates,
    required this.aiSuggestionsEnabled,
    required this.onAiToggle,
    required this.onNext,
    this.tourAIKey,
    this.tourNextKey,
    this.tourListKey,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (destinations.isNotEmpty) ...[
            _DestinationsList(
              destinations: destinations,
              onRemove: onRemoveDestination,
              onTap: onStartEditing,
              onDates: onChangeDates,
              editingId: editingDestinationId,
            ),
            const SizedBox(height: 8),
          ],
          if (destinations.isEmpty) const SizedBox(height: 4),
          tourAIKey != null
              ? KeyedSubtree(
                  key: tourAIKey!,
                  child: _AISuggestionsToggle(
                    isEnabled: aiSuggestionsEnabled,
                    onChanged: onAiToggle,
                  ),
                )
              : _AISuggestionsToggle(
                  isEnabled: aiSuggestionsEnabled,
                  onChanged: onAiToggle,
                ),
          const SizedBox(height: 12),
          tourNextKey != null
              ? KeyedSubtree(
                  key: tourNextKey!,
                  child: ElevatedButton(
                    onPressed: onNext,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 0,
                    ),
                    child: const Text(
                      'Next: AI Suggestions',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                )
              : ElevatedButton(
                  onPressed: onNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.success,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Next: AI Suggestions',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
        ],
      ),
    );
  }
}

// Styled Text Field
class _StyledTextField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String> onChanged;
  final String hint;
  final IconData icon;
  final IconData? trailingIcon;
  final VoidCallback? onTrailingIconTap;
  final bool isLoading;

  const _StyledTextField({
    required this.controller,
    this.focusNode,
    required this.onChanged,
    required this.hint,
    required this.icon,
    this.trailingIcon,
    this.onTrailingIconTap,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: TextFormField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        enabled: !isLoading,
        style: TextStyle(color: AppColors.textPrimary),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.textHint),
          prefixIcon: isLoading
              ? SizedBox(
                  width: 24,
                  height: 24,
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.primary,
                      ),
                    ),
                  ),
                )
              : Icon(icon, color: AppColors.textSecondary),
          suffixIcon: trailingIcon != null
              ? IconButton(
                  icon: Icon(trailingIcon, color: AppColors.textSecondary),
                  onPressed: onTrailingIconTap,
                )
              : null,
          filled: true,
          fillColor: AppColors.background,
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

// Suggestions List
class _SuggestionsList extends StatelessWidget {
  final List<PlaceSuggestion> suggestions;
  final ValueChanged<PlaceSuggestion> onTap;
  final bool isLoading;

  const _SuggestionsList({
    required this.suggestions,
    required this.onTap,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Container(
        height: 60,
        margin: const EdgeInsets.only(top: 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(AppColors.primary),
          ),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxHeight: 150),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: suggestions.length,
        itemBuilder: (context, index) {
          final suggestion = suggestions[index];
          return ListTile(
            leading: const Icon(Icons.location_pin, color: AppColors.success),
            title: Text(
              suggestion.primaryText,
              style: TextStyle(color: AppColors.textPrimary),
            ),
            subtitle: Text(
              suggestion.secondaryText,
              style: TextStyle(color: AppColors.textSecondary),
            ),
            onTap: () => onTap(suggestion),
          );
        },
      ),
    );
  }
}

// Destinations List
class _DestinationsList extends StatelessWidget {
  final List<TripDestination> destinations;
  final ValueChanged<String> onRemove;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onDates;
  final String? editingId;

  const _DestinationsList({
    required this.destinations,
    required this.onRemove,
    required this.onTap,
    required this.onDates,
    this.editingId,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 156),
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: destinations.length,
        itemBuilder: (context, index) {
          final destination = destinations[index];
          final isEditing = destination.id == editingId;

          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.0),
            child: Material(
              color: isEditing ? AppColors.success : AppColors.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: isEditing
                      ? AppColors.success.withValues(alpha: 0.5)
                      : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: InkWell(
                onTap: () => onTap(destination.id),
                borderRadius: BorderRadius.circular(12),
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  leading: Icon(
                    Icons.location_on,
                    color: isEditing ? Colors.white : AppColors.success,
                    size: 22,
                  ),
                  title: Text(
                    destination.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: isEditing ? Colors.white : AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _DatesChip(
                      dates: destination.dateRange,
                      onDark: isEditing,
                      onTap: () => onDates(destination.id),
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    icon: Icon(
                      Icons.remove_circle,
                      color: isEditing ? Colors.white70 : AppColors.border,
                    ),
                    onPressed: () => onRemove(destination.id),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A stop's dates, or "Add dates" when it has none; a tap picks them.
class _DatesChip extends StatelessWidget {
  const _DatesChip({required this.dates, required this.onTap, this.onDark = false});

  final DateTimeRange? dates;
  final VoidCallback onTap;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final r = dates;
    final color = onDark ? Colors.white : (r == null ? AppColors.primary : AppColors.textSecondary);
    final label = r == null ? 'Add dates' : formatTripDates(r);
    return Semantics(
      button: true,
      label: r == null ? 'Add dates' : 'Dates: $label. Tap to change.',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(r == null ? Icons.add_rounded : Icons.event_rounded, size: 14, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: r == null ? FontWeight.w700 : FontWeight.w500, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// AI Suggestions Toggle
class _AISuggestionsToggle extends StatelessWidget {
  final bool isEnabled;
  final ValueChanged<bool> onChanged;

  const _AISuggestionsToggle({
    required this.isEnabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Suggestions',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                'Receive smart recommendations',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Switch(value: isEnabled, onChanged: onChanged),
      ],
    );
  }
}

// Trip Progress Indicator
