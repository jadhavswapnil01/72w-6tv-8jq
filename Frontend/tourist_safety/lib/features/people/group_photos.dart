import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../services/api_service.dart';

/// A group photo as the server sends it: the JPEG and its version (when it last changed).
typedef GroupPhoto = ({Uint8List bytes, int version});

/// Groups' photos on the phone, one file per version. Which version is current comes from the
/// groups list, the conversation list and the server's live "group changed" event ([seen]); a
/// group never heard about is asked for once. Avatars listen, so a change shows everywhere at once.
class GroupPhotos extends ChangeNotifier {
  GroupPhotos({required Future<GroupPhoto?> Function(String id) fetch, required Future<Directory> Function() dir})
      : _fetch = fetch,
        _dir = dir;

  /// The photo, or null when the group has none. Throws when the server cannot be reached.
  final Future<GroupPhoto?> Function(String id) _fetch;
  final Future<Directory> Function() _dir;

  /// Group id -> current version (null: no photo). Absent: not known yet.
  Map<String, int?>? _versions;
  Future<Map<String, int?>>? _reading;

  /// News that came before the phone's saved list was read; merged into it once read.
  final _early = <String, int?>{};
  final _loading = <String, Future<File?>>{};
  final _asked = <String>{};

  static final instance = GroupPhotos(
    fetch: (id) async {
      final api = ApiService();
      final r = await http
          .get(Uri.parse('${api.baseUrl}/groups/${Uri.encodeComponent(id)}/photo'),
              headers: await api.getHeaders(includeAuth: true))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 404) return null;
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) throw HttpException('group photo ${r.statusCode}');
      final version = int.tryParse((r.headers['etag'] ?? '').replaceAll('"', '')) ?? 0;
      return (bytes: r.bodyBytes, version: version);
    },
    dir: () async => Directory('${(await getApplicationSupportDirectory()).path}/groups'),
  );

  /// The group's current photo [version] (null: it has none), from wherever the app learned it.
  void seen(String id, int? version) {
    final known = _versions;
    if (known == null) {
      if (_early.containsKey(id) && _early[id] == version) return;
      _early[id] = version;
      _loading.remove(id);
      final reading = _dir().then(_read);
      _readingEarly = reading;
      unawaited(reading);
      notifyListeners();
      return;
    }
    if (known.containsKey(id) && known[id] == version) return;
    known[id] = version;
    _loading.remove(id);
    unawaited(_save());
    notifyListeners();
  }

    /// A group that is gone from this phone: its version, its files, anything in flight.
  Future<void> forget(String id) async {
    _early.remove(id);
    _loading.remove(id);
    _asked.remove(id);
    try {
      final dir = await _dir();
      final known = await _read(dir);
      if (known.containsKey(id)) {
        known.remove(id);
        unawaited(_save());
      }
      for (final f in await _copies(dir, id)) {
        await f.delete().catchError((_) => f);
      }
    } catch (e) {
      debugPrint('[group photo] $id not forgotten: $e');
    }
    notifyListeners();
  }

  /// Sign-out: every photo and version leaves the phone.
  Future<void> clear() async {
    _early.clear();
    _loading.clear();
    _asked.clear();
    _versions = null;
    _reading = null;
    try {
      final dir = await _dir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[group photo] not cleared: $e');
    }
    notifyListeners();
  }

  /// [id]'s photo on the phone, fetched when this version is not here yet; null when it has none.
  Future<File?> photo(String id) {
    if (id.isEmpty) return Future.value();
    return _loading[id] ??= _load(id).catchError((Object e) {
      debugPrint('[group photo] $id: $e');
      _loading.remove(id);
      return null;
    });
  }

  Future<File?> _load(String id) async {
    final dir = await _dir();
    final versions = await _read(dir);
    final known = versions.containsKey(id);
    final version = versions[id];
    if (known && version == null) return null;
    if (version != null) {
      final file = _file(dir, id, version);
      if (await file.exists()) return file;
    }
    if (!known && !_asked.add(id)) return null;
    try {
      final got = await _fetch(id);
      if (got == null) {
        versions[id] = null;
        await _save();
        return null;
      }
      await dir.create(recursive: true);
      final file = _file(dir, id, got.version);
      await file.writeAsBytes(got.bytes, flush: true);
      versions[id] = got.version;
      await _save();
      await _dropOthers(dir, id, keep: file);
      return file;
    } catch (e) {
      debugPrint('[group photo] $id not fetched: $e');
      _loading.remove(id);
      if (!known) _asked.remove(id);
      return _latestOnPhone(dir, id);
    }
  }

  File _file(Directory dir, String id, int version) => File('${dir.path}/${_safe(id)}_$version.jpg');

  static String _safe(String id) => id.replaceAll(RegExp(r'[^\w-]'), '_');

  Future<List<File>> _copies(Directory dir, String id) async {
    if (!await dir.exists()) return [];
    final prefix = '${_safe(id)}_';
    return [
      await for (final f in dir.list())
        if (f is File && f.uri.pathSegments.last.startsWith(prefix) && f.path.endsWith('.jpg')) f,
    ];
  }

  Future<File?> _latestOnPhone(Directory dir, String id) async {
    final all = await _copies(dir, id);
    if (all.isEmpty) return null;
    int v(File f) => int.tryParse(f.uri.pathSegments.last.split('_').last.replaceAll('.jpg', '')) ?? 0;
    all.sort((a, b) => v(b).compareTo(v(a)));
    return all.first;
  }

  Future<void> _dropOthers(Directory dir, String id, {required File keep}) async {
    for (final f in await _copies(dir, id)) {
      if (f.uri.pathSegments.last != keep.uri.pathSegments.last) await f.delete().catchError((_) => f);
    }
  }

  /// The versions saved on the phone, read once, with any [_early] news on top.
  Future<Map<String, int?>> _read(Directory dir) => _reading ??= () async {
    var saved = <String, int?>{};
    try {
      final raw = jsonDecode(await File('${dir.path}/versions.json').readAsString()) as Map<String, dynamic>;
      saved = {for (final e in raw.entries) e.key: (e.value as num?)?.toInt()};
    } catch (_) {
      // Nothing saved yet (or unreadable): every group is asked for once.
    }
    final versions = _versions = {...saved, ..._early};
    if (_early.isNotEmpty) {
      _early.clear();
      unawaited(_save());
    }
    return versions;
  }();

  /// Saves run one at a time: a change made while the list is being written is written again
  /// straight after (the list as it is then), so a burst of news is one or two writes. Nothing
  /// waits on a future made earlier, which could belong to another zone and never run.
  bool _writing = false;
  bool _again = false;
  Completer<void>? _done;

  /// The saved list being read because news came before it; its save follows the read.
  Future<void>? _readingEarly;

  /// Done when every save asked for so far has finished, including the one that follows reading
  /// the list for early news (tests; nothing in the app waits on it).
  Future<void> get settled async {
    await _readingEarly;
    await (_done?.future ?? Future<void>.value());
  }

  Future<void> _save() {
    final done = _done ??= Completer<void>();
    if (_writing) {
      _again = true;
      return done.future;
    }
    _writing = true;
    () async {
      do {
        _again = false;
        await _write();
      } while (_again);
      _writing = false;
      _done = null;
      done.complete();
    }();
    return done.future;
  }

  /// Written beside the list and swapped in whole: a reader (the next app start) never finds it
  /// half written, which would read as "nothing saved" and fetch every photo again.
  Future<void> _write() async {
    try {
      final dir = await _dir();
      await dir.create(recursive: true);
      final next = File('${dir.path}/versions.json.next');
      await next.writeAsString(jsonEncode(_versions ?? const {}), flush: true);
      // Android swaps it in at once; Windows (tests) refuses while the old list is being read.
      for (var attempt = 1; ; attempt++) {
        try {
          await next.rename('${dir.path}/versions.json');
          break;
        } on FileSystemException {
          if (attempt == 5) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 10 * attempt));
        }
      }
    } catch (e) {
      debugPrint('[group photo] versions not saved: $e');
    }
  }
}
