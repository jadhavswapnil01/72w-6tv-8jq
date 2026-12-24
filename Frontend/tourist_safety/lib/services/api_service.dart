// lib/services/api_service.dart
// REFACTORED: All methods from GroupApiOperations extension have been
// merged into the ApiService class to remove duplication and ambiguity.

import 'package:tourist_safety/app/auth_state.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:battery_plus/battery_plus.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/config/app_config.dart';
import 'package:tourist_safety/core/session/session_manager.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:tourist_safety/features/mesh/mesh_keys_sync.dart';
import 'package:tourist_safety/features/people/group_photos.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/core/session/session_cleanup.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/core/net/missing_endpoint.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  final DatabaseService _db = DatabaseService();

  /// From --dart-define API_BASE_URL (see AppConfig). No hard-coded fallback host.
  String get baseUrl => AppConfig.apiBase;

  bool get _isNgrok => AppConfig.apiBaseUrl.contains('ngrok');

  // Single-flight token refresh (see _authToken). Becomes false if the server has no /auth/refresh.
  Future<void>? _refreshing;
  static final _refreshEndpoint = MissingEndpoint();

  // Global navigation key for automatic logout
  static GlobalKey<NavigatorState>? navigatorKey;

  Future<Map<String, String>> getHeaders({bool includeAuth = false}) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (_isNgrok) 'ngrok-skip-browser-warning': 'true',
    };

    if (includeAuth) {
      final token = await _authToken();
      if (token != null) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    return headers;
  }

  /// The valid token, refreshed in the background when under a quarter of its life (max 6 h) is left,
  /// and awaited when under 5 minutes are left. Needs `POST /auth/refresh` on the server;
  /// without it this falls back to the existing token behaviour.
  Future<String?> _authToken() async {
    final rec = await _db.currentTokenRecord();
    if (rec == null) return null;
    if (_refreshEndpoint.worthAsking) {
      final left = rec.expiresAt.difference(DateTime.now());
      final quarter = rec.lifetime ~/ 4;
      final threshold = quarter < const Duration(hours: 6) ? quarter : const Duration(hours: 6);
      if (left <= threshold) {
        _refreshing ??= _refreshSession().whenComplete(() => _refreshing = null);
        if (left < const Duration(minutes: 5)) {
          await _refreshing;
        }
      }
    }
    return (await _db.currentTokenRecord())?.accessToken ?? rec.accessToken;
  }

  /// Never throws.
  Future<void> _refreshSession() async {
    try {
      final rec = await _db.currentTokenRecord();
      if (rec == null) return;
      final response = await http
          .post(
            Uri.parse('$baseUrl/auth/refresh'),
            headers: {...await getHeaders(), 'Authorization': 'Bearer ${rec.accessToken}'},
          )
          .timeout(const Duration(seconds: 15));
      if (_refreshEndpoint.missingIn(response)) return;
      if (response.statusCode == 401) {
        unawaited(AuthState.instance.sessionExpired());
        return;
      }
      if (response.statusCode != 200) return;
      final data = json.decode(response.body) as Map<String, dynamic>;
      final access = data['access_token'] as String?;
      if (access == null) return;
      final tokenId = (data['token_id'] as String?) ?? rec.tokenId;
      await _db.saveAuthToken(
        tokenId: tokenId,
        accessToken: access,
        tokenType: data['token_type'] ?? 'bearer',
        expiresIn: data['expires_in'] ?? 86400,
      );
      await SaarthiCore.configure(CoreConfig(baseUrl: baseUrl, authToken: access, userId: tokenId));
    } catch (e) {
      debugPrint('[auth] refresh failed: $e');
    }
  }

  DateTime? _lastClockSync;

  /// Gives the native core the server's clock (HTTP Date header, 1 s resolution): SOS timestamps
  /// then stay valid even when the phone's own clock is wrong.
  void _learnServerTime(http.Response response) {
    final header = response.headers['date'];
    if (header == null) return;
    final now = DateTime.now();
    final last = _lastClockSync;
    if (last != null && now.difference(last) < const Duration(minutes: 10)) return;
    try {
      final server = HttpDate.parse(header);
      _lastClockSync = now;
      unawaited(SaarthiCore.setServerTime(server.millisecondsSinceEpoch).catchError((Object _) {}));
    } catch (_) {
      // not a usable date: ignore
    }
  }

  Future<dynamic> _handleResponse(http.Response response) async {
    _learnServerTime(response);
    if (response.headers.containsKey('ngrok-error-code')) {
      throw ApiException('Saarthi is unreachable right now. Your saved data is safe; try again shortly.', 503);
    }
    final rawBody = response.body;
    dynamic data;
    var jsonOk = true;
    if (rawBody.trim().isNotEmpty) {
      try {
        data = json.decode(rawBody);
      } catch (_) {
        jsonOk = false;
        if (kDebugMode) debugPrint('[api] non-JSON ${response.statusCode} (${rawBody.length} bytes)');
      }
    }

    if (response.statusCode < 400) {
      if (!jsonOk) throw ApiException('The server sent an unexpected response.', response.statusCode);
      return data;
    }

    if (response.statusCode == 401) {
      _redirectToLogin();
      throw ApiException('Session expired. Please login again.', 401);
    }

    var errorMessage = 'Request failed (${response.statusCode}).';
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is String) {
        errorMessage = detail;
      } else if (detail is List && detail.isNotEmpty) {
        try {
          final first = detail.first as Map<String, dynamic>;
          errorMessage = '${(first['loc'] as List).last}: ${first['msg']}';
        } catch (_) {
          errorMessage = 'Some details need another look. Check them and try again.';
        }
      } else {
        errorMessage = (data['message'] as String?) ?? errorMessage;
      }
    }
    throw ApiException(errorMessage, response.statusCode);
  }


