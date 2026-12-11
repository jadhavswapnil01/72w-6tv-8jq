import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show FileImage;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../services/api_service.dart';

/// People's profile photos (group members, chat partners), each kept on the phone for a day.
/// Offline, the last copy is used; a person with no photo shows their initials.
class PersonPhotos {
  PersonPhotos({
    required Future<Uint8List?> Function(String id) fetch,
    required Future<Directory> Function() dir,
    DateTime Function()? now,
    this.maxAge = const Duration(days: 1),
  })  : _fetch = fetch,
        _dir = dir,
        _now = now ?? DateTime.now;

  /// The photo's bytes; null when the person has none. Throws when the server cannot be reached.
  final Future<Uint8List?> Function(String id) _fetch;
  final Future<Directory> Function() _dir;
  final DateTime Function() _now;
  final Duration maxAge;

  final _loading = <String, Future<File?>>{};

  static final instance = PersonPhotos(
    fetch: (id) async {
      final api = ApiService();
      final r = await http
          .get(Uri.parse('${api.baseUrl}/auth/profile-photo/${Uri.encodeComponent(id)}'),
              headers: await api.getHeaders(includeAuth: true))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 404) return null;
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) throw HttpException('photo ${r.statusCode}');
      return r.bodyBytes;
    },
    dir: () async => Directory('${(await getApplicationSupportDirectory()).path}/people'),
  );

  /// [id]'s photo on the phone, or null. Asked at once by every avatar of the same person, it
  /// is fetched once; "no photo" is remembered while the app runs, a failure is not.
  Future<File?> photo(String id) {
    if (id.isEmpty) return Future.value();
    return _loading[id] ??= _load(id).catchError((Object e) {
      debugPrint('[photos] $id: $e');
      return (file: null, failed: true);
    }).then((r) {
      if (r.failed) _loading.remove(id);
      return r.file;
    });
  }

  /// Forgets the saved photo of [id] (it changed): the next avatar that asks fetches it again.
  Future<void> invalidate(String id) async {
    _loading.remove(id);
    try {
      final dir = await _dir();
      final file = File('${dir.path}/${id.replaceAll(RegExp(r'[^\w-]'), '_')}.jpg');
      if (await file.exists()) {
        await FileImage(file).evict();
        await file.delete();
      }
    } catch (e) {
      debugPrint('[photos] $id not cleared: $e');
    }
  }

    /// Sign-out: every cached profile photo leaves the phone.
  Future<void> clear() async {
    
    _loading.clear();
    try {
      final dir = await _dir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[photos] not cleared: $e');
    }
  }

  Future<({File? file, bool failed})> _load(String id) async {
    final dir = await _dir();
    final file = File('${dir.path}/${id.replaceAll(RegExp(r'[^\w-]'), '_')}.jpg');
    final exists = await file.exists();
    if (exists && _now().difference(await file.lastModified()) < maxAge) return (file: file, failed: false);
    try {
      final bytes = await _fetch(id);
      if (bytes == null) {
        if (exists) await file.delete();
        return (file: null, failed: false);
      }
      await dir.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      await file.setLastModified(_now());
      await FileImage(file).evict();
      return (file: file, failed: false);
    } catch (e) {
      debugPrint('[photos] $id not fetched: $e');
      return (file: exists ? file : null, failed: true);
    }
  }
}
