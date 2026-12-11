// lib/screens/auth/ai_suggestions_with_dates_screen.dart
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_card_swiper/flutter_card_swiper.dart';
import 'package:tourist_safety/core/places/places_client.dart';
import 'package:tourist_safety/models/suggestion_model.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/utils/trip_dates.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/screens/auth/registration_chrome.dart';
import 'package:uuid/uuid.dart';
import 'dart:math';
import 'package:tourist_safety/widgets/trip_dates_sheet.dart';

class AiSuggestionsWithDatesScreen extends StatefulWidget {
  final VoidCallback onNext;
  final List<Map<String, dynamic>> itineraryDestinations;
  final Function(List<Map<String, dynamic>>) onDestinationsUpdated;

  const AiSuggestionsWithDatesScreen({
    Key? key,
    required this.onNext,
    required this.itineraryDestinations,
    required this.onDestinationsUpdated,
  }) : super(key: key);

  @override
  State<AiSuggestionsWithDatesScreen> createState() => _AiSuggestionsWithDatesScreenState();
}

class _AiSuggestionsWithDatesScreenState extends State<AiSuggestionsWithDatesScreen> {
  final CardSwiperController _swiperController = CardSwiperController();
  final PlacesClient _places = PlacesClient.shared;
  
  List<SuggestionModel> _suggestions = [];
  final List<SuggestionModel> _addedSuggestions = [];
  bool _isLoading = true;
  String? _errorMessage;
  bool _dateSheetOpen = false;
  bool _acceptNextRightSwipe = false;
  bool _advanced = false;

  void _next() {
    if (_advanced) return;
    _advanced = true;
    widget.onNext();
  }


  @override
  void initState() {
    super.initState();
    _loadAISuggestions();
  }

  @override
  void dispose() {
    _swiperController.dispose();
    super.dispose();
  }

  Future<void> _loadAISuggestions() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final cities = _citiesByVisitDate();
      if (cities.isEmpty) {
        setState(() {
          _suggestions = _getFallbackSuggestions();
          _isLoading = false;
        });
        return;
      }

      // The 3 cities you visit soonest (not 3 random ones), fetched in parallel.
      final perCity = await Future.wait(cities.take(3).map((city) async {
        try {
          final found = await _places.searchText(
            'tourist attractions in $city',
            includedType: 'tourist_attraction',
            maxResults: 6,
          );
          return await _toSuggestions(found, city);
        } catch (e) {
          debugPrint('Error fetching suggestions for $city: $e');
          return <SuggestionModel>[];
        }
      }));