// --- Safety Score Endpoints ---
Future<Map<String, dynamic>> calculateSafetyScore({
  required double latitude,
  required double longitude,
}) async {
  final url = Uri.parse('$baseUrl/safety-scores/calculate');
  final headers = await getHeaders(includeAuth: true);

  final response = await http.post(
    url,
    headers: headers,
    body: json.encode({
      'latitude': latitude,
      'longitude': longitude,
    }),
  );

  return await _handleResponse(response);
}


// --- Geofencing Endpoints ---

Future<List<Map<String, dynamic>>> getGeofencesByCities(List<String> cities) async {
  final url = Uri.parse('$baseUrl/geofencing/by-cities').replace(queryParameters: {'cities': cities.join(',')});
  final headers = await getHeaders(includeAuth: true);

  final response = await http.get(url, headers: headers);
  final data = await _handleResponse(response);

  if (data is List) {
    return List<Map<String, dynamic>>.from(data);
  }
  // Throwing (not returning []) keeps a bad answer from being read as "the zones are gone",
  // which would make the caller's reconcile step delete every cached zone.
  throw const FormatException('geofencing/by-cities: unexpected response shape');
}

/// Danger zones within [radiusKm] of a point. Needs `GET /geofencing/nearby` on the server;
/// without it this throws an [ApiException] with status 404/405/422 and callers (ZoneSync) fall back to the city.
Future<List<Map<String, dynamic>>> getGeofencesNear(double lat, double lng, {double radiusKm = 25}) async {
  final url = Uri.parse('$baseUrl/geofencing/nearby').replace(
    queryParameters: {'lat': '$lat', 'lng': '$lng', 'radius_km': '$radiusKm'},
  );
  final headers = await getHeaders(includeAuth: true);
  final response = await http.get(url, headers: headers).timeout(const Duration(seconds: 20));
  final data = await _handleResponse(response);
  if (data is List) return List<Map<String, dynamic>>.from(data);
  if (data is Map && data['geofences'] is List) return List<Map<String, dynamic>>.from(data['geofences'] as List);
  return <Map<String, dynamic>>[];
}

/// Danger zones within the given query points (`POST /geofencing/nearby`), and what is only good to know there (categories
/// `past` and `note`, see HomeAlert.goodToKnow).
Future<List<Map<String, dynamic>>> getGeofencesNearby(
  List<Map<String, dynamic>> points,
) async {
  if (points.isEmpty) return const [];
  final url = Uri.parse('$baseUrl/geofencing/nearby');
  final headers = await getHeaders(includeAuth: true);
  final response = await http
      .post(
        url,
        headers: headers,
        body: json.encode({'points': points, 'past': true, 'notes': true}),
      )
      .timeout(const Duration(seconds: 20));
  final data = await _handleResponse(response);
  if (data is List) return List<Map<String, dynamic>>.from(data);
  if (data is Map && data['geofences'] is List) {
    return List<Map<String, dynamic>>.from(data['geofences'] as List);
  }
  throw const FormatException('geofencing/nearby: unexpected response shape');
}

Future<Map<String, dynamic>> getGeofenceDetails(int geofenceId) async {
  final url = Uri.parse('$baseUrl/geofencing/$geofenceId');
  final headers = await getHeaders(includeAuth: true);

  final response = await http.get(url, headers: headers);
  return await _handleResponse(response);
}

Future<Map<String, dynamic>> recalculateAllSafetyScores() async {
  final url = Uri.parse('$baseUrl/itinerary/recalculate-safety-scores');
  final headers = await getHeaders(includeAuth: true);

  final response = await http.post(url, headers: headers);
  return await _handleResponse(response);
}

Future<Map<String, dynamic>> getMyHealthProfile() async {
  final url = Uri.parse('$baseUrl/safety-scores/my-health-profile');
  final headers = await getHeaders(includeAuth: true);

  final response = await http.get(url, headers: headers);
  return await _handleResponse(response);
}


  Future<Map<String, dynamic>> uploadProfilePhoto(File photoFile) async {
  final url = Uri.parse('$baseUrl/auth/upload-profile-photo');
  
  final request = http.MultipartRequest('POST', url);
  
  // Add auth header
  final token = await _db.getValidAuthToken();
  if (token != null) {
    request.headers['Authorization'] = 'Bearer $token';
  }
  
  // Add photo file
  request.files.add(
    await http.MultipartFile.fromPath(
      'photo',
      photoFile.path,
      filename: 'profile_photo.jpg',
    ),
  );
  
  final streamedResponse = await request.send();
  final response = await http.Response.fromStream(streamedResponse);
  
  return await _handleResponse(response);
}

  // --- Itinerary Management Endpoints ---
  
  Future<Map<String, dynamic>> getItineraryDestinations() async {
    final url = Uri.parse('$baseUrl/itinerary/destinations');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> addItineraryDestination({
    required String name,
    required double latitude,
    required double longitude,
    String? dateRangeStart,
    String? dateRangeEnd,
    String? city,
    String? placeId,
    bool isAiSuggestion = false,
  }) async {
    final url = Uri.parse('$baseUrl/itinerary/destinations');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({
        'name': name,
        'latitude': latitude,
        'longitude': longitude,
        'date_range_start': dateRangeStart,
        'date_range_end': dateRangeEnd,
        'city': city,
        'place_id': placeId,
        'is_ai_suggestion': isAiSuggestion,
      }),
    );

    return await _handleResponse(response);
  }

