import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../config/app_config.dart';

/// A picture of a sight that is free to show, from our own server: a small one for tiles, a larger one, and who took it.
@immutable
class FreePicture {
  const FreePicture({required this.url, required this.small, this.by, this.licence, this.page});

  /// As a guide, a card or a plan carries it; null for anything else.
  static FreePicture? from(Object? raw) {
    if (raw is! Map || AppConfig.apiBaseUrl.isEmpty) return null;
    String? ours(Object? v) => v is String && v.startsWith('/v2/guide/pictures/') ? '${AppConfig.apiBase}$v' : null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final url = ours(raw['url']), small = ours(raw['small']);
    if (url == null || small == null) return null;
    return FreePicture(url: url, small: small, by: text(raw['by']), licence: text(raw['licence']), page: text(raw['link']));
  }

  /// Under small ones, which have no room for a name.
  static const source = 'Photos: Wikimedia Commons. Tap one to see who took it.';

  final String url;

  /// 480 by 360, cut to what matters.
  final String small;
  final String? by;
  final String? licence;

  /// The original with its licence.
  final String? page;

  /// The name and the licence, as the licence asks for.
  String get credit => [by ?? _commons, ?licence].join(', ');

  /// The same with where it is from.
  String get fullCredit => [credit, if (by != null && by != _commons) _commons].join(', ');
  static const _commons = 'Wikimedia Commons';

  /// Kept apart from other pictures, and long: they never change, and a guide on the phone has them without internet.
  static BaseCacheManager kept = CacheManager(Config('sights', stalePeriod: const Duration(days: 120), maxNrOfCacheObjects: 600));

  /// Fetches the small ones ahead, one after the other. The first that does not come ends it, and the next time goes on from
  /// there. True when all are on the phone.
  static Future<bool> fetchAhead(Iterable<FreePicture> pictures) async {
    for (final p in pictures) {
      try {
        if (await kept.getFileFromCache(p.small) != null) continue;
        await kept.downloadFile(p.small).timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('[pictures] not fetched ahead: ${e.runtimeType}');
        return false;
      }
    }
    return true;
  }

  @override
  bool operator ==(Object other) => other is FreePicture && other.url == url && other.small == small;

  @override
  int get hashCode => Object.hash(url, small);
}
