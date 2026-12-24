// lib/core/places/places_client.dart   (REPLACES the existing file; public API is a superset)
//
// One client for every Places call in the app (Places API (New) over REST).
//  - the key comes from AppConfig (dart-define), never from source or assets
//  - Android package + cert headers are attached so the key can be locked to this app
//  - JSON bodies, so user input is never concatenated into a URL (no encoding bugs)
//  - autocomplete/details share a PlaceSession token: billed per session, not per keystroke
//  - photos: the key goes in a header and the app only ever sees the keyless, short-lived
//    photoUri, so no key ends up in Image.network URLs, image caches or logs.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../security/app_identity.dart';

typedef HeaderProvider = Future<Map<String, String>> Function();

/// One autocomplete session: reuse [token] for every keystroke, then call [end] once the
/// user picks a place and `details()` has been called with it.
class PlaceSession {
  String? _token;
  String get token => _token ??= const Uuid().v4();
  void end() => _token = null;
}

class PlacesClient {
  PlacesClient({
    required this.apiKey,
    http.Client? httpClient,
    this.regionCodes = const ['in'],
    HeaderProvider? appHeaders,
    this.timeout = const Duration(seconds: 15),
  })  : _http = httpClient ?? http.Client(),
        _appHeaders = appHeaders ?? AppIdentity.headers;

  /// App-wide instance. Use this instead of building clients with a key.
  static final PlacesClient shared = PlacesClient(apiKey: AppConfig.placesApiKey);

  static const _base = 'https://places.googleapis.com/v1';
  static const _detailsFields = 'id,displayName,formattedAddress,location,addressComponents';
  static const _nameFields = 'places.id,places.displayName,places.shortFormattedAddress,places.location,places.types';
  // rating moves a request to a pricier SKU than the other fields; drop it if you do not show stars.
  static const _summaryFields =
      'places.id,places.displayName,places.shortFormattedAddress,places.location,places.rating,places.types,places.photos';

  final String apiKey;
  final List<String> regionCodes;
  final Duration timeout;
  final http.Client _http;
  final HeaderProvider _appHeaders;
  final Map<String, _CachedUri> _photoCache = {};

  Future<Map<String, String>> _headers({String? fieldMask, bool json = true}) async {
    if (apiKey.isEmpty) throw PlacesException(0, 'PLACES_API_KEY is not configured');
    return {
      if (json) 'Content-Type': 'application/json',
      'X-Goog-Api-Key': apiKey,
      'X-Goog-FieldMask': ?fieldMask,
      ...await _appHeaders(),
    };
  }

  Future<List<PlaceSuggestion>> autocomplete(
    String input, {
    String? sessionToken,
    double? biasLat,
    double? biasLng,
    double biasRadiusMeters = 50000,
  }) async {
    final response = await _http
        .post(
          Uri.parse('$_base/places:autocomplete'),
          headers: await _headers(),
          body: jsonEncode({
            'input': input,
            if (regionCodes.isNotEmpty) 'includedRegionCodes': regionCodes,
            'sessionToken': ?sessionToken,
            if (biasLat != null && biasLng != null)
              'locationBias': {
                'circle': {
                  'center': {'latitude': biasLat, 'longitude': biasLng},
                  'radius': biasRadiusMeters.clamp(1, 50000),
                },
              },
          }),
        )
        .timeout(timeout);
    final json = _decode(response);
    final suggestions = (json['suggestions'] as List?) ?? const [];
    return [
      for (final s in suggestions)
        if (s is Map && s['placePrediction'] is Map)
          PlaceSuggestion.fromJson((s['placePrediction'] as Map).cast<String, dynamic>()),
    ];
  }

  /// Ends the autocomplete session when called with the same [sessionToken].
  Future<PlaceDetails?> details(String placeId, {String? sessionToken}) async {
    final uri = Uri.parse('$_base/places/$placeId').replace(queryParameters: {'sessionToken': ?sessionToken});
    final response = await _http.get(uri, headers: await _headers(fieldMask: _detailsFields, json: false)).timeout(timeout);
    final json = _decode(response);
    return json.isEmpty ? null : PlaceDetails.fromJson(json);
  }