Future<Map<String, dynamic>> updateItineraryDestination({
    required String destinationId,
    String? name,
    double? latitude,
    double? longitude,
    String? dateRangeStart,
    String? dateRangeEnd,
    String? city,
    int? orderIndex,
  }) async {
    final url = Uri.parse('$baseUrl/itinerary/destinations/$destinationId');
    final headers = await getHeaders(includeAuth: true);

    final body = <String, dynamic>{
      'id': destinationId, // <--- CRITICAL FIX: Server model requires ID in body
    };
    
    if (name != null) body['name'] = name;
    if (latitude != null) body['latitude'] = latitude;
    if (longitude != null) body['longitude'] = longitude;
    if (dateRangeStart != null) body['date_range_start'] = dateRangeStart;
    if (dateRangeEnd != null) body['date_range_end'] = dateRangeEnd;
    if (city != null) body['city'] = city;
    if (orderIndex != null) body['order_index'] = orderIndex;

    final response = await http.put(
      url,
      headers: headers,
      body: json.encode(body),
    );

    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> deleteItineraryDestination(String destinationId) async {
    final url = Uri.parse('$baseUrl/itinerary/destinations/$destinationId');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.delete(url, headers: headers);
    
    if (response.statusCode == 204) {
      return {"success": true, "message": "Destination deleted successfully"};
    }
    
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> bulkUpdateItinerary(List<Map<String, dynamic>> destinations) async {
    final url = Uri.parse('$baseUrl/itinerary/bulk-update');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.put(
      url,
      headers: headers,
      body: json.encode({'destinations': destinations}),
    );

    return await _handleResponse(response);
  }

  /// Every member's trip in a group (members only), and whose trip the user's follows, if anyone's.
  Future<Map<String, dynamic>> getGroupTrips(String groupId) async {
    final url = Uri.parse('$baseUrl/itinerary/group/$groupId');
    final response = await http.get(url, headers: await getHeaders(includeAuth: true));
    return await _handleResponse(response);
  }

  /// Copies a groupmate's trip into the user's: [mode] 'add' or 'replace'; [keepInSync] follows theirs.
  Future<Map<String, dynamic>> copyGroupTrip({
    required String groupId,
    required String fromTouristId,
    String mode = 'replace',
    bool keepInSync = false,
  }) async {
    final url = Uri.parse('$baseUrl/itinerary/copy');
    final response = await http.post(
      url,
      headers: await getHeaders(includeAuth: true),
      body: json.encode({'group_id': groupId, 'from_tourist_id': fromTouristId, 'mode': mode, 'keep_in_sync': keepInSync}),
    );
    return await _handleResponse(response);
  }

  /// Stops keeping the user's trip in sync with a groupmate's; the trip stays as it is.
  Future<Map<String, dynamic>> stopFollowingTrip() async {
    final url = Uri.parse('$baseUrl/itinerary/follow');
    final response = await http.delete(url, headers: await getHeaders(includeAuth: true));
    return await _handleResponse(response);
  }

  /// The server rejected our token: clear it and let the router show the welcome screen.
  void _redirectToLogin() {
    AuthState.instance.sessionExpired();
  }

  // --- Authentication: the email is the sign-in identity, proved by a code mailed to it (spec §5.16) ---

  /// Whether [email] or [mobileNumber] already belongs to an account. Registration step 1 asks
  /// before moving on, so a taken address is caught before the user fills in the rest.
  Future<({bool emailTaken, bool phoneTaken})> checkAvailable({
    required String email,
    required String mobileNumber,
  }) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl/auth/check-available'),
          headers: await getHeaders(),
          body: json.encode({'email': email, 'mobile_number': mobileNumber}),
        )
        .timeout(const Duration(seconds: 20));
    final data = await _handleResponse(response) as Map<String, dynamic>;
    return (emailTaken: data['email_taken'] == true, phoneTaken: data['phone_taken'] == true);
  }

  /// Mails a 6-digit code to [email]. [purpose] is LOGIN or REGISTRATION.
  Future<Map<String, dynamic>> sendOTP({
    required String email,
    required String purpose,
  }) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl/auth/send-otp'),
          headers: await getHeaders(),
          body: json.encode({'email': email, 'purpose': purpose}),
        )
        .timeout(const Duration(seconds: 30)); // the server waits up to 15 s on the mail server
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String otp,
    String? fcmToken,
  }) async {
    await SessionManager.instance.idle;
    final url = Uri.parse('$baseUrl/auth/login');
    final headers = await getHeaders();

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({'email': email, 'otp': otp, 'fcm_token': fcmToken}),
    );

    final data = await _handleResponse(response);

    // Save auth token to local database
    if (data['success'] == true) {
      await SessionCleanup.bindUser(data['token_id']);
      await _db.saveAuthToken(
        tokenId: data['token_id'],
        accessToken: data['access_token'],
        tokenType: data['token_type'] ?? 'bearer',
        expiresIn: data['expires_in'] ?? 86400,
      );
    }

    return data;
  }

  Future<Map<String, dynamic>> register({
    required String email,
    required String otp,
    required String mobileNumber,
    required UserModel userData,
    String? fcmToken,
    required List<Map<String, dynamic>> emergencyContacts,
    required List<String> medicalConditions,
    required Map<String, bool> consent,
    required Map<String, dynamic> itinerary,
  }) async {
    await SessionManager.instance.idle;
    final url = Uri.parse('$baseUrl/auth/register');
    final headers = await getHeaders();

    final registrationData = {
      'name': userData.fullName,
      'email': userData.email,
      'gender': userData.gender,
      'age_group': userData.ageGroup,
      'tour_type': userData.tourType,
      'nationality': userData.nationality,
      'emergency_contacts': emergencyContacts,
      'medical_conditions': medicalConditions.join(', '),
      'consent': consent,
      'itinerary': itinerary,
    };

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({
        'email': email,
        'otp': otp,
        'mobile_number': mobileNumber,
        'fcm_token': fcmToken,
        'registration_data': registrationData,
      }),
    );

    final data = await _handleResponse(response);

    // Save auth token and user data to local database
    if (data['success'] == true) {
      await SessionCleanup.bindUser(data['token_id']);
      await _db.saveAuthToken(
        tokenId: data['token_id'],
        accessToken: data['access_token'],
        tokenType: data['token_type'] ?? 'bearer',
        expiresIn: data['expires_in'] ?? 86400,
      );

      // Update user data with server response
      userData.id = data['token_id'];
      userData.isVerified = true;
      await _db.saveUserProfile(userData);
    }

    return data;
  }

  /// Registers this device's FCM token for the signed-in user (PUT /auth/fcm-token).
  Future<void> updateFcmToken(String token) async {
    final url = Uri.parse('$baseUrl/auth/fcm-token');
    final headers = await getHeaders(includeAuth: true);
    final response = await http
        .put(url, headers: headers, body: json.encode({'fcm_token': token}))
        .timeout(const Duration(seconds: 15));
    await _handleResponse(response);
  }

  Future<Map<String, dynamic>> getCurrentUser() async {
    final url = Uri.parse('$baseUrl/auth/me');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    return await _handleResponse(response);
  }

  /// Kept for old callers. Prefer SessionManager.instance.signOut().
  Future<void> logout() => SessionManager.instance.signOut();

  /// Server half of sign-out. Pass the credentials explicitly: by the time this matters the local
  /// copy is about to be wiped. Also lets the server forget this device's push token.
  Future<void> serverLogout({required String? token, String? fcmToken}) async {
    if (token == null) return;
    try {
      await http
          .post(
            Uri.parse('$baseUrl/auth/logout'),
            headers: {...await getHeaders(), 'Authorization': 'Bearer $token'},
            body: json.encode({'fcm_token': ?fcmToken}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('[auth] server logout skipped: $e');
    }
  }

  /// Permanently deletes the account and its data (Play policy + DPDP).
  Future<void> deleteAccount() async {
    final response = await http
        .delete(Uri.parse('$baseUrl/auth/account'), headers: await getHeaders(includeAuth: true))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 204) return;
    await _handleResponse(response);
  }

  /// Asks the server to email a copy of the user's data to the account address.
  Future<void> requestDataExport() async {
    final response = await http
        .post(Uri.parse('$baseUrl/auth/export-request'), headers: await getHeaders(includeAuth: true))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 202 || response.statusCode == 204) return;
    await _handleResponse(response);
  }

  // --- Privacy, export, deletion, emergency profile ---

  /// Current consent choices. Expected: {"consent": {"share_with_police": bool, ...}, "consent_version": "..."}
  Future<Map<String, dynamic>> getMyConsent() async {
    final url = Uri.parse('$baseUrl/auth/consent');
    final headers = await getHeaders(includeAuth: true);
    final response = await http.get(url, headers: headers).timeout(const Duration(seconds: 20));
    return await _handleResponse(response) as Map<String, dynamic>;
  }

  /// Replaces the consent choices. The server stores version + server-side timestamp.
  Future<Map<String, dynamic>> updateMyConsent(Map<String, bool> consent, String version) async {
    final url = Uri.parse('$baseUrl/auth/consent');
    final headers = await getHeaders(includeAuth: true);
    final response = await http
        .put(url, headers: headers, body: json.encode({'consent': consent, 'consent_version': version}))
        .timeout(const Duration(seconds: 20));
    return await _handleResponse(response) as Map<String, dynamic>;
  }

  /// Everything the server holds about the signed-in tourist, as JSON.
  Future<Map<String, dynamic>> exportMyData() async {
    final url = Uri.parse('$baseUrl/auth/export-data');
    final headers = await getHeaders(includeAuth: true);
    final response = await http.get(url, headers: headers).timeout(const Duration(seconds: 60));
    return await _handleResponse(response) as Map<String, dynamic>;
  }

  /// Permanently deletes the account and its data on the server (204 / 200 on success).
  Future<void> deleteMyAccount() async {
    final url = Uri.parse('$baseUrl/auth/account');
    final headers = await getHeaders(includeAuth: true);
    final response = await http.delete(url, headers: headers).timeout(const Duration(seconds: 60));
    if (response.statusCode == 204) return;
    await _handleResponse(response);
  }

  /// Replaces emergency contacts + medical conditions (same shapes as registration).
  Future<Map<String, dynamic>> updateEmergencyProfile({
    required List<Map<String, dynamic>> contacts,
    required List<String> conditions,
  }) {
    return updateMyProfileToNew({
      'emergency_contacts': [
        for (final c in contacts)
          {
            'name': c['name'],
            'phone': c['phone_number'] ?? c['phone'],
            'relationship': c['relationship'],
          },
      ],
      'medical_conditions': conditions.join(', '),
    });
  }

  // --- Profile, Itinerary & Sync ---
  Future<void> syncUserDataFromServer() async {
    if (await _db.getValidAuthToken() == null) {
      // Don't proceed if there's no valid token
      return;
    }

    try {
      // Step 1: Fetch the full user profile
      final profileData = await getMyProfile();
      final userProfile = profileData['profile'];

      if (userProfile != null) {
        // Create UserModel from the fetched data
        final user = UserModel(
          id: profileData['token_id'],
          fullName: userProfile['name'],
          email: userProfile['email'],
          phoneNumber: userProfile['mobile_number'],
          gender: userProfile['gender'],
          ageGroup: userProfile['age_group'],
          tourType: userProfile['tour_type'],
          nationality: userProfile['nationality'],
          isVerified: true,
        );
        await _db.saveUserProfile(user);

        // Step 2: Clear old contacts/conditions and save new ones
        await _db.clearEmergencyContacts(user.id!);
        final emergencyContactsData =
            userProfile['emergency_contact']?['contacts'] as List?;
        if (emergencyContactsData != null) {
          for (var contact in emergencyContactsData) {
            await _db.saveEmergencyContact(
              userId: user.id!,
              name: contact['name'],
              phoneNumber: contact['phone'],
              relationship: contact['relationship'] ?? 'N/A',
            );
          }
        }

        await _db.clearMedicalConditions(user.id!);
        final medicalConditions = (userProfile['medical_conditions'] as String?)
            ?.split(', ');
        if (medicalConditions != null) {
          for (var condition in medicalConditions) {
            await _db.saveMedicalCondition(
              userId: user.id!,
              conditionName: condition.trim(),
            );
          }
        }
      }

      // Step 3: Fetch the user's itinerary
      try {
        final itineraryData = await getMyItinerary();
        await _db.clearDestinations(profileData['token_id']);

        final destinations = itineraryData['destinations'] as List?;
        if (destinations != null) {
          for (int i = 0; i < destinations.length; i++) {
            final dest = destinations[i];
            await _db.saveDestination(
              id: dest['id'] ?? 'dest_$i',
              userId: profileData['token_id'],
              name: dest['name'],
              latitude: dest['latitude']?.toDouble() ?? 0.0,
              longitude: dest['longitude']?.toDouble() ?? 0.0,
              dateRangeStart: dest['date_range_start'],
              dateRangeEnd: dest['date_range_end'],
              city: dest['city'],
              placeId: dest['place_id'],
              isAiSuggestion: dest['is_ai_suggestion'] ?? false,
              orderIndex: i,
            );
          }
        }
      } catch (e) {
        debugPrint('Failed to sync itinerary: $e');
        // Continue without failing the entire sync
      }
    } catch (e) {
      debugPrint('Failed to sync user data: $e');
      throw Exception('Could not sync your data. Please try again.');
    }
  }

  Future<Map<String, dynamic>> getMyItinerary() async {
    final url = Uri.parse('$baseUrl/issuance/my-itinerary');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> getMyProfile() async {
    final url = Uri.parse('$baseUrl/issuance/my-profile');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    return await _handleResponse(response);
  }

  // --- Alerts & SOS ---

  // Overloaded method for simple active-sos check
  Future<Map<String, dynamic>> checkActiveSOS() async {
    final url = Uri.parse('$baseUrl/alerts/active-sos');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    return await _handleResponse(response);
  }

  // Overloaded method to check for a specific user
  Future<Map<String, dynamic>> checkActiveSOSForUser(String touristId) async {
    try {
      final url = Uri.parse('$baseUrl/alerts/active-sos/$touristId');
      final headers = await getHeaders(includeAuth: true);

      final response = await http.get(url, headers: headers);
      final data = await _handleResponse(response);

      // Ensure we always return a valid structure
      return {
        'has_active_sos': data['has_active_sos'] ?? false,
        'alert': data['alert'], // Can be null
        'alert_id': data['alert']?['alert_id'], // Safe null access
        'created_at': data['created_at'],
      };
    } catch (e) {
      debugPrint('checkActiveSOS error: $e');
      // Return safe default on error
      return {
        'has_active_sos': false,
        'alert': null,
        'alert_id': null,
        'created_at': null,
      };
    }
  }

  Future<Map<String, dynamic>> triggerSOS({
    required double latitude,
    required double longitude,
    String? additionalInfo,
    String? meshSid, // the same SOS's mesh session (8 hex), linked on the server
    List<String> groupIds = const [], // groups to alert whatever their auto-share setting
    bool forceNew = false,
  }) async {
    final url = Uri.parse('$baseUrl/alerts/sos')
        .replace(queryParameters: forceNew ? {'force_new': 'true'} : null);
    try {
      final headers = await getHeaders(includeAuth: true);
      var battery = 0;
      try {
        battery = await Battery().batteryLevel.timeout(const Duration(seconds: 2));
      } catch (_) {}
      final response = await http
          .post(
            url,
            headers: headers,
            body: json.encode({
              'latitude': latitude,
              'longitude': longitude,
              'battery_level': battery,
              'network_type': _networkLabel(),
              'additional_info': additionalInfo,
              'mesh_sid': ?meshSid,
              if (groupIds.isNotEmpty) 'group_ids': groupIds,
            }),
          )
          .timeout(const Duration(seconds: 12));
      return await _handleResponse(response);
    } on ApiException catch (e) {
      if (e.statusCode == 409 && !forceNew) {
        throw Exception('You have an active SOS. Use forceNew=true to revoke and create new.');
      }
      rethrow;
    } on TimeoutException {
      throw ApiException.network('Could not reach Saarthi in time.');
    } on SocketException {
      throw ApiException.network('No connection to Saarthi.');
    } on http.ClientException {
      throw ApiException.network('No connection to Saarthi.');
    }
  }

  /// What the server is told about the connection (was always 'WiFi').
  String _networkLabel() => switch (ConnectivityService.instance.current.transport) {
        Transport.wifi => 'WiFi',
        Transport.cellular => 'Mobile',
        Transport.ethernet => 'Ethernet',
        Transport.vpn => 'VPN',
        _ => 'Other',
      };

  // Enhanced SOS revoke that works with server
  Future<Map<String, dynamic>> revokeSOS(int alertId) async {
    final url = Uri.parse('$baseUrl/alerts/$alertId/revoke-sos');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(url, headers: headers);
    return await _handleResponse(response);
  }

  // Resolve SOS alert (new method)
  Future<Map<String, dynamic>> resolveSOS(int alertId) async {
    final url = Uri.parse('$baseUrl/alerts/$alertId/resolve-sos');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(url, headers: headers);
    return await _handleResponse(response);
  }

  // Get active SOS alert
  Future<Map<String, dynamic>?> getActiveSOS() async {
    final alerts = await getMyAlerts(statusFilter: 'ACTIVE');

    if (alerts['success'] == true && alerts['alerts'] is List) {
      final sosAlerts =
          (alerts['alerts'] as List)
              .where((alert) => alert['type'] == 'SOS')
              .toList();

      if (sosAlerts.isNotEmpty) {
        return sosAlerts.first;
      }
    }

    return null;
  }

  // Get alerts
  Future<Map<String, dynamic>> getMyAlerts({
    int limit = 50,
    int offset = 0,
    String? statusFilter,
  }) async {
    final queryParams = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
    };

    if (statusFilter != null) {
      queryParams['status_filter'] = statusFilter;
    }

    final uri = Uri.parse(
      '$baseUrl/alerts/my-alerts',
    ).replace(queryParameters: queryParams);
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(uri, headers: headers);
    return await _handleResponse(response);
  }

  /// Group membership changed: refresh whose SOS this phone can read.
  void _groupsChanged() => unawaited(MeshKeysSync.instance.sync());

  // --- Group Endpoints ---
  Future<Map<String, dynamic>> createGroup({
    required String name,
    String visibility = 'INVITE_ONLY',
    Map<String, dynamic>? settings,
  }) async {
    if (name.trim().isEmpty) {
      throw ApiException('Group name cannot be empty', 400);
    }

    if (name.trim().length < 2) {
      throw ApiException('Group name must be at least 2 characters', 400);
    }

    if (name.trim().length > 50) {
      throw ApiException('Group name must be less than 50 characters', 400);
    }

    final url = Uri.parse('$baseUrl/groups');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({
        'name': name.trim(),
        'visibility': visibility,
        'settings':
            settings ??
            {
              'proximity_alert_meters': 100,
              'auto_share_sos': true,
              'location_sharing_enabled': true,
            },
      }),
    );

    final result = await _handleResponse(response);
    _groupsChanged();
    return result;
  }

  /// The user's groups. Throws when the server cannot be reached or answers with an error,
  /// so callers can tell "no groups" from "could not ask".
  Future<List<Map<String, dynamic>>> fetchMyGroups() async {
    final url = Uri.parse('$baseUrl/groups/me');
    final headers = await getHeaders(includeAuth: true);
    final response = await http.get(url, headers: headers).timeout(const Duration(seconds: 20));
    final dynamic data = await _handleResponse(response);

    if (data is Iterable) {
      return List<Map<String, dynamic>>.from(data);
    }
    if (data is Map<String, dynamic> && data['groups'] is Iterable) {
      return List<Map<String, dynamic>>.from(data['groups'] as Iterable);
    }
        if (data == null) throw const FormatException('groups/me: empty response');
    throw FormatException('groups/me: unexpected response shape');
  }

  /// [fetchMyGroups], with any failure read as no groups.
  Future<List<Map<String, dynamic>>> getMyGroups() async {
    try {
      return await fetchMyGroups();
    } catch (e) {
      debugPrint('getMyGroups error: $e');
      return <Map<String, dynamic>>[];
    }
  }

  /// Sets [groupId]'s photo (admins). The server squares and re-encodes it; every member's avatars
  /// follow, this phone's at once.
  Future<void> setGroupPhoto(String groupId, File photo) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}/photo'))
      ..headers.addAll(await getHeaders(includeAuth: true))
      ..files.add(await http.MultipartFile.fromPath('photo', photo.path));
    request.headers.remove('Content-Type'); // the multipart boundary sets its own
    final response = await http.Response.fromStream(await request.send().timeout(const Duration(seconds: 60)));
    final data = await _handleResponse(response);
    GroupPhotos.instance.seen(groupId, (data is Map ? data['photo_version'] as num? : null)?.toInt());
  }

  /// Removes [groupId]'s photo (admins).
  Future<void> removeGroupPhoto(String groupId) async {
    final response = await http
        .delete(Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}/photo'),
            headers: await getHeaders(includeAuth: true))
        .timeout(const Duration(seconds: 20));
    await _handleResponse(response);
    GroupPhotos.instance.seen(groupId, null);
  }

  Future<Map<String, dynamic>> updateGroup({
    required String groupId,
    String? name,
    Map<String, dynamic>? settings,
    int? expiresAt,
    bool clearExpiry = false,
  }) async {
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (settings != null) body['settings'] = settings;
    if (clearExpiry) {
      body['expires_at'] = null;
    } else if (expiresAt != null) {
      body['expires_at'] = expiresAt;
    }

    final url = Uri.parse('$baseUrl/groups/$groupId');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.put(
      url,
      headers: headers,
      body: json.encode(body),
    );

    return await _handleResponse(response);
  }

  Future<List<Map<String, dynamic>>> getGroupMembers(String groupId) async {
    final url = Uri.parse('$baseUrl/groups/$groupId/members');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.get(url, headers: headers);
    final data = await _handleResponse(response);

    if (data is Iterable) {
      return List<Map<String, dynamic>>.from(data);
    }

    return <Map<String, dynamic>>[];
  }

  Future<Map<String, dynamic>> createGroupInvite(String groupId) async {
    final url = Uri.parse('$baseUrl/groups/$groupId/invites');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(url, headers: headers);
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> acceptGroupInvite(String inviteToken) async {
    if (inviteToken.trim().isEmpty) {
      throw ApiException('Invalid invite token', 400);
    }

    final url = Uri.parse('$baseUrl/groups/invites/accept');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({'invite_token': inviteToken.trim()}),
    );

    final result = await _handleResponse(response);
    _groupsChanged();
    return result;
  }

    Future<Map<String, dynamic>> leaveGroup(String groupId) async {
    final url = Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}/leave');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.delete(url, headers: headers).timeout(const Duration(seconds: 20));

    if (response.statusCode == 204) {
      _groupsChanged();
      return {"success": true, "message": "Successfully left the group.", "group_id": groupId};
    }

    final result = await _handleResponse(response);
    _groupsChanged();
    return result is Map<String, dynamic> ? result : <String, dynamic>{'success': true, 'group_id': groupId};
  }

  Future<Map<String, dynamic>> deleteGroup(String groupId) async {
    final url = Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.delete(url, headers: headers).timeout(const Duration(seconds: 20));

    if (response.statusCode == 204) {
      _groupsChanged();
      return {"success": true, "message": "Group deleted successfully.", "group_id": groupId};
    }

    final result = await _handleResponse(response);
    _groupsChanged();
    return result is Map<String, dynamic> ? result : <String, dynamic>{'success': true, 'group_id': groupId};
  }

    // --- Group member management (C-GRP 1). Online only; the server enforces who may do what. ---

  /// BACKEND: DELETE /groups/{group_id}/members/{tourist_id}
  Future<void> removeGroupMember(String groupId, String touristId) async {
    final url = Uri.parse(
        '$baseUrl/groups/${Uri.encodeComponent(groupId)}/members/${Uri.encodeComponent(touristId)}');
    final response =
        await http.delete(url, headers: await getHeaders(includeAuth: true)).timeout(const Duration(seconds: 20));
    if (response.statusCode != 204) await _handleResponse(response);
    _groupsChanged(); // the group's keys changed
  }

  /// BACKEND: PUT /groups/{group_id}/members/{tourist_id}/role   {"role": "ADMIN" | "MEMBER"}
  Future<void> setGroupMemberRole(String groupId, String touristId, String role) async {
    final url = Uri.parse(
        '$baseUrl/groups/${Uri.encodeComponent(groupId)}/members/${Uri.encodeComponent(touristId)}/role');
    final response = await http
        .put(url, headers: await getHeaders(includeAuth: true), body: json.encode({'role': role}))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 204) await _handleResponse(response);
  }

  /// BACKEND: POST /groups/{group_id}/transfer-ownership   {"new_owner_id": "<tourist_id>"}
  Future<void> transferGroupOwnership(String groupId, String newOwnerId) async {
    final url = Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}/transfer-ownership');
    final response = await http
        .post(url, headers: await getHeaders(includeAuth: true), body: json.encode({'new_owner_id': newOwnerId}))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 204) await _handleResponse(response);
  }

  // --- People: safety ---

  /// POST /users/{id}/block
  Future<void> blockPerson(String touristId) async {
    final url = Uri.parse('$baseUrl/users/${Uri.encodeComponent(touristId)}/block');
    final response = await http.post(url, headers: await getHeaders(includeAuth: true)).timeout(const Duration(seconds: 15));
    await _handleResponse(response);
  }

  /// DELETE /users/{id}/block
  Future<void> unblockPerson(String touristId) async {
    final url = Uri.parse('$baseUrl/users/${Uri.encodeComponent(touristId)}/block');
    final response = await http.delete(url, headers: await getHeaders(includeAuth: true)).timeout(const Duration(seconds: 15));
    await _handleResponse(response);
  }

  /// POST /users/{id}/report  {reason, conversation_id?}
  Future<void> reportPerson(String touristId, {required String reason, String? conversationId}) async {
    final url = Uri.parse('$baseUrl/users/${Uri.encodeComponent(touristId)}/report');
    final response = await http
        .post(
          url,
          headers: await getHeaders(includeAuth: true),
          body: json.encode({'reason': reason, 'conversation_id': ?conversationId}),
        )
        .timeout(const Duration(seconds: 15));
    await _handleResponse(response);
  }

  // --- Authority alerts in force right now (C-DATA 1) ---

  /// BACKEND: GET /alerts/authority/active  ->  [{"alert_id": 12, ...}, ...]  (or {"alerts": [...]})
  /// Null when the server has no such endpoint yet (404/405): nothing is reconciled then.
  Future<Set<String>?> getActiveAuthorityAlertIds() async {
    final url = Uri.parse('$baseUrl/alerts/authority/active');
    final response =
        await http.get(url, headers: await getHeaders(includeAuth: true)).timeout(const Duration(seconds: 15));
    if (response.statusCode == 404 || response.statusCode == 405) return null;
    final data = await _handleResponse(response);
    final list = data is List ? data : (data is Map ? data['alerts'] : null);
    if (list is! List) throw const FormatException('authority alerts: unexpected response shape');
    final ids = {
      for (final a in list)
        if (a is Map && a['alert_id'] != null) '${a['alert_id']}',
    };
    // Entries present but no ids read from them = a different shape: never treat as "none active".
    if (list.isNotEmpty && ids.isEmpty) throw const FormatException('authority alerts: no alert_id in entries');
    return ids;
  }

  // --- Tracking & Live Session ---
  /// Members sharing their live location with [groupId] right now, with their latest position.
  Future<List<Map<String, dynamic>>> getGroupLive(String groupId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/groups/${Uri.encodeComponent(groupId)}/live'),
      headers: await getHeaders(includeAuth: true),
    );
    final body = await _handleResponse(response);
    return [for (final s in (body['sharing'] as List? ?? const [])) (s as Map).cast<String, dynamic>()];
  }

  Future<Map<String, dynamic>> startLiveSession({
    int samplingRateSeconds = 5,
    Map<String, List<String>>? sharedWith,
    DateTime? endsAt,
  }) async {
    final url = Uri.parse('$baseUrl/alerts/live-session/start');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({
        'sampling_rate_seconds': samplingRateSeconds,
        'shared_with':
            sharedWith ??
            {
              'authorities': ['POLICE', 'RESCUE'],
              'groups': [],
            },
        if (endsAt != null) 'ends_at': endsAt.millisecondsSinceEpoch,
      }),
    );

    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> stopLiveSession(String sessionId) async {
    final url = Uri.parse('$baseUrl/alerts/live-session/$sessionId/stop');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(url, headers: headers);
    return await _handleResponse(response);
  }

  Future<Map<String, dynamic>> updateLocation({
    required String sessionId,
    required double lat,
    required double lon,
    double? accuracy,
    int? batteryLevel,
  }) async {
    final url = Uri.parse('$baseUrl/tracking/location/update');
    final headers = await getHeaders(includeAuth: true);

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode({
        'session_id': sessionId,
        'lat': lat,
        'lon': lon,
        'accuracy': accuracy,
        'battery_level': batteryLevel,
      }),
    );

    return await _handleResponse(response);
  }

  // Add to ApiService class
