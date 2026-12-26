// lib/services/profile_photo_service.dart
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';

class ProfilePhotoService {
  static final ProfilePhotoService _instance = ProfilePhotoService._internal();
  factory ProfilePhotoService() => _instance;
  ProfilePhotoService._internal();

  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();

  /// A saved photo is trusted for this long before the server is asked again.
  static const _maxAge = Duration(hours: 24);

  /// Requests in flight, so two screens asking at once make one request.
  final Map<String, Future<String?>> _inflight = {};
  final Map<String, DateTime> _missing = {};

  /// Get local path for storing profile photos
  Future<String> _getPhotoDirectory() async {
    final appDir = await getApplicationDocumentsDirectory();
    final photoDir = Directory('${appDir.path}/profile_photos');
    
    if (!await photoDir.exists()) {
      await photoDir.create(recursive: true);
    }
    
    return photoDir.path;
  }

  /// The photo on the phone for [touristId], asking the server only when it is older than a day
  /// (or [forceRefresh], used right after the user uploads a new one). Returns the file path, or
  /// null when there is no photo.
  Future<String?> fetchAndCacheProfilePhoto(String touristId, {bool forceRefresh = false}) {
    final key = '$touristId/$forceRefresh';
    return _inflight[key] ??= _fetch(touristId, force: forceRefresh).then((path) {
      if (path != null) DatabaseService.profileChanges.value++; // Home shows the photo as soon as it lands
      return path;
    }).whenComplete(() {
      // In braces: remove() gives back this very future, and returned from here it would wait for itself for ever.
      _inflight.remove(key);
    });
  }

  /// Makes [file] (just uploaded by the user) the photo on this phone for [touristId] at once, without
  /// waiting to download it back. Returns its path.
  Future<String?> adoptLocal(String touristId, File file) async {
    try {
      final dir = Directory(await _getPhotoDirectory());
      final copy = await file.copy('${dir.path}/${_safe(touristId)}_${DateTime.now().millisecondsSinceEpoch}.jpg');
      _missing.remove(touristId);
      await _writeEtag(dir, touristId, null); // the next check downloads the server's copy
      await _dropOthers(dir, touristId, keep: copy);
      DatabaseService.profileChanges.value++;
      return copy.path;
    } catch (e) {
      debugPrint('[photo] not adopted: $e');
      return null;
    }
  }

  /// The photo already on the phone (never asks the server).
  Future<String?> getCachedPhotoPath(String touristId) async {
    try {
      return (await _latest(Directory(await _getPhotoDirectory()), touristId))?.path;
    } catch (e) {
      debugPrint('Error getting cached photo: $e');
      return null;
    }
  }

  Future<String?> _fetch(String touristId, {required bool force}) async {
    final missingAt = _missing[touristId];
    if (!force && missingAt != null && DateTime.now().difference(missingAt) < const Duration(minutes: 5)) {
      return null;
    }
    final dir = Directory(await _getPhotoDirectory());
    final current = await _latest(dir, touristId);
    if (!force && current != null && DateTime.now().difference(await current.lastModified()) < _maxAge) {
      return current.path;
    }
    try {
      final headers = await _apiService.getHeaders(includeAuth: true);
      final etag = current == null ? null : await _readEtag(dir, touristId);
      if (etag != null) headers['If-None-Match'] = etag;
      final response = await http
          .get(Uri.parse('${_apiService.baseUrl}/auth/profile-photo/${Uri.encodeComponent(touristId)}'), headers: headers)
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 304 && current != null) {
        await current.setLastModified(DateTime.now()); // still current: ask again tomorrow
        return current.path;
      }
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        _missing.remove(touristId);
        final file = File('${dir.path}/${_safe(touristId)}_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await file.writeAsBytes(response.bodyBytes, flush: true);
        await _writeEtag(dir, touristId, response.headers['etag']);
        await _dropOthers(dir, touristId, keep: file);
        return file.path;
      }
      if (response.statusCode == 404) {
        // The photo was removed or lost (e.g. IPFS reset): remember briefly and show blank avatar.
        _missing[touristId] = DateTime.now();
        await _dropOthers(dir, touristId);
        await _writeEtag(dir, touristId, null);
        return null;
      }
      debugPrint('Profile photo not refreshed: ${response.statusCode}');
      return current?.path;
    } catch (e) {
      debugPrint('Error fetching profile photo: $e');
      return current?.path; // offline: the copy on the phone
    }
  }

  static String _safe(String id) => id.replaceAll(RegExp(r'[^\w-]'), '_');

  /// Every saved copy of [touristId]'s photo (versioned, and the old unversioned name).
  Future<List<File>> _copies(Directory dir, String touristId) async {
    if (!await dir.exists()) return [];
    final safe = _safe(touristId);
    return [
      await for (final f in dir.list())
        if (f is File) ...[
          if (_versionOf(f, safe) != null) f,
        ],
    ];
  }

  /// The version in `<safe>_<version>.jpg`; 0 for the old `<safe>.jpg`; null for any other file.
  int? _versionOf(File f, String safe) {
    final name = f.uri.pathSegments.last;
    if (name == '$safe.jpg') return 0;
    if (name.startsWith('${safe}_') && name.endsWith('.jpg')) {
      return int.tryParse(name.substring(safe.length + 1, name.length - 4));
    }
    return null;
  }

  Future<File?> _latest(Directory dir, String touristId) async {
    final safe = _safe(touristId);
    final all = await _copies(dir, touristId);
    if (all.isEmpty) return null;
    all.sort((a, b) => (_versionOf(b, safe) ?? 0).compareTo(_versionOf(a, safe) ?? 0));
    return all.first;
  }

  Future<void> _dropOthers(Directory dir, String touristId, {File? keep}) async {
    for (final f in await _copies(dir, touristId)) {
      if (keep == null || f.path != keep.path) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  File _etagFile(Directory dir, String touristId) => File('${dir.path}/${_safe(touristId)}.etag');

  Future<String?> _readEtag(Directory dir, String touristId) async {
    try {
      final f = _etagFile(dir, touristId);
      return await f.exists() ? (await f.readAsString()).trim() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeEtag(Directory dir, String touristId, String? etag) async {
    try {
      final f = _etagFile(dir, touristId);
      if (etag == null || etag.isEmpty) {
        if (await f.exists()) await f.delete();
      } else {
        await f.writeAsString(etag, flush: true);
      }
    } catch (_) {}
  }

  /// Fetch profile photo on app startup
  Future<void> fetchPhotoOnStartup() async {
    try {
      final user = await _dbService.getUserProfile();
      if (user?.id != null) {
        await fetchAndCacheProfilePhoto(user!.id!, forceRefresh: false);
      }
    } catch (e) {
      debugPrint('Error fetching photo on startup: $e');
    }
  }

  /// Clear cached photos (on log out).
  Future<void> clearCache() async {
    _missing.clear();
    try {
      final photoDir = Directory(await _getPhotoDirectory());
      if (await photoDir.exists()) {
        await photoDir.delete(recursive: true);
        debugPrint('Profile photo cache cleared');
      }
    } catch (e) {
      debugPrint('Error clearing photo cache: $e');
    }
  }

  /// Delete one user's photo from the phone.
  Future<void> deleteUserPhoto(String touristId) async {
    try {
      final dir = Directory(await _getPhotoDirectory());
      await _dropOthers(dir, touristId);
      await _writeEtag(dir, touristId, null);
    } catch (e) {
      debugPrint('Error deleting user photo: $e');
    }
  }
}