      // One from each city in turn, so one big city cannot crowd out the others.
      final merged = <SuggestionModel>[];
      for (var i = 0; i < 3; i++) {
        for (final list in perCity) {
          if (i < list.length) merged.add(list[i]);
        }
      }
      final fresh = _filterExistingPlaces(merged).take(8).toList();
      setState(() {
        _suggestions = fresh.isEmpty ? _getFallbackSuggestions() : fresh;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to load suggestions. Please check your connection.';
        _suggestions = _getFallbackSuggestions();
        _isLoading = false;
      });
    }
  }

  /// Cities of the itinerary, soonest upcoming visit first (undated last). Deterministic.
  List<String> _citiesByVisitDate() {
    final soonest = <String, DateTime>{};
    for (final d in widget.itineraryDestinations) {
      final phase = tripPhaseOf(d['date_range_start'], d['date_range_end']);
      if (phase == TripPhase.past) continue;
      var city = (d['city'] as String?)?.trim();
      if (city == null || city.isEmpty) {
        final parts = ((d['name'] as String?) ?? '').split(',');
        city = parts.length > 1 ? parts.last.trim() : null;
      }
      if (city == null || city.isEmpty) continue;
      final start = DateTime.tryParse('${d['date_range_start'] ?? ''}') ?? DateTime(9999);
      final known = soonest[city];
      if (known == null || start.isBefore(known)) soonest[city] = start;
    }
    final cities = soonest.keys.toList()..sort((a, b) => soonest[a]!.compareTo(soonest[b]!));
    return cities;
  }

  Future<List<SuggestionModel>> _toSuggestions(List<PlaceSummary> places, String city) async {
    Future<SuggestionModel> convert(PlaceSummary p) async {
      var imageUrl = '';
      if (p.photoNames.isNotEmpty) {
        final uri = await _places.photoUri(p.photoNames.first, maxWidthPx: 800);
        if (uri != null) imageUrl = uri;
      }
      return SuggestionModel(
        imageUrl: imageUrl,
        title: p.name,
        description: _generateDescription(p.name, city, p.rating ?? 0, p.types),
        placeId: p.id,
        city: city,
        latitude: p.latitude,
        longitude: p.longitude,
        rating: p.rating,
      );
    }

    return Future.wait(places.take(3).map(convert));
  }

  String _generateDescription(String name, String city, double rating, List types) {
    final typesList = types.cast<String>();
    String baseDesc = 'A popular destination in $city';
    
    if (rating > 4.2) {
      baseDesc = 'A highly-rated attraction in $city';
    } else if (rating > 3.8) {
      baseDesc = 'A well-reviewed spot in $city';
    }

    if (typesList.contains('museum')) {
      return '$baseDesc. Perfect for history and culture enthusiasts.';
    } else if (typesList.contains('park')) {
      return '$baseDesc. Great for outdoor activities and enjoying nature.';
    } else if (typesList.contains('church') || typesList.contains('hindu_temple') || typesList.contains('mosque')) {
      return '$baseDesc. A spiritual and architectural marvel.';
    } else if (typesList.contains('shopping_mall')) {
      return '$baseDesc. Ideal for shopping and dining experiences.';
    } else {
      return '$baseDesc. A must-visit location for travelers.';
    }
  }

  List<SuggestionModel> _filterExistingPlaces(List<SuggestionModel> suggestions) {
    final existingPlaceIds = widget.itineraryDestinations
        .map((dest) => dest['place_id'] as String?)
        .where((id) => id != null)
        .toSet();

    return suggestions.where((s) => !existingPlaceIds.contains(s.placeId)).toList();
  }

  List<SuggestionModel> _getFallbackSuggestions() {
    return [
      SuggestionModel(
        imageUrl: '',
        title: 'Local Cultural Center',
        description: 'Discover the rich heritage and traditions of the region.',
      ),
      SuggestionModel(
        imageUrl: '',
        title: 'Historic Market',
        description: 'Experience local life and shop for authentic souvenirs.',
      ),
    ];
  }

  bool _onSwipe(int previousIndex, int? currentIndex, CardSwiperDirection direction) {
    if (direction == CardSwiperDirection.right && previousIndex < _suggestions.length) {
      if (_acceptNextRightSwipe) {
        // The swipe we triggered ourselves after the user picked dates.
        _acceptNextRightSwipe = false;
        _dateSheetOpen = false;
        return true;
      }
      if (_dateSheetOpen) return false; // sheet already open: ignore further swipes
      _dateSheetOpen = true;
      _showDateSelector(_suggestions[previousIndex], previousIndex);
      return false; // the card stays until dates are confirmed
    }
    return true;
  }

  Future<void> _showDateSelector(SuggestionModel suggestion, int index) async {
    // A swipe right means "add with these dates": undated is not offered here.
    final choice = await showTripDatesSheet(
      context,
      place: suggestion.title,
      suggested: suggestTripDates(
        stops: [
          for (final d in widget.itineraryDestinations)
            (
              city: d['city'] as String?,
              dates: d['date_range_start'] != null && d['date_range_end'] != null
                  ? DateTimeRange(
                      start: DateTime.parse(d['date_range_start'] as String),
                      end: DateTime.parse(d['date_range_end'] as String),
                    )
                  : null,
            ),
        ],
        city: suggestion.city,
      ),
      allowUndated: false,
    );
    if (!mounted) return;
    final result = choice is Dated ? choice.range : null;
    if (result == null) {
      _dateSheetOpen = false; // cancelled: nothing was swiped, so nothing to undo
      return;
    }
    _addToItinerary(suggestion, result);
    _acceptNextRightSwipe = true;
    _swiperController.swipe(CardSwiperDirection.right);
  }


   void _addToItinerary(SuggestionModel suggestion, DateTimeRange dateRange) {
    final newDestination = {
      'id': const Uuid().v4(),
      'name': suggestion.title,
      'latitude': suggestion.latitude ?? 0.0,
      'longitude': suggestion.longitude ?? 0.0,
      'city': suggestion.city,
      'place_id': suggestion.placeId,
      'is_ai_suggestion': true,
      'date_range_start': dateRange.start.toIso8601String(),
      'date_range_end': dateRange.end.toIso8601String(),
    };

    final updatedDestinations = List<Map<String, dynamic>>.from(widget.itineraryDestinations);

    // Duplicate prevention:
    final alreadyExists = updatedDestinations.any((d) {
      final existingPlaceId = d['place_id'] as String?;
      if (existingPlaceId != null && suggestion.placeId != null) {
        return existingPlaceId == suggestion.placeId;
      }
      // fallback: check by name + city if place_id not present
      return d['name'] == suggestion.title && d['city'] == suggestion.city;
    });

    if (alreadyExists) {
      AppFeedback.error(context, '${suggestion.title} is already in your itinerary.');
      return;
    }

    // Insert after other destinations in same city
    int insertIndex = updatedDestinations.lastIndexWhere((d) => d['city'] == suggestion.city) + 1;
    if (insertIndex <= 0) {
      insertIndex = updatedDestinations.length;
    }

    updatedDestinations.insert(insertIndex, newDestination);
    widget.onDestinationsUpdated(sortByTripDates(updatedDestinations, (d) {
      final start = DateTime.tryParse('${d['date_range_start'] ?? ''}');
      final end = DateTime.tryParse('${d['date_range_end'] ?? ''}');
      return start != null && end != null ? DateTimeRange(start: start, end: end) : null;
    }));

    setState(() {
      _addedSuggestions.add(suggestion);
    });

    AppFeedback.success(context, '${suggestion.title} added to your itinerary!');
  }


  void _onEnd() {
    AppFeedback.info(context, 'All suggestions viewed!');

    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) _next();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: RegistrationAction(label: 'Next: health & emergency', onPressed: _next),
      body: Stack(
        children: [
          SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(24.0, RegistrationHeader.inset(context) - MediaQuery.paddingOf(context).top, 24.0, 24.0),
              child: Column(
                children: [
                   Text(
                    'AI Travel Suggestions',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                   Text(
                    'Swipe right to add with dates, left to skip',
                    style: TextStyle(
                      fontSize: 14,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  
                  Expanded(
                    child: _isLoading
                        ?  Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircularProgressIndicator(
                                  valueColor: AlwaysStoppedAnimation<Color>(AppColors.primary),
                                ),
                                SizedBox(height: 16),
                                Text(
                                  'Finding amazing places for you...',
                                  style: TextStyle(color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          )
                        : _suggestions.isEmpty
                            ?  Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.explore_off_outlined, size: 64, color: AppColors.textHint),
                                    SizedBox(height: 16),
                                    Text(
                                      'No new suggestions found',
                                      style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Column(
                                children: [
                                  Expanded(
                                    child: CardSwiper(
                                      controller: _swiperController,
                                      cardsCount: _suggestions.length,
                                      onSwipe: _onSwipe,
                                      onEnd: _onEnd,
                                      padding: const EdgeInsets.symmetric(vertical: 20.0),
                                      backCardOffset: const Offset(0, 30),
                                      numberOfCardsDisplayed: min(3, _suggestions.length),
                                      cardBuilder: (context, index, horizontal, vertical) {
                                        return _buildSuggestionCard(_suggestions[index]);
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                    children: [
                                      _buildActionButton(
                                        icon: Icons.close,
                                        label: 'Skip',
                                        color: AppColors.error,
                                        onTap: () => _swiperController.swipe(CardSwiperDirection.left),
                                      ),
                                      _buildActionButton(
                                        icon: Icons.check,
                                        label: 'Add',
                                        color: AppColors.success,
                                        onTap: () => _swiperController.swipe(CardSwiperDirection.right),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                  ),
                  
                ],
              ),
            ),
          ),
          
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: RegistrationHeader(step: RegistrationSteps.suggestions),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionCard(SuggestionModel suggestion) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha:0.08),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Expanded(
            flex: 5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                suggestion.imageUrl.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: suggestion.imageUrl,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Center(child: CircularProgressIndicator(color: AppColors.primary)),
                        errorWidget: (_, __, ___) => _photoPlaceholder(),
                      )
                    : _photoPlaceholder(),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha:0.1),
                        Colors.black.withValues(alpha:0.6),
                      ],
                      stops: const [0.6, 0.8, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),
          
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      suggestion.title,
                      style:  TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      suggestion.description,
                      style:  TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (suggestion.rating != null && suggestion.rating! > 0)
                      Row(
                        children: [
                          const Icon(Icons.star_rate_rounded, color: Colors.amber, size: 20),
                          const SizedBox(width: 4),
                          Text(
                            suggestion.rating!.toStringAsFixed(1),
                            style:  TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoPlaceholder() => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.primary.withValues(alpha: 0.35), AppColors.primary.withValues(alpha: 0.1)],
          ),
        ),
        child: Center(child: Icon(Icons.landscape_rounded, size: 56, color: AppColors.primary.withValues(alpha: 0.6))),
      );

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(50),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha:0.1), blurRadius: 10)
              ],
              border: Border.all(color: color.withValues(alpha:0.5), width: 1.5)
            ),
            child: Icon(icon, color: color, size: 28),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
      ],
    );
  }
}