Future<Map<String, dynamic>> updateMyProfileToNew(Map<String, dynamic> updates) async {
  final url = Uri.parse('$baseUrl/auth/update-profile');
  final headers = await getHeaders(includeAuth: true);

  final response = await http.put(
    url,
    headers: headers,
    body: json.encode(updates),
  );

  return await _handleResponse(response);
}

  /// Builds the WebSocket URI for live-tracking (derived from [baseUrl], never hardcoded).
  Uri webSocketUri(String sessionId) {
    final base = Uri.parse(baseUrl);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final prefix = base.path.endsWith('/api') ? base.path : '${base.path}/api';
    return base.replace(
      scheme: scheme,
      path: '$prefix/tracking/ws/$sessionId',
    );
  }
}

// Custom exception class for API errors
class ApiException implements Exception {
  final String message;
  final int statusCode;

  ApiException(this.message, this.statusCode);

  /// No answer at all (offline, timeout): status 0.
  factory ApiException.network([String? message]) => ApiException(message ?? 'No connection to Saarthi.', 0);

  /// The server could not be reached or its tunnel is down (not "the server said no").
  bool get isNetwork => statusCode == 0 || statusCode == 502 || statusCode == 503 || statusCode == 504;

  /// Any exception from a request as an [ApiException].
  static ApiException from(Object e) {
    if (e is ApiException) return e;
    if (e is TimeoutException || e is SocketException || e is http.ClientException) return ApiException.network();
    return ApiException(e.toString(), -1);
  }

  @override
  String toString() => message;
}
