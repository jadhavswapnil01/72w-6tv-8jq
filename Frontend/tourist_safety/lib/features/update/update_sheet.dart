import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/theme/tokens.dart';
import '../../core/net/wifi_only.dart';
import '../../utils/app_colors.dart';
import 'update_download.dart';
import 'update_installer.dart';
import 'update_models.dart';
import 'update_service.dart';

/// Deletes updates left in the cache by earlier tries. Called when the app is up to date.
Future<void> tidyUpdates() async {
  try {
    final build = int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
    UpdateInstaller(dir: await getTemporaryDirectory()).clean(upToBuild: build); // from earlier versions of the app
    await UpdateDownload.instance.clean(upToBuild: build);
  } catch (e) {
    debugPrint('[update] tidy skipped: $e');
  }
}

/// Offers [offer] in a sheet, downloads it with progress when the user agrees and opens Android's installer.
/// "Later" is remembered for a day; a required update has no "Later" and cannot be dismissed.
/// The update to offer now, or null: the 6-hourly check, and an update that finished downloading in the
/// background at once (without waiting for the next check or behind a "Later"). Works signed in or out.
Future<UpdateOffer?> dueUpdate() async {
  final found = await UpdateService.instance.checkIfDue();
  if (found != null) return found;
  try {
    await UpdateDownload.instance.initialize();
    if (UpdateDownload.instance.state.value.phase == UpdatePhase.ready) {
      return await UpdateService.instance.checkIfDue(force: true);
    }
  } catch (_) {}
  return null;
}

Future<void> showUpdateFlow(BuildContext context, UpdateOffer offer) async {
  final installer = UpdateInstaller(dir: await getTemporaryDirectory());
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: !offer.required,
    enableDrag: !offer.required,
    showDragHandle: !offer.required,
    builder: (_) => PopScope(
      canPop: !offer.required,
      child: SafeArea(child: UpdateSheet(offer: offer, installer: installer)),
    ),
  );
}

enum _Step { offer, downloading, paused, ready, installing, needsPermission, failed }

class UpdateSheet extends StatefulWidget {
  const UpdateSheet({super.key, required this.offer, required this.installer, this.page = false});
  final UpdateOffer offer;
  final UpdateInstaller installer;

  /// Drawn as a full page (the update screen): every release it brings as a timeline, the buttons pinned
  /// at the bottom. Otherwise a sheet with swipeable cards.
  final bool page;

  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

/// The download itself belongs to [UpdateDownload] (the system downloader): leaving this page or closing the app
/// does not stop it. This only shows where it stands, and installs when the user asks.
class _UpdateSheetState extends State<UpdateSheet> {
  /// Steps of this page's own: installing, waiting for the install permission, an install that failed.
  _Step? _local;
  String _problem = '';
  String _current = '';

  /// The user tapped Update here: install as soon as the download is ready, if they are still on this page.
  bool _wantsInstall = false;