  /// Text search, e.g. "tourist attractions in Jaipur"; around a point first when one is given.
  Future<List<PlaceSummary>> searchText(
    String textQuery, {
    String? includedType,
    int maxResults = 10,
    double? nearLat,
    double? nearLng,
  }) async {
    final response = await _http
        .post(
          Uri.parse('$_base/places:searchText'),
          headers: await _headers(fieldMask: _summaryFields),
          body: jsonEncode({
            'textQuery': textQuery,
            'includedType': ?includedType,
            'maxResultCount': maxResults.clamp(1, 20),
            if (regionCodes.isNotEmpty) 'regionCode': regionCodes.first.toUpperCase(),
            if (nearLat != null && nearLng != null)
              'locationBias': {
                'circle': {
                  'center': {'latitude': nearLat, 'longitude': nearLng},
                  'radius': 50000,
                },
              },
          }),
        )
        .timeout(timeout);
    return _summaries(_decode(response));
  }

  /// Nearby search with Places (New) types, e.g. ['lodging'], ['restaurant'], ['hospital']; without types, everything.
  /// [namesOnly] leaves out stars and photos (a cheaper request).
  Future<List<PlaceSummary>> searchNearby({
    required double latitude,
    required double longitude,
    List<String> includedTypes = const [],
    double radiusMeters = 5000,
    int maxResults = 20,
    bool namesOnly = false,
  }) async {
    final response = await _http
        .post(
          Uri.parse('$_base/places:searchNearby'),
          headers: await _headers(fieldMask: namesOnly ? _nameFields : _summaryFields),
          body: jsonEncode({
            if (includedTypes.isNotEmpty) 'includedTypes': includedTypes,
            'maxResultCount': maxResults.clamp(1, 20),
            'rankPreference': 'DISTANCE',
            'locationRestriction': {
              'circle': {
                'center': {'latitude': latitude, 'longitude': longitude},
                'radius': radiusMeters.clamp(1, 50000),
              },
            },
          }),
        )
        .timeout(timeout);
    return _summaries(_decode(response));
  }

  /// The photos Google has of a place, at most ten, the best first. Asking which there are costs next to nothing;
  /// [photoUri] is what is billed.
  Future<List<PlacePhoto>> photosOf(String placeId) async {
    final response = await _http
        .get(Uri.parse('$_base/places/$placeId'), headers: await _headers(fieldMask: 'photos', json: false))
        .timeout(timeout);
    return [
      for (final p in (_decode(response)['photos'] as List?) ?? const [])
        if (p is Map && p['name'] is String) PlacePhoto.fromJson(p.cast<String, dynamic>()),
    ];
  }

  /// Google's id of [name] when it is right at this point (within about [withinM]); null when nothing there is called so.
  Future<String?> idOf(String name, {required double lat, required double lng, double withinM = 500}) async {
    final up = withinM / 111320, side = up / math.max(0.2, math.cos(lat * math.pi / 180));
    final response = await _http
        .post(
          Uri.parse('$_base/places:searchText'),
          headers: await _headers(fieldMask: 'places.id'),
          body: jsonEncode({
            'textQuery': name,
            'maxResultCount': 1,
            'locationRestriction': {
              'rectangle': {
                'low': {'latitude': lat - up, 'longitude': lng - side},
                'high': {'latitude': lat + up, 'longitude': lng + side},
              },
            },
          }),
        )
        .timeout(timeout);
    final first = ((_decode(response)['places'] as List?) ?? const []).firstOrNull;
    return first is Map ? first['id'] as String? : null;
  }

  /// A displayable image URL for a photo resource name (`places/…/photos/…`), or null.
  /// The URL is short-lived and carries no API key. Names expire: fetch them fresh.
  Future<String?> photoUri(String photoName, {int maxWidthPx = 600}) async {
    final hit = _photoCache[photoName];
    if (hit != null && DateTime.now().isBefore(hit.until)) return hit.uri;
    try {
      final uri = Uri.parse('$_base/$photoName/media').replace(
        queryParameters: {'maxWidthPx': '${maxWidthPx.clamp(1, 4800)}', 'skipHttpRedirect': 'true'},
      );
      final response = await _http.get(uri, headers: await _headers(json: false)).timeout(timeout);
      if (response.statusCode != 200) return null;
      var photoUri = (jsonDecode(response.body) as Map)['photoUri'] as String?;
      if (photoUri == null || photoUri.isEmpty) return null;
      if (photoUri.startsWith('//')) photoUri = 'https:$photoUri';
      if (_photoCache.length > 120) _photoCache.clear();
      _photoCache[photoName] = _CachedUri(photoUri, DateTime.now().add(const Duration(minutes: 20)));
      return photoUri;
    } catch (_) {
      return null;
    }
  }

