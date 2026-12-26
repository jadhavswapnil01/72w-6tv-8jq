import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/app_theme.dart' show kAppFontFamily;
import '../../app/theme/tokens.dart';
import '../../core/emergency/emergency_numbers.dart';
import '../../core/net/connectivity_service.dart';
import '../../utils/app_colors.dart';
import '../mesh/mesh_radio_actions.dart';
import '../safety/checkin_ui.dart';
import '../safety/ride_check.dart';
import '../mesh/mesh_radio_status.dart';
import 'sos_controller.dart';
import 'sos_countdown_dialog.dart';
import 'sos_fallback.dart';
import 'sos_hold_button.dart';
import 'sos_preflight.dart';
import 'package:tourist_safety/widgets/app_page.dart';

Future<void> _dial(String number) async {
  await launchUrl(Uri(scheme: 'tel', path: number));
}

/// Emergency SOS (route `/sos`): choose what happened, hold 5 s (or use the countdown) to send; while it
/// is out, what reached whom, and "I'm safe" (no confirmation in the first 60 s).
/// Route `/sos/countdown` (the Quick Settings tile) opens straight into the countdown.
class SosScreen extends StatefulWidget {
  SosScreen({
    super.key,
    SosController? controller,
    this.haptics = const DeviceSosHaptics(),
    this.call = _dial,
    this.autoCountdown = false,
  }) : controller = controller ?? SosController.instance;

  final SosController controller;
  final SosHaptics haptics;
  final Future<void> Function(String number) call;

