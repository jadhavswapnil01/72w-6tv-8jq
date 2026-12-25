// FULL REPLACEMENT -> lib/features/ai/offline_setup.dart
//
// Changes vs. the old file:
//  * the starter model is the tier suggested for the device (server-driven, see planTiers), not a
//    hard-coded 0.6B list;
//  * preview() lets the offer dialog show the real model and size before the user agrees;
//  * start(wifiOnly:) stores the Wi-Fi-only choice made in the dialog (for all downloads);
//  * city guides: matched by GuideMatcher (aliases, administrative-name noise), from the
//    current place AND the itinerary, and retried (45 s, 3 min, 10 min, then at every app
//    start) until a position or itinerary is available, instead of once, silently;
//  * the model being chosen after its download now posts a notification.
//
// `starterModelIds` and `pickStarterModel` are kept for existing tests.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/net/wifi_only.dart';
import '../../core/notifications/app_event.dart';
import '../../core/notifications/app_events.dart';
import '../../core/push/push_channels.dart';
import 'engine/active_model.dart';
import 'engine/edge_ai_runtime.dart';
import 'models/download_events.dart';
import 'models/download_policy.dart';
import 'models/model_bench.dart';
import 'models/model_catalog_service.dart';
import 'models/model_download_manager.dart';
import 'models/model_entry.dart';
import 'models/model_recommender.dart';
import 'models/remote_catalog.dart';
import 'rag/city_guides_service.dart';
import 'rag/guide_matcher.dart';

/// Legacy starter list (still used by [pickStarterModel]).
const starterModelIds = [
  'qwen3-0.6b',
  'qwen2.5-0.5b-instruct',
  'gemma-3-1b-it',
  'lfm2.5-230m',
  'gemma-3-270m-it',
];

/// Legacy picker: the smallest build of the first starter that fits.
ModelEntry? pickStarterModel(
  List<ModelEntry> recommended, {
  required bool hasToken,
}) {
  final allowed = [
    for (final e in recommended)
      if (!e.gated || hasToken) e,
  ]..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
  for (final id in starterModelIds) {
    for (final e in allowed) {
      if (e.id == id) return e;
    }
  }
  return allowed.isEmpty ? null : allowed.first;
}

/// The model offline setup downloads: the one Saarthi suggests for this phone.
ModelEntry? starterFromPlan(TierPlan plan) => switch (plan.suggested) {
  final tier? => plan.pick(tier)?.entry,
  null => null,
};

class OfflineSetup {
  OfflineSetup._();

  static final instance = OfflineSetup._();

  static const _offeredKey = 'ai_setup_offered';
  static const _pendingKey = 'ai_setup_model';
  static const _guidesPendingKey = 'ai_setup_guides_pending';
  static const _guideRetries = [
    Duration(seconds: 45),
    Duration(minutes: 3),
    Duration(minutes: 10),
  ];

  static final _hasToken =
      hfTokenFrom(const String.fromEnvironment('HUGGINGFACE_TOKEN')) != null;

  Timer? _guideTimer;
  int _guideAttempt = 0;
  bool _guidesRunning = false;