  List<PlaceSummary> _summaries(Map<String, dynamic> json) => [
        for (final p in (json['places'] as List?) ?? const [])
          if (p is Map) PlaceSummary.fromJson(p.cast<String, dynamic>()),
      ];

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode != 200) {
      var message = 'HTTP ${response.statusCode}';
      try {
        message = ((jsonDecode(response.body) as Map)['error'] as Map)['message'] as String? ?? message;
      } catch (_) {}
      throw PlacesException(response.statusCode, message);
    }
    if (response.body.trim().isEmpty) return const {};
    return (jsonDecode(response.body) as Map).cast<String, dynamic>();
  }

  void close() => _http.close();
}

/// A photo of a place. [name] is Google's word for it and expires: it is never stored.
class PlacePhoto {
  const PlacePhoto({required this.name, this.by, this.byLink, this.page});

  factory PlacePhoto.fromJson(Map<String, dynamic> json) {
    final by = ((json['authorAttributions'] as List?) ?? const []).whereType<Map<String, Object?>>().firstOrNull;
    final link = by?['uri'] as String?;
    return PlacePhoto(
      name: json['name'] as String,
      by: by?['displayName'] as String?,
      byLink: link == null || !link.startsWith('//') ? link : 'https:$link',
      page: json['googleMapsUri'] as String?,
    );
  }

  final String name;

  /// Who took it, and their page. Google asks for the name wherever the photo shows.
  final String? by;
  final String? byLink;

  /// The photo itself on Google Maps: people must always be able to get there from here.
  final String? page;
}

class _CachedUri {
  const _CachedUri(this.uri, this.until);
  final String uri;
  final DateTime until;
}

class PlacesException implements Exception {
  PlacesException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'PlacesException($statusCode): $message';
}

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.primaryText,
    required this.secondaryText,
    required this.fullText,
  });

  factory PlaceSuggestion.fromJson(Map<String, dynamic> json) {
    String text(Object? node) => node is Map ? (node['text'] as String? ?? '') : '';
    final structured = (json['structuredFormat'] as Map?) ?? const {};
    final full = text(json['text']);
    final main = text(structured['mainText']);
    return PlaceSuggestion(
      placeId: json['placeId'] as String? ?? '',
      primaryText: main.isNotEmpty ? main : full,
      secondaryText: text(structured['secondaryText']),
      fullText: full,
    );
  }

  final String placeId;
  final String primaryText;
  final String secondaryText;
  final String fullText;
}

/// A search result (text or nearby search).
class PlaceSummary {
  const PlaceSummary({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.address,
    this.rating,
    this.types = const [],
    this.photoNames = const [],
  });

  factory PlaceSummary.fromJson(Map<String, dynamic> json) {
    final location = (json['location'] as Map?) ?? const {};
    return PlaceSummary(
      id: json['id'] as String? ?? '',
      name: ((json['displayName'] as Map?)?['text'] as String?) ?? '',
      address: json['shortFormattedAddress'] as String?,
      latitude: (location['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (location['longitude'] as num?)?.toDouble() ?? 0,
      rating: (json['rating'] as num?)?.toDouble(),
      types: ((json['types'] as List?) ?? const []).whereType<String>().toList(),
      photoNames: [
        for (final p in (json['photos'] as List?) ?? const [])
          if (p is Map && p['name'] is String) p['name'] as String,
      ],
    );
  }

  final String id;
  final String name;
  final String? address;
  final double latitude;
  final double longitude;
  final double? rating;
  final List<String> types;

  /// Resource names; turn one into an image with [PlacesClient.photoUri].
  final List<String> photoNames;
}

class PlaceDetails {
  const PlaceDetails({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.formattedAddress,
    this.city,
  });

  factory PlaceDetails.fromJson(Map<String, dynamic> json) {
    final location = (json['location'] as Map?) ?? const {};
    return PlaceDetails(
      id: json['id'] as String? ?? '',
      name: ((json['displayName'] as Map?)?['text'] as String?) ?? '',
      latitude: (location['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (location['longitude'] as num?)?.toDouble() ?? 0,
      formattedAddress: json['formattedAddress'] as String?,
      city: _cityFrom(json['addressComponents']),
    );
  }

  /// Locality wins anywhere in the list; the district is only a fallback.
  static String? _cityFrom(Object? components) {
    String? district;
    for (final c in (components as List?) ?? const []) {
      if (c is! Map) continue;
      final types = ((c['types'] as List?) ?? const []).whereType<String>();
      final name = c['longText'] as String?;
      if (types.contains('locality')) return name;
      if (district == null && types.contains('administrative_area_level_2')) district = name;
    }
    return district;
  }

  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final String? formattedAddress;
  final String? city;
}