  /// Start the countdown as soon as the screen opens.
  final bool autoCountdown;

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> {
  SosKind _kind = SosKind.general;
  EmergencyNumbers _numbers = EmergencyNumbers.fallback;
  bool _counting = false;

  SosController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_c.restore());
    unawaited(
      EmergencyNumbers.detect().then((n) {
        if (mounted) setState(() => _numbers = n);
      }),
    );
    if (widget.autoCountdown) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_sendWithCountdown()),
      );
    }
  }

  /// The way to send without holding: a countdown with a big Cancel.
  Future<void> _sendWithCountdown() async {
    if (_counting || _c.active || !mounted) return;
    _counting = true;
    try {
      final go = await showSosCountdown(context, haptics: widget.haptics);
      if (go && mounted) unawaited(_c.trigger(_kind));
    } finally {
      _counting = false;
    }
  }

  Future<void> _imSafe() async {
    if (_c.needsConfirmation) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cancel your SOS?'),
          content: const Text(
            'Only cancel if you are safe. Authorities, your groups and phones nearby will be told.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep SOS on'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Cancel SOS'),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    await _c.cancel();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Emergency SOS',
      bodyBuilder: (context, inset) => Padding(
        padding: EdgeInsets.only(top: inset.top - AppSpacing.md),
        child: SafeArea(
          top: false,
          child: ValueListenableBuilder<SosState>(
            valueListenable: _c,
            builder: (context, s, _) => AnimatedSwitcher(
              duration: AppMotion.medium,
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              child: s.phase == SosPhase.idle ? _idle() : _active(s),
            ),
          ),
        ),
      ),
    );
  }

  /// Emergency numbers for the country the phone is in: the general one, and a tourist helpline if there is one.
  List<Widget> _callButtons() {
    final n = _numbers;
    return [
      _CallButton(
        label: 'Call ${n.general}',
        onCall: () => widget.call(n.general),
      ),
      if (n.tourist case final t?) ...[
        const SizedBox(height: AppSpacing.sm),
        _CallButton(
          label: 'Tourist helpline $t',
          icon: Iconsax.info_circle,
          onCall: () => widget.call(t),
        ),
      ],
    ];
  }

  Widget _idle() => ListView(
    key: const ValueKey('idle'),
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.sm,
      AppSpacing.lg,
      AppSpacing.xxl,
    ),
    children: [
      // What happens when it is sent: three tiles, not a paragraph.
      StreamBuilder<NetState>(
        stream: ConnectivityService.instance.states,
        initialData: ConnectivityService.instance.current,
        builder: (context, net) {
          final off = net.data?.offline ?? false;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _Reach(icon: Iconsax.building_4, label: off ? 'Authorities, once online' : 'Authorities alerted', waits: off)),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: _Reach(icon: Iconsax.people, label: off ? 'Your groups, once online' : 'Your groups told', waits: off)),
              const SizedBox(width: AppSpacing.sm),
              const Expanded(child: _Reach(icon: Iconsax.bluetooth_2, label: 'Phones nearby relay it')),
            ],
          );
        },
      ),
      const SizedBox(height: AppSpacing.lg),
      SosPreflight(),
      const SizedBox(height: AppSpacing.lg),
      Text(
        'What happened?',
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final k in SosKind.values)
            ChoiceChip(
              avatar: Icon(_kindIcon(k), size: 16),
              label: Text(k.label),
              selected: _kind == k,
              onSelected: (_) => setState(() => _kind = k),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.xxl),
      Center(
        child: SosHoldButton(
          haptics: widget.haptics,
          onSent: () => unawaited(_c.trigger(_kind)),
          onAccessibleActivate: () => unawaited(_sendWithCountdown()),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Center(
        child: TextButton(
          onPressed: () => unawaited(_sendWithCountdown()),
          child: const Text("Can't hold? Send with a 5 second countdown"),
        ),
      ),
      const SizedBox(height: AppSpacing.xl),
      ..._callButtons(),
      const SizedBox(height: AppSpacing.sm),
      OutlinedButton.icon(
        onPressed: () => unawaited(GoRouter.of(context).push(Routes.help)),
        icon: const Icon(Iconsax.health, size: 18),
        label: const Text('Nearest hospital, lost passport or phone'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      ),
      const SizedBox(height: AppSpacing.xl),
      const WalkMeHomeTile(),
      const RideCheckTile(),
    ],
  );

  String _relayText(SosState s) {
    if (!s.mesh) return 'Bluetooth relay not available';
    return switch (s.relay) {
      SosRelay.ok => 'Phones nearby are passing it on',
      SosRelay.unknown || SosRelay.starting => 'Starting the Bluetooth relay',
      _ => sosRelayProblem(s.relay) ?? 'Bluetooth relay not working',
    };
  }

  /// The big words never promise more than is so: somebody may wait for help because of them.
  String _headline(SosState s) => s.phase == SosPhase.sending
      ? 'Sending SOS'
      : s.online
      ? 'SOS sent'
      : s.relaying
      ? 'Sending over Bluetooth'
      : 'Not sent yet';

  Widget _active(SosState s) {
    final sent = s.sentAt;
    final at = s.at;
    final accuracy = at?.accuracyM;
    final fixLabel = s.mesh ? sosRelayFixLabel(s.relay) : null;
    return ListView(
      key: const ValueKey('active'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      children: [
        Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: AppColors.error,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                _headline(s),
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        if (sent != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              '${s.kind.label} · ${s.online ? 'sent at' : 'trying since'} ${TimeOfDay.fromDateTime(sent).format(context)}',
              style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
            ),
          ),
        const SizedBox(height: AppSpacing.xl),
        _StatusRow(
          icon: Iconsax.global,
          ok: s.online,
          text: s.online
              ? 'Authorities and your groups are alerted'
              : 'Not reached Saarthi yet',
        ),
        _StatusRow(
          icon: Iconsax.bluetooth,
          ok: s.relaying,
          text: _relayText(s),
        ),
        if (fixLabel != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => unawaited(fixSosRelay(s.relay)),
              child: Text(fixLabel),
            ),
          ),
        _StatusRow(
          icon: Iconsax.location,
          ok: at != null,
          text: at == null
              ? 'Finding your location'
              : accuracy == null
              ? 'Location shared, updated every 20 seconds'
              : 'Location within ${accuracy.round()} m, updated every 20 seconds',
        ),
        if (s.note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: Text(
              note,
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: AppColors.warning,
              ),
            ),
          ),
        if (!s.online) ...[
          const SizedBox(height: AppSpacing.lg),
          SosFallbackCard(state: s, numbers: _numbers),
        ],
        const SizedBox(height: AppSpacing.xxl),
        FilledButton.icon(
          onPressed: _imSafe,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.success,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(56),
            shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
            textStyle: const TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          icon: const Icon(Iconsax.shield_tick),
          label: const Text("I'm safe, cancel SOS"),
        ),
        const SizedBox(height: AppSpacing.md),
        ..._callButtons(),
      ],
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.icon, required this.ok, required this.text});

  final IconData icon;
  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Row(
      children: [
        Icon(
          icon,
          size: 22,
          color: ok ? AppColors.success : AppColors.textSecondary,
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 15,
              color: ok ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.onCall,
    required this.label,
    this.icon = Iconsax.call,
  });

  final VoidCallback onCall;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onCall,
    style: OutlinedButton.styleFrom(
      foregroundColor: AppColors.error,
      side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
      minimumSize: const Size.fromHeight(52),
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
    ),
    icon: Icon(icon),
    label: Text(label),
  );
}

IconData _kindIcon(SosKind k) => switch (k) {
  SosKind.general => Iconsax.danger,
  SosKind.medical => Iconsax.health,
  SosKind.accident => Iconsax.car,
  SosKind.harassment => Iconsax.profile_2user,
  SosKind.lost => Iconsax.location_cross,
  SosKind.fire => Icons.local_fire_department_outlined,
  SosKind.disaster => Iconsax.cloud_lightning,
};

/// Who an SOS reaches: an icon and a few words.
class _Reach extends StatelessWidget {
  const _Reach({required this.icon, required this.label, this.waits = false});

  final IconData icon;
  final String label;

  /// Not now: only when there is internet again.
  final bool waits;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: AppSpacing.sm),
    decoration: BoxDecoration(
      color: (waits ? AppColors.textSecondary : AppColors.error).withValues(alpha: 0.06),
      borderRadius: AppRadii.mdAll,
      border: Border.all(color: (waits ? AppColors.textSecondary : AppColors.error).withValues(alpha: 0.14)),
    ),
    child: Column(
      children: [
        Icon(icon, size: 22, color: waits ? AppColors.textSecondary : AppColors.errorText),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w600, color: waits ? AppColors.textSecondary : AppColors.textPrimary),
        ),
      ],
    ),
  );
}