  final _downloads = UpdateDownload.instance;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _current = i.version);
    }).catchError((_) {});
    _downloads.state.addListener(_onDownload);
    unawaited(_downloads.initialize().catchError((Object e) => debugPrint('[update] downloader not ready: $e')));
  }

  @override
  void dispose() {
    _downloads.state.removeListener(_onDownload);
    super.dispose();
  }

  UpdateOffer get _o => widget.offer;

  String get _size => '${(_o.size / 1048576).toStringAsFixed(0)} MB';

  UpdateDownloadState get _dl => _downloads.stateFor(_o.build);

  _Step get _step =>
      _local ??
      switch (_dl.phase) {
        UpdatePhase.idle => _Step.offer,
        UpdatePhase.downloading || UpdatePhase.waiting || UpdatePhase.verifying => _Step.downloading,
        UpdatePhase.paused => _Step.paused,
        UpdatePhase.ready => _Step.ready,
        UpdatePhase.failed => _Step.failed,
      };

  String get _failure => _local == _Step.failed ? _problem : (_dl.error ?? 'The download did not finish. Tap Try again.');

  void _onDownload() {
    if (!mounted) return;
    setState(() {});
    final s = _dl;
    if (_wantsInstall && s.phase == UpdatePhase.ready && s.file != null) {
      _wantsInstall = false;
      unawaited(_install(s.file!));
    } else if (s.phase == UpdatePhase.failed) {
      _wantsInstall = false;
    }
  }

  Future<void> _update() async {
    HapticFeedback.selectionClick();
    setState(() => _local = null);
    final ready = _dl;
    if (ready.phase == UpdatePhase.ready && ready.file != null) {
      await _install(ready.file!);
      return;
    }
    _wantsInstall = true;
    try {
      await _downloads.start(_o, UpdateService.instance.downloadUri(_o));
    } catch (e) {
      debugPrint('[update] download not started: $e');
      _wantsInstall = false;
      if (mounted) _fail('The download could not start. Check your connection and tap Try again.');
    }
  }

  Future<void> _install(File file) async {
    if (!await widget.installer.canInstall()) {
      if (mounted) setState(() => _local = _Step.needsPermission);
      return;
    }
    if (!mounted) return;
    setState(() => _local = _Step.installing);
    await UpdateService.instance.rememberInstalling(_o); // the first start on it says what is new
    final result = await widget.installer.install(file);
    if (!mounted) return;
    switch (result) {
      case InstallResult.started:
        setState(() => _local = null);
        if (!_o.required && !widget.page) Navigator.of(context).maybePop();
      case InstallResult.differentSignature:
        _fail('Android will not install this update over the app on this phone because it was signed with a '
            'different key. Install Saarthi again from where you first got it.');
      case InstallResult.olderBuild:
        _fail('This phone already has a newer version of Saarthi.');
      case InstallResult.failed:
        _fail('Android could not start the installer. Try again.');
    }
  }

  void _fail(String message) => setState(() {
        _problem = message;
        _local = _Step.failed;
      });

  Future<void> _later() async {
    await UpdateService.instance.postpone(_o);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final busy = _step == _Step.installing;
    final showNotes = _step != _Step.downloading && _step != _Step.installing;
    final timeline = _o.timeline;
    final header = _header(context);
    final requiredNote = _o.required
        ? Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
            child: Text(
              'This version is too old to work with Saarthi\'s servers. Update to keep using the app.',
              style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
            ),
          )
        : const SizedBox.shrink();
    if (widget.page) {
      return Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, 0, AppSpacing.lg),
              children: [
                header,
                requiredNote,
                const SizedBox(height: AppSpacing.lg),
                ReleaseTimeline(releases: timeline),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6))),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                child: _actions(busy),
              ),
            ),
          ),
        ],
      );
    }
    final cards = [for (final r in timeline) ...r.highlights];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, AppSpacing.xs, 0, AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (showNotes) ...[
            requiredNote,
            if (cards.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Text(
                  timeline.length > 1 ? 'What is new since your version' : 'What is new',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _NoteCards(cards: cards.take(10).toList()),
            ],
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
            child: _actions(busy),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final skipped = _o.timeline.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.lg),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [scheme.primary, AppColors.lightPrimaryDark],
              ),
            ),
            child: const Icon(Iconsax.arrow_circle_up, color: Colors.white, size: 30),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _o.required ? 'Update required' : 'Update available',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _Chip(_current.isEmpty ? _o.name : '$_current  →  ${_o.name}', strong: true),
                    _Chip(_size),
                    if (skipped > 1) _Chip('$skipped updates in one'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(bool busy) {
    final theme = Theme.of(context);
    final step = _step;
    if (step == _Step.downloading || step == _Step.paused) {
      final dl = _dl;
      final paused = step == _Step.paused;
      final percent = (dl.progress * 100).round();
      final doneMb = (dl.progress * _o.size / 1048576).toStringAsFixed(0);
      final label = switch (dl.phase) {
        UpdatePhase.paused => 'Paused at $percent%  ·  $doneMb of $_size',
        UpdatePhase.waiting => '${WifiOnly.waiting}  ·  $percent%',
        UpdatePhase.verifying => 'Checking the download',
        _ => 'Downloading $percent%  ·  $doneMb of $_size',
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: (dl.progress == 0 && !paused) || dl.phase == UpdatePhase.verifying ? null : dl.progress,
              minHeight: 8,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: AppColors.textSecondary))),
              if (dl.phase != UpdatePhase.verifying)
                TextButton.icon(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    unawaited(paused ? _downloads.resume() : _downloads.pause());
                  },
                  icon: Icon(paused ? Iconsax.play : Iconsax.pause, size: 18),
                  label: Text(paused ? 'Resume' : 'Pause'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Icon(Iconsax.notification, size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  paused
                      ? 'Your progress is kept. Resume here or from the notification.'
                      : 'You can leave this page or close the app. It keeps downloading, and a notification says when it is ready.',
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          if (!_o.required && !widget.page)
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Continue in the background'),
              ),
            ),
        ],
      );
    }
    if (step == _Step.installing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: const LinearProgressIndicator(minHeight: 8),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Opening the installer', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (step == _Step.ready)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              children: [
                Icon(Iconsax.tick_circle, size: 18, color: AppColors.success),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Downloaded and checked. Installing takes a few seconds.',
                    style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        if (step == _Step.needsPermission)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Text(
              'Android needs your permission to install updates from Saarthi. Turn on "Allow from this source" '
              'on the next page, come back and tap Install. The download is kept.',
              style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
            ),
          ),
        if (step == _Step.failed)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Text(_failure, style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary)),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () async {
              if (step == _Step.needsPermission && !await widget.installer.canInstall()) {
                await widget.installer.openInstallSettings();
                return;
              }
              await _update();
            },
            child: Text(switch (step) {
              _Step.failed => 'Try again',
              _Step.ready || _Step.needsPermission => 'Install now',
              _ => 'Update now  ·  $_size',
            }),
          ),
        ),
        if (!_o.required && !widget.page)
          SizedBox(
            width: double.infinity,
            child: TextButton(onPressed: busy ? null : _later, child: const Text('Later')),
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.strong = false});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
      decoration: BoxDecoration(
        color: strong ? scheme.primary.withValues(alpha: 0.14) : AppColors.textSecondary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: strong ? AppColors.lightPrimaryDark : AppColors.textSecondary,
        ),
      ),
    );
  }
}

