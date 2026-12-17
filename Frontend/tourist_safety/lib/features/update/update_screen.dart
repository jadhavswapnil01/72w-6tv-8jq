import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/theme/tokens.dart';
import '../../widgets/app_page.dart';
import 'update_installer.dart';
import 'update_models.dart';
import 'update_service.dart';
import 'update_sheet.dart';

/// The update page (Settings > Check for updates, and the "new version" notification): asks the server,
/// then shows everything the update brings and downloads it here; or says the app is up to date.
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});

  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  UpdateOffer? _offer;
  UpdateInstaller? _installer;
  bool _checking = true;
  String _version = '';

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _version = i.version);
    }).catchError((_) {});
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    final offer = await UpdateService.instance.checkIfDue(force: true);
    final installer = offer == null ? null : UpdateInstaller(dir: await getTemporaryDirectory());
    if (offer == null) unawaited(tidyUpdates());
    if (!mounted) return;
    setState(() {
      _offer = offer;
      _installer = installer;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    return AppPage(
      title: 'Updates',
      bodyBuilder: (context, inset) => Padding(
        padding: EdgeInsets.only(top: inset.top),
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
          switchInCurve: AppMotion.enter,
          child: _checking
              ? const _Checking(key: ValueKey('checking'))
              : offer == null
                  ? _UpToDate(
                      key: const ValueKey('ok'),
                      version: _version,
                      onCheck: _check,
                      recent: UpdateService.instance.recent,
                    )
                  : UpdateSheet(key: const ValueKey('offer'), offer: offer, installer: _installer!, page: true),
        ),
      ),
    );
  }
}

class _Checking extends StatelessWidget {
  const _Checking({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 3, color: scheme.primary)),
          const SizedBox(height: AppSpacing.lg),
          Text('Looking for a newer version', style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _UpToDate extends StatelessWidget {
  const _UpToDate({super.key, required this.version, required this.onCheck, this.recent = const []});

  final String version;
  final VoidCallback onCheck;

  /// The installed release first, then the ones before it.
  final List<ReleaseNotes> recent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const green = Color(0xFF10B981);
    final status = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.6, end: 1),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 500),
          curve: Curves.easeOutBack,
          builder: (context, s, child) => Transform.scale(scale: s, child: child),
          child: Container(
            width: recent.isEmpty ? 96 : 72,
            height: recent.isEmpty ? 96 : 72,
            decoration: BoxDecoration(color: green.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(Iconsax.tick_circle, color: green, size: recent.isEmpty ? 52 : 38),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text('Saarthi is up to date', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          version.isEmpty ? 'You have the newest version.' : 'You have version $version, the newest.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'A notification tells you when a new version is ready.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.lg),
        OutlinedButton.icon(
          onPressed: onCheck,
          icon: const Icon(Iconsax.refresh, size: 18),
          label: const Text('Check again'),
        ),
      ],
    );
    if (recent.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(AppSpacing.xl), child: status));
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xl,
        AppSpacing.lg,
        MediaQuery.paddingOf(context).bottom + AppSpacing.xl,
      ),
      children: [
        status,
        const SizedBox(height: AppSpacing.xl),
        Row(
          children: [
            Icon(Iconsax.document_text, size: 18, color: scheme.primary),
            const SizedBox(width: AppSpacing.sm),
            Text('What came in this version', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ReleaseTimeline(releases: recent, installedBuild: recent.first.build),
      ],
    );
  }
}
