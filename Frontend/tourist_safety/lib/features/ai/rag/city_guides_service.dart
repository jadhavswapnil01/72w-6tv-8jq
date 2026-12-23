import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../../services/api_service.dart';
import '../engine/active_model.dart';
import '../models/download_notifier.dart';
import '../models/model_catalog_service.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import 'city_guides.dart';
import 'guide_sync.dart';
import 'index_policy.dart';
import 'rag_guide_index.dart';

/// The app's city guides: passages and indexes under `<documents>/rag`, guides
/// from the backend, indexes only once the embedder is installed.
abstract final class CityGuidesService {
  static final CityGuides instance = create();

  /// What the app uses; a test gives its own [client] and [baseUrl].
  @visibleForTesting
  static CityGuides create({http.Client? client, String Function()? baseUrl}) => CityGuides(
    client: client ?? http.Client(),
    baseUrl: baseUrl ?? () => ApiService().baseUrl,
    headers: () => ApiService().getHeaders(includeAuth: true),
    directory: () async =>
        Directory('${(await getApplicationDocumentsDirectory()).path}/rag'),
    openIndex: _open,
    policy: indexPolicy,
  );

  /// Keeps the right guides on the phone: the city the traveller is in and the next stop on any
  /// network, the rest on Wi-Fi. The guardian service fills the shared folder's inbox while the app
  /// is closed (app support directory, the guardian's files directory on Android).
  static final GuideSync sync = GuideSync(
    instance,
    shared: () async =>
        Directory('${(await getApplicationSupportDirectory()).path}/guides'),
  );

  static int? _sdk;

  /// Restores the guides, and indexes them whenever the embedder becomes ready
  /// (now, or when its download finishes).
  static Future<void> start() async {
    await instance.restore();
    DownloadNotifier.instance.watchGuides(instance.states);
    sync.start();
    // Guides are searched by keyword as soon as they download; no embedding run starts on its own (it
    // took minutes of battery on every phone). A guide indexed earlier keeps its index.
  }

  /// Whether the guide embedder is downloaded and installed.
  static Future<bool> embedderReady() async {
    final entry = await embedderEntry();
    return entry != null &&
        ModelDownloadManager.instance.readyIds.contains(entry.variantId);
  }

  /// The embedder's catalog entry on this phone, or null below Android 11.
  static Future<ModelEntry?> embedderEntry() async {
    _sdk ??= (await SaarthiCore.getDeviceStats()).sdkInt;
    return ModelCatalogService.embedderEntry(_sdk!);
  }

  static Future<GuideIndex?> _open(String location) async {
    await ModelDownloadManager.instance.initialize();
    if (!await embedderReady()) return null;
    try {
      return await RagGuideIndex.open(location, backend: modelBackend);
    } catch (e) {
      debugPrint('[guides] index at $location would not open: $e');
      return null;
    }
  }
}