IconData _iconFor(String key) => switch (key) {
      'chat' => Iconsax.message,
      'sos' => Iconsax.warning_2,
      'map' => Iconsax.map,
      'bluetooth' => Iconsax.bluetooth,
      'shield' => Iconsax.shield_tick,
      'speed' => Iconsax.flash_1,
      'battery' => Iconsax.battery_full,
      'location' => Iconsax.location,
      'notification' => Iconsax.notification,
      'assistant' => Iconsax.cpu,
      'group' => Iconsax.people,
      'health' => Iconsax.health,
      'offline' => Iconsax.wifi,
      'update' => Iconsax.refresh,
      _ => Iconsax.star_1,
    };

Color _accentFor(String key, ColorScheme scheme) => switch (key) {
      'sos' => AppColors.error,
      'chat' || 'bluetooth' || 'notification' => AppColors.info,
      'map' || 'shield' || 'health' || 'location' => AppColors.success,
      'battery' || 'speed' => AppColors.warning,
      _ => scheme.primary,
    };

/// Swipeable cards, one per note: a coloured icon, the headline and a line of detail. The card in focus is full
/// size; its neighbours sit a little smaller and fainter so there is something to swipe toward.
class _NoteCards extends StatefulWidget {
  const _NoteCards({required this.cards});
  final List<UpdateNote> cards;

  @override
  State<_NoteCards> createState() => _NoteCardsState();
}

