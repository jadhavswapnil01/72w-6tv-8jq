import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/theme/tokens.dart';
import '../settings/settings_page.dart';
import '../../core/logging/diag_log.dart';
import 'dev_flags.dart';

/// Hidden developer options (spec §5.10): Settings → About → tap the version 7 times;
/// always listed in debug builds.
class DeveloperPage extends StatefulWidget {
  const DeveloperPage({super.key, this.service, this.lastEstimate, this.diag});

  final DevFlagsService? service;

  /// The diagnostic log (default: the app's one).
  final DiagLog? diag;

  /// Where the cell read-out comes from (default: the native core's last estimate).
  final Future<LocationEstimate?> Function()? lastEstimate;

  @override
  State<DeveloperPage> createState() => _DeveloperPageState();
}

class _DeveloperPageState extends State<DeveloperPage> {
  late final DevFlagsService _service = widget.service ?? DevFlagsService.instance;
  late final DiagLog _diag = widget.diag ?? DiagLog.instance;
  LocationEstimate? _estimate;
  bool _estimateLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadEstimate();
  }

  Future<void> _loadEstimate() async {
    LocationEstimate? e;
    try {
      e = await (widget.lastEstimate ?? SaarthiCore.getLastEstimate)();
    } catch (err) {
      debugPrint('[dev] no estimate: $err');
    }
    if (!mounted) return;
    setState(() {
      _estimate = e;
      _estimateLoaded = true;
    });
  }

  Future<void> _update(DevFlags Function(DevFlags f) change) => _service.set(change(_service.current));

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DevFlags>(
      valueListenable: _service.flags,
      builder: (context, f, _) => SettingsPage(
        title: 'Developer',
        children: [
          SettingsGroup(title: 'Network', children: [
            SwitchListTile(
              secondary: const Icon(Iconsax.cloud_cross),
              title: const Text('Act offline'),
              subtitle: const Text('Behave as if there were no internet. SOS and chat go over Bluetooth; '
                  'nothing reaches the server.'),
              value: f.actOffline,
              onChanged: (v) => _update((f) => _copy(f, actOffline: v)),
            ),
          ]),
          SettingsGroup(title: 'Chat relay', children: [
            ListTile(
              leading: const Icon(Iconsax.people),
              title: const Text('Who carries chat'),
              subtitle: Text(f.courierMode
                  ? 'Any Saarthi phone can carry a sealed message, a limited number of times.'
                  : 'Only people in the conversation carry its messages.'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Members only')),
                    ButtonSegment(value: true, label: Text('Courier')),
                  ],
                  selected: {f.courierMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => _update((f) => _copy(f, courierMode: s.first)),
                ),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Iconsax.radar_2),
              title: const Text('Connectionless only'),
              subtitle: const Text('Small messages go only by extended adverts, never by connecting. '
                  'Tests the simple path on its own.'),
              value: f.connectionlessOnly,
              onChanged: (v) => _update((f) => _copy(f, connectionlessOnly: v)),
            ),
          ]),
          if (kDebugMode)
            SettingsGroup(title: 'Radio', children: [
              SwitchListTile(
                secondary: const Icon(Iconsax.activity),
                title: const Text('Radio log overlay'),
                subtitle: const Text('Scheduler slots, items, have-sets and DONEs over the app.'),
                value: f.radioOverlay,
                onChanged: (v) => _update((f) => _copy(f, radioOverlay: v)),
              ),
            ]),
          SettingsGroup(title: 'Diagnostics', children: [
            ValueListenableBuilder<bool>(
              valueListenable: _diag.enabled,
              builder: (context, on, _) => SwitchListTile(
                secondary: const Icon(Iconsax.document_text),
                title: const Text('Send diagnostic logs'),
                subtitle: const Text('Sends this app\'s recent log lines and system warnings (such as a map '
                    'key problem) to the Saarthi server so a developer can read them. Keys, numbers and '
                    'e-mail addresses are removed first. Off by default.'),
                value: on,
                onChanged: _diag.setEnabled,
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _diag.enabled,
              builder: (context, on, _) => on
                  ? ValueListenableBuilder<String>(
                      valueListenable: _diag.status,
                      builder: (context, text, _) => ListTile(
                        leading: const Icon(Iconsax.send_2),
                        title: const Text('Send now'),
                        subtitle: Text(text.isEmpty ? 'Lines also go every two minutes.' : text),
                        onTap: _diag.sendNow,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ]),
          SettingsGroup(
            title: 'Cell estimate',
            trailing: IconButton(
              tooltip: 'Read again',
              icon: const Icon(Iconsax.refresh, size: 20),
              onPressed: _loadEstimate,
            ),
            children: [_EstimateTile(estimate: _estimate, loaded: _estimateLoaded)],
          ),
        ],
      ),
    );
  }

  static DevFlags _copy(DevFlags f, {bool? actOffline, bool? courierMode, bool? connectionlessOnly, bool? radioOverlay}) =>
      DevFlags(
        actOffline: actOffline ?? f.actOffline,
        courierMode: courierMode ?? f.courierMode,
        connectionlessOnly: connectionlessOnly ?? f.connectionlessOnly,
        radioOverlay: radioOverlay ?? f.radioOverlay,
      );
}

class _EstimateTile extends StatelessWidget {
  const _EstimateTile({required this.estimate, required this.loaded});

  final LocationEstimate? estimate;
  final bool loaded;

  @override
  Widget build(BuildContext context) {
    final e = estimate;
    if (e == null) {
      return ListTile(
        leading: const Icon(Iconsax.location_slash),
        title: Text(loaded ? 'No estimate yet' : 'Reading…'),
        subtitle: loaded ? const Text('Protection makes one from cell towers when it runs.') : null,
      );
    }
    final at = DateTime.fromMillisecondsSinceEpoch(e.atMs);
    return ListTile(
      leading: const Icon(Iconsax.location),
      title: Text('${_source(e.source)} · ${approxRadius(e.accuracyM)}'),
      subtitle: Text('${e.lat.toStringAsFixed(5)}, ${e.lon.toStringAsFixed(5)} · ${_age(DateTime.now().difference(at))}'),
    );
  }

  static String _source(EstimateSource s) => switch (s) {
        EstimateSource.cell => 'Cell towers',
        EstimateSource.network => 'Network location',
        EstimateSource.gps => 'GPS',
      };

  static String _age(Duration d) {
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    return '${d.inHours} h ago';
  }
}

/// "±450 m" under 1 km (to the nearest 50 m), "±1.7 km" above (spec §5.7).
String approxRadius(double metres) {
  if (metres < 1000) return '±${((metres / 50).round() * 50).clamp(50, 950)} m';
  return '±${(metres / 1000).toStringAsFixed(1)} km';
}