  /// True once: when nothing offline is set up and the offer has not been answered.
  Future<bool> shouldOffer() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_offeredKey) ?? false) return false;
    await ActiveModel.instance.restore();
    await ModelDownloadManager.instance.initialize();
    return ActiveModel.instance.state.value.entry == null &&
        ModelDownloadManager.instance.readyIds.isEmpty;
  }

  /// The downloads setting: true when downloads wait for Wi-Fi.
  Future<bool> wifiOnly() => WifiOnly.read();

  Future<void> decline() async =>
      (await SharedPreferences.getInstance()).setBool(_offeredKey, true);

  Future<TierPlan> _plan(DeviceStats stats) async {
    await ModelBench.instance.load();
    final rules = await RemoteCatalog.instance.ensure();
    final catalog = RemoteCatalog.instance.merge(
      const ModelCatalogService().all(stats.sdkInt),
      rules,
      stats.sdkInt,
    );
    return planTiers(
      catalog,
      stats,
      rules: rules,
      measuredTps: ModelBench.instance.tpsMap,
      hasToken: _hasToken,
    );
  }

  /// The model [start] would download, for the offer dialog; null when none fits.
  Future<ModelEntry?> preview() async =>
      starterFromPlan(await _plan(await SaarthiCore.getDeviceStats()));

  /// Every tier's model for this phone, and the phone's numbers, for the setup sheet.
  Future<({TierPlan plan, DeviceStats stats})> options() async {
    final stats = await SaarthiCore.getDeviceStats();
    await ModelDownloadManager.instance.initialize();
    return (plan: await _plan(stats), stats: stats);
  }

  /// Queues the downloads: [model] when the traveller chose one, else the starter.
  /// Returns the model, or null when none fits. An installed model is chosen at once.
  /// [wifiOnly], when given, becomes the downloads setting (Settings shows the same switch). [guides] false skips
  /// the city guides (Advanced options in the setup sheet).
  Future<ModelEntry?> start({bool? wifiOnly, ModelEntry? model, bool guides = true}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_offeredKey, true);
    if (wifiOnly != null) await WifiOnly.save(wifiOnly);
    model ??= starterFromPlan(await _plan(await SaarthiCore.getDeviceStats()));
    if (model == null) return null;
    await ModelDownloadManager.instance.initialize();
    if (guides) unawaited(_guideSearch());
    if (ModelDownloadManager.instance.readyIds.contains(model.variantId)) {
      await ActiveModel.instance.select(model);
      if (guides) {
        await prefs.setBool(_guidesPendingKey, true);
        unawaited(ensureGuides());
      }
      return model;
    }
    DownloadEvents.instance.mute(
      model.variantId,
    ); // announced by _useWhenReady below
    await ModelDownloadManager.instance.start(model);
    await prefs.setString(_pendingKey, model.variantId);
    unawaited(_useWhenReady(model));

    if (guides) {
      await prefs.setBool(_guidesPendingKey, true);
      unawaited(ensureGuides());
    }
    debugPrint('[setup] queued ${model.variantId}');
    return model;
  }

  /// The model that finds what the guides say by meaning (165 MB); null when it is here already or this phone cannot run it.
  Future<ModelEntry?> guideSearch() async {
    final entry = await CityGuidesService.embedderEntry();
    await ModelDownloadManager.instance.initialize();
    return entry == null || ModelDownloadManager.instance.readyIds.contains(entry.variantId) ? null : entry;
  }

  Future<void> _guideSearch() async {
    try {
      final entry = await guideSearch();
      if (entry == null || ModelDownloadManager.instance.current(entry.variantId).phase != DownloadPhase.none) return;
      DownloadEvents.instance.mute(entry.variantId);
      await ModelDownloadManager.instance.start(entry);
    } catch (e) {
      debugPrint('[setup] guide search not queued: $e');
    }
  }

  /// For those who set up a model before guides were searched by meaning: it comes on Wi-Fi by itself, on mobile data only when asked for.
  Future<void> _catchUp() async {
    final net = ConnectivityService.instance.current;
    if (net.offline || net.transport != Transport.wifi) return;
    await ActiveModel.instance.restore();
    if (ActiveModel.instance.state.value.entry == null || (await CityGuidesService.instance.packVersions()).isEmpty) return;
    await _guideSearch();
  }

  /// After a restart: chooses the setup's model once its download is done, and retries the
  /// city guides if they were not found yet.
  Future<void> resume() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_pendingKey);
    if (id != null) {
      await ModelDownloadManager.instance.initialize();
      final entry = ModelDownloadManager.instance.entryFor(id);
      if (entry != null) unawaited(_useWhenReady(entry));
    }
    if (prefs.getBool(_guidesPendingKey) ?? false) unawaited(ensureGuides());
    unawaited(_catchUp());
  }

  Future<void> _useWhenReady(ModelEntry model) async {
    final ready = await ModelDownloadManager.instance
        .watch(model.variantId)
        .firstWhere(
          (s) =>
              s.phase == DownloadPhase.ready || s.phase == DownloadPhase.none,
          orElse: () => ModelDownloadState(model.variantId, DownloadPhase.none),
        );
    final prefs = await SharedPreferences.getInstance();
    if (ready.phase != DownloadPhase.ready) {
      await prefs.remove(_pendingKey);
      return;
    }
    await ActiveModel.instance.restore();
    var selected = false;
    if (ActiveModel.instance.state.value.entry == null) {
      await ActiveModel.instance.select(model);
      selected = true;
    }
    await prefs.remove(_pendingKey);
    debugPrint(
      '[setup] ${model.variantId} is ready${selected ? ' and chosen' : ''}',
    );
    unawaited(
      AppEvents.instance.emit(
        AppEvent(
          id: 'offline-setup',
          kind: AppEventKind.download,
          severity: AppEventSeverity.success,
          title: 'Saarthi can now answer offline',
          body: selected
              ? '${model.displayName} is installed and selected.'
              : '${model.displayName} is installed.',
          channelId: PushChannels.downloads,
          route: Routes.models,
          pushCovers:
              true, // the downloader's "downloaded" notification covers the background
        ),
      ),
    );
  }

  /// Downloads the guides for the current place and the itinerary (at most 3). If there is
  /// nothing to go on yet (no position, no itinerary, offline), tries again later.
  Future<void> ensureGuides() async {
    if (_guidesRunning) return;
    _guidesRunning = true;
    final prefs = await SharedPreferences.getInstance();
    var finished = false;
    try {
      final guides = CityGuidesService.instance;
      final available = await guides.available();
      final candidates = await GuideCandidates.gather();
      if (!candidates.isEmpty) {
        final picks = GuideMatcher.suggest(
          guides,
          available,
          candidates,
        ).take(3).toList();
        debugPrint(
          '[setup] guide candidates here=${candidates.here} itinerary=${candidates.itinerary} '
          '-> ${picks.map((p) => p.info.city).join(', ')}',
        );
        for (final pick in picks) {
          final name = pick.info.city;
          try {
            await guides.download(pick.info);
            unawaited(
              AppEvents.instance.emit(
                AppEvent(
                  id: 'guide-$name',
                  kind: AppEventKind.download,
                  severity: AppEventSeverity.success,
                  title: 'Guide for $name is ready',
                  body: 'Saarthi can use it without internet.',
                  channelId: PushChannels.downloads,
                  route: Routes.models,
                ),
              ),
            );
          } catch (e) {
            debugPrint('[setup] guide $name failed: $e');
            unawaited(
              AppEvents.instance.emit(
                AppEvent(
                  id: 'guide-$name',
                  kind: AppEventKind.download,
                  severity: AppEventSeverity.warning,
                  title: 'Guide for $name did not download',
                  body: 'Open On-device AI to try again.',
                  channelId: PushChannels.downloads,
                  route: Routes.models,
                ),
              ),
            );
          }
        }
        finished =
            true; // we knew where to look; if the server has no guide there, retrying will not help
      }
    } catch (e) {
      debugPrint('[setup] city guides postponed: $e');
    } finally {
      _guidesRunning = false;
    }
    if (finished) {
      _guideAttempt = 0;
      await prefs.remove(_guidesPendingKey);
      return;
    }
    await prefs.setBool(_guidesPendingKey, true);
    if (_guideAttempt < _guideRetries.length) {
      _guideTimer?.cancel();
      _guideTimer = Timer(
        _guideRetries[_guideAttempt++],
        () => unawaited(ensureGuides()),
      );
    }
  }
}