class _NoteCardsState extends State<_NoteCards> {
  late final PageController _page = PageController(viewportFraction: widget.cards.length > 1 ? 0.88 : 1);
  int _index = 0;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final many = widget.cards.length > 1;
    return Column(
      children: [
        SizedBox(
          height: 172,
          child: PageView.builder(
            controller: _page,
            padEnds: true,
            itemCount: widget.cards.length,
            onPageChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() => _index = i);
            },
            itemBuilder: (context, i) {
              final note = widget.cards[i];
              final accent = _accentFor(note.icon, scheme);
              return AnimatedBuilder(
                animation: _page,
                builder: (context, child) {
                  final at = _page.hasClients && _page.position.haveDimensions ? (_page.page ?? _index.toDouble()) : _index.toDouble();
                  final focus = (1 - (at - i).abs()).clamp(0.0, 1.0);
                  return Opacity(
                    opacity: 0.55 + 0.45 * focus,
                    child: Transform.scale(scale: 0.94 + 0.06 * focus, child: child),
                  );
                },
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: many ? AppSpacing.xs : AppSpacing.lg),
                  child: _NoteCard(note: note, accent: accent),
                ),
              );
            },
          ),
        ),
        if (many) ...[
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.cards.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _index ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == _index ? scheme.primary : AppColors.textSecondary.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, required this.accent});
  final UpdateNote note;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final icon = _iconFor(note.icon);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withValues(alpha: 0.16), accent.withValues(alpha: 0.05)],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Stack(
        children: [
          // A large, faint copy of the icon in the corner: the card's "illustration".
          Positioned(
            right: -14,
            bottom: -18,
            child: Icon(icon, size: 112, color: accent.withValues(alpha: 0.13)),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(AppRadii.md)),
                  child: Icon(icon, color: Colors.white, size: 24),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  note.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, height: 1.2, color: AppColors.textPrimary),
                ),
                if (note.detail.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      note.detail,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// Every release an update brings, newest first: the version, then one row per note. A row opens to its
/// detail on tap. Rows come in one after another the first time they show.
class ReleaseTimeline extends StatefulWidget {
  const ReleaseTimeline({super.key, required this.releases, this.installedBuild});

  final List<ReleaseNotes> releases;

  /// Marks that release "Installed" (the after-update view).
  final int? installedBuild;

  @override
  State<ReleaseTimeline> createState() => _ReleaseTimelineState();
}

class _ReleaseTimelineState extends State<ReleaseTimeline> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  final Set<String> _open = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
    } else if (_in.value == 0 && !_in.isAnimating) {
      _in.forward();
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    var row = 0;
    final total = widget.releases.fold<int>(0, (n, r) => n + r.highlights.length + 1).clamp(1, 1000);
    Widget staggered(Widget child) {
      final i = row++;
      final start = (i / total * 0.6).clamp(0.0, 0.6);
      final a = CurvedAnimation(parent: _in, curve: Interval(start, (start + 0.4).clamp(0.0, 1.0), curve: AppMotion.enter));
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(a), child: child),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (ri, release) in widget.releases.indexed) ...[
            staggered(
              Padding(
                padding: EdgeInsets.only(top: ri == 0 ? 0 : AppSpacing.lg, bottom: AppSpacing.sm),
                child: Row(
                  children: [
                    Text(
                      release.name.isEmpty ? 'Build ${release.build}' : 'Version ${release.name}',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    if (widget.installedBuild == release.build)
                      const _Chip('Installed', strong: true)
                    else if (ri == 0 && widget.installedBuild == null)
                      const _Chip('Newest', strong: true),
                  ],
                ),
              ),
            ),
            if (release.highlights.isEmpty)
              staggered(Text('Fixes and improvements.', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)))
            else
              for (final (ni, note) in release.highlights.indexed)
                staggered(_NoteRow(
                  note: note,
                  open: _open.contains('${release.build}/$ni'),
                  onTap: note.detail.isEmpty
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            final k = '${release.build}/$ni';
                            if (!_open.remove(k)) _open.add(k);
                          });
                        },
                )),
          ],
        ],
      ),
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.note, required this.open, required this.onTap});

  final UpdateNote note;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = _accentFor(note.icon, scheme);
    final icon = _iconFor(note.icon);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: Color.alphaBlend(accent.withValues(alpha: open ? 0.10 : 0.06), scheme.surface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: accent.withValues(alpha: open ? 0.4 : 0.2)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(AppRadii.md)),
                  child: Icon(icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: AnimatedSize(
                    duration: AppMotion.medium,
                    curve: AppMotion.standard,
                    alignment: Alignment.topLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(note.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.25)),
                        ),
                        if (note.detail.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              note.detail,
                              maxLines: open ? null : 1,
                              overflow: open ? TextOverflow.visible : TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (onTap != null)
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: AppMotion.medium,
                    child: Icon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The first start on a new build: what it brought, once.
Future<void> showWhatsNew(BuildContext context, List<ReleaseNotes> releases) async {
  if (releases.isEmpty) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final name = releases.first.name;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(color: AppColors.success.withValues(alpha: 0.14), shape: BoxShape.circle),
                      child: Icon(Iconsax.tick_circle, color: AppColors.success, size: 28),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name.isEmpty ? 'Saarthi is updated' : 'Updated to $name',
                            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text('Here is what is new', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: ReleaseTimeline(releases: releases, installedBuild: releases.first.build),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Start using it'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
