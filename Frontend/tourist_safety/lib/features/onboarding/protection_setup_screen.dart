import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../app/widgets/saarthi_mark.dart';
import '../../widgets/app_page.dart';
import '../../core/permissions/contextual_prompts.dart';
import '../../core/permissions/permission_orchestrator.dart';
import '../../core/permissions/system_permissions.dart';
import '../../utils/app_colors.dart';
import '../guardian/guardian_session.dart';
import '../guardian/protection_health.dart';
import 'permission_story.dart';
import 'protection_items.dart';

const _offeredKey = 'protection_setup_offered';

/// True once the first-run setup has been shown to this install.
Future<bool> protectionSetupOffered() async => (await SharedPreferences.getInstance()).getBool(_offeredKey) ?? false;

Future<void> markProtectionSetupOffered() async => (await SharedPreferences.getInstance()).setBool(_offeredKey, true);

/// Everything protection needs, one row each with its state and the one action that fixes
/// it. Shown once after the first sign-in ([firstRun]) and as Settings > Permissions.
class ProtectionSetupScreen extends StatefulWidget {
  const ProtectionSetupScreen({super.key, this.firstRun = false});

  /// The guardian and the SOS mesh, which runs inside it.
  static const features = [Feature.guardian, Feature.mesh];

  final bool firstRun;

  @override
  State<ProtectionSetupScreen> createState() => _ProtectionSetupScreenState();
}

class _ProtectionSetupScreenState extends State<ProtectionSetupScreen> with WidgetsBindingObserver {
  PermissionReport? _report;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ProtectionHealth.pageOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(); // a "Fix" already up is moot here
    });
    if (widget.firstRun) markProtectionSetupOffered(); // offered once, whatever the user does
    _refresh();
  }

  @override
  void dispose() {
    ProtectionHealth.pageOpen = false;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from a system screen: show what changed and let the guardian use it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A system dialog of our own also pauses the app; [_run] reapplies after it.
    if (state == AppLifecycleState.resumed && !_busy) _refresh(reapply: true);
  }

  Future<void> _refresh({bool reapply = false}) async {
    final report = await permissions.reportAll(ProtectionSetupScreen.features);
    if (mounted) setState(() => _report = report);
    if (reapply) await reapplyGuardian();
  }

  Future<void> _run(Future<PermissionReport> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final report = await action();
      if (mounted) setState(() => _report = report);
      await reapplyGuardian();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tapRow(Need need, NeedState state, bool locationGranted) async {
    final action = actionFor(need, state, locationGranted: locationGranted);
    if (action == NeedAction.openSettings && state == NeedState.blocked && need != Need.autostart) {
      if (!await confirmOpenSettings(context, need)) return;
      if (!mounted) return;
    }
    await _run(() => permissions.fixAll(ProtectionSetupScreen.features, need));
  }

  void _finish() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final askable = report != null &&
        report.states.entries.any(
          (e) => dialogNeeds.contains(e.key) && e.value == NeedState.denied,
        );
    final locationGranted = report?.states[Need.location] == NeedState.granted;

    final bottom = MediaQuery.paddingOf(context).bottom;
    // First run: one idea per step, each with its own Allow, then this checklist as the last step.
    if (widget.firstRun && report != null) {
      return AppPage(
        title: 'Set up protection',
        showBack: false,
        bodyBuilder: (context, inset) => Padding(
          padding: EdgeInsets.only(top: inset.top),
          child: PermissionStory(
            report: report,
            busy: _busy,
            onFix: (need) => _run(() => permissions.fixAll(ProtectionSetupScreen.features, need)),
            onFinish: _finish,
            summary: ListView(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
              children: [
                Text(
                  report.missing.isEmpty ? 'You are protected' : 'Almost there',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  report.missing.isEmpty
                      ? 'Everything Saarthi needs is on. You can change any of it in Settings, Permissions.'
                      : 'Anything left off can be turned on here now, or later in Settings, Permissions.',
                  style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.lg),
                for (final entry in report.states.entries)
                  _NeedRow(
                    need: entry.key,
                    state: entry.value,
                    required: report.required.contains(entry.key),
                    action: actionFor(entry.key, entry.value, locationGranted: locationGranted),
                    busy: _busy,
                    onTap: () => _tapRow(entry.key, entry.value, locationGranted),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return AppPage(
      title: widget.firstRun ? 'Set up protection' : 'Permissions & battery',
      // The first run is a step of getting started: it moves on with its own button, never back.
      showBack: !widget.firstRun,
      bodyBuilder: (context, inset) => Column(
        children: [
          Expanded(
            child: ListView(
              padding: inset.copyWith(bottom: AppSpacing.xl),
              children: [
                Row(
                  children: [
                    SaarthiMark(size: 44, color: AppColors.primary, checkColor: AppColors.surface),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        'Saarthi watches over you in the background, even when the app is closed. '
                        'These let it work reliably and use little battery.',
                        style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                if (report == null)
                  const Center(child: CircularProgressIndicator())
                else
                  for (final entry in report.states.entries)
                    _NeedRow(
                      need: entry.key,
                      state: entry.value,
                      required: report.required.contains(entry.key),
                      action: actionFor(entry.key, entry.value, locationGranted: locationGranted),
                      busy: _busy,
                      onTap: () => _tapRow(entry.key, entry.value, locationGranted),
                    ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg + bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (askable)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(() => permissions.ensureAll(ProtectionSetupScreen.features)),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.onPrimary,
                      minimumSize: const Size.fromHeight(52),
                      shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
                    ),
                    child: const Text('Allow all', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                TextButton(
                  onPressed: _finish,
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(
                    !widget.firstRun
                        ? 'Done'
                        : (report?.missing.isEmpty ?? false)
                            ? 'Continue'
                            : 'Not now',
                    style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NeedRow extends StatelessWidget {
  const _NeedRow({
    required this.need,
    required this.state,
    required this.required,
    required this.action,
    required this.busy,
    required this.onTap,
  });

  final Need need;
  final NeedState state;
  final bool required;
  final NeedAction action;
  final bool busy;
  final VoidCallback onTap;

  static IconData _icon(Need need) => switch (need) {
        Need.notifications => Iconsax.notification,
        Need.location => Iconsax.location,
        Need.locationServices => Iconsax.gps,
        Need.activity => Iconsax.activity,
        Need.backgroundLocation => Iconsax.location_tick,
        Need.nearby => Iconsax.bluetooth,
        Need.batteryOptimization => Iconsax.battery_charging,
        Need.autostart => Iconsax.refresh_circle,
      };

  @override
  Widget build(BuildContext context) {
    final copy = needCopy(need);
    final done = action == NeedAction.none;
    final accent = done ? AppColors.success : AppColors.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(_icon(need), size: 20, color: accent),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        copy.title,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                      ),
                    ),
                    if (required && !done) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        'Required',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.warning),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  action == NeedAction.waitForLocation ? '${copy.body} Allow location first.' : copy.body,
                  style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary),
                ),
                if (!done) ...[
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    onPressed: busy || action == NeedAction.waitForLocation ? null : onTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
                      shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(switch (action) {
                      NeedAction.turnOn => 'Turn on',
                      NeedAction.allow || NeedAction.waitForLocation => 'Allow',
                      _ => 'Open settings',
                    }),
                  ),
                ],
              ],
            ),
          ),
          if (done) ...[
            const SizedBox(width: AppSpacing.sm),
            Icon(state == NeedState.checked ? Iconsax.tick_square : Iconsax.tick_circle, size: 22, color: AppColors.success),
          ],
        ],
      ),
    );
  }
}
