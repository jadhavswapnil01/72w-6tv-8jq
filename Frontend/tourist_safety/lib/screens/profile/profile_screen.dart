// lib/screens/profile/profile_screen.dart
//
// REPLACES the old file. Changes:
//   * collapsing header: the photo shrinks and travels into the bar (core/ui/collapsing_header)
//   * the photo is a shared element with Home's profile button (AvatarTags.me)
//   * loading skeleton, offline notice and an honest "unavailable" state (no more "Traveller")
//   * the photo is re-checked at most once a day (conditional request), not downloaded per open
//   * the theme switcher lives here (Appearance); the storage card lives in Settings
//     (this page links to them); the hand-timed ripple went with the switcher
//   * log out asks first and forgets what this phone cached about the account
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tourist_safety/app/nav/pending_location.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/features/settings/theme_choice.dart';
import 'package:tourist_safety/core/session/session_manager.dart';
import 'package:tourist_safety/core/ui/collapsing_header.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/core/ui/shared_avatar.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart' show GroupPanel, GroupSectionHeading;
import 'package:tourist_safety/features/people/person_safety.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';
import 'package:tourist_safety/widgets/app_feedback.dart';
import 'package:tourist_safety/models/user_model.dart';
import 'package:tourist_safety/screens/profile/edit_profile_screen.dart';
import 'package:tourist_safety/screens/profile/profile_cache.dart';
import 'package:tourist_safety/screens/profile/profile_header.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/profile_photo_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

enum _Status { loading, ready, unavailable }

class _ProfileScreenState extends State<ProfileScreen> {
  final _scroll = ScrollController();
  late final HeaderTitleFade _fade = HeaderTitleFade(scroll: _scroll);
  final _api = ApiService();
  final _db = DatabaseService();
  final _photos = ProfilePhotoService();

  _Status _status = _Status.loading;
  bool _offline = false;
  UserModel? _user;
  Map<String, dynamic>? _data;
  /// Start with what Home already shows (no placeholder name or initial during the hero flight).
  String? _photoPath = MeLook.current.value.photoPath;
  String? _version;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadVersion());
    MeLook.current.addListener(_onProfileChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
  }

  @override
  void dispose() {
    MeLook.current.removeListener(_onProfileChanged);
    _fade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static String? _text(Object? v) {
    final s = v is String ? v.trim() : null;
    return (s == null || s.isEmpty) ? null : s;
  }

  String? get _name => _text(_data?['name']) ?? _text(_user?.fullName) ?? _text(MeLook.current.value.name);
  String get _email => _text(_data?['email']) ?? _text(_user?.email) ?? '';

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.buildNumber.isEmpty ? info.version : '${info.version} (${info.buildNumber})');
    } catch (e) {
      debugPrint('[profile] version: $e');
    }
  }

  Future<void> _load() async {
    // 1. What the phone already has, at once.
    try {
      final user = await _db.getUserProfile();
      final cached = await ProfileCache.read();
      if (!mounted) return;
      if (user != null || cached != null) {
        setState(() {
          _user = user;
          _data ??= cached;
          _status = _Status.ready;
        });
      }
      final id = user?.id;
      if (id != null) {
        final path = await _photos.getCachedPhotoPath(id);
        if (mounted && path != null) setState(() => _photoPath = path);
        MeLook.update(photoPath: path);
      }
    } catch (e) {
      debugPrint('[profile] saved details: $e');
    }

    // 2. The server.
    try {
      final server = await _api.getMyProfile();
      final profile = server['profile'];
      if (profile is Map) {
        final map = Map<String, dynamic>.from(profile);
        unawaited(ProfileCache.write(map));
        MeLook.update(name: _text(map['name']));
        if (!mounted) return;
        setState(() {
          _data = map;
          _status = _Status.ready;
          _offline = false;
        });
      }
      if (mounted && _status == _Status.loading) {
        setState(() => _status = (_user != null || _data != null) ? _Status.ready : _Status.unavailable);
      }
      final tokenId = server['token_id'] as String? ?? _user?.id;
      if (tokenId != null) {
        // At most one conditional request a day; a full download only when the photo changed.
        final path = await _photos.fetchAndCacheProfilePhoto(tokenId);
        if (mounted && path != null && path != _photoPath) setState(() => _photoPath = path);
        MeLook.update(photoPath: path);
      }
    } catch (e) {
      debugPrint('[profile] server: $e');
      if (!mounted) return;
      setState(() {
        _offline = true;
        _status = (_user != null || _data != null) ? _Status.ready : _Status.unavailable;
      });
    }
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
  }

  Future<void> _edit() async {
    final changed = await context.push<bool>(
      Routes.profileEdit,
      extra: EditProfileArgs(data: _data ?? const {}, photoPath: _photoPath),
    );
    if (changed != true || !mounted) return;
    // The change shows at once (the edit page saved it on this phone); the server's copy follows.
    final cached = await ProfileCache.read();
    if (!mounted) return;
    setState(() {
      if (cached != null) _data = {...?_data, ...cached};
      _photoPath = MeLook.current.value.photoPath ?? _photoPath;
    });
  }

  /// The edit page's background save finished (or a photo landed): read the server's copy.
  void _onProfileChanged() {
    if (!mounted) return;
    final p = MeLook.current.value.photoPath;
    if (p != null && p != _photoPath) setState(() => _photoPath = p);
  }

  Future<void> _logout() async {
    if (SosController.instance.value.phase != SosPhase.idle) {
      AppFeedback.show(
        context,
        'Cancel your active SOS before logging out.',
        kind: FeedbackKind.error,
      );
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Log out?',
      message: 'You will need your phone number and a one-time code to sign in again.',
      confirmLabel: 'Log out',
      destructive: true,
      icon: Icons.logout_rounded,
    );
    if (!ok || !mounted) return;
    PendingLocation.clear();
    await ProfileCache.clear();
    MeLook.clear();
    await _photos.clearCache();
    await PersonSafety.instance.clear();
    await SessionManager.instance.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final tint = headerTint(context);
    _fade.barBottom = HeaderMetrics.barBottom(topPad);

    final name = _name;
    final loadingName = name == null && _status == _Status.loading;
    final shownName = name ?? (loadingName ? 'Loading your name' : 'Your profile');
    final nationality = _text(_data?['nationality']) ?? _text(_user?.nationality);
    final verified = _user?.isVerified == true;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          OverscrollBackdrop(controller: _scroll, color: tint, headerExtent: HeaderMetrics.maxExtent(topPad)),
          EntranceScope(
            child: CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: CollapsingAvatarHeader(
                  topPadding: topPad,
                  tint: tint,
                  titleFade: _fade,
                  title: shownName,
                  subtitle: _email.isEmpty ? null : _email,
                  leading: IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Edit profile',
                      icon: Icon(Iconsax.edit, color: scheme.primary),
                      onPressed: (_data == null && _user == null) ? null : _edit,
                    ),
                  ],
                  avatar: (size) => SharedAvatar(
                    tag: AvatarTags.me,
                    size: size,
                    builder: (s) => ProfileAvatar(name: name, photoPath: _photoPath, size: s),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: HeaderIdentity(
                  nameKey: _fade.anchor,
                  boxKey: _fade.identity,
                  name: shownName,
                  caption: _email.isEmpty ? null : _email,
                  tint: tint,
                  loading: loadingName,
                  children: [
                    if (verified || nationality != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (verified) _Badge(icon: Icons.verified, text: 'Verified', color: AppColors.success),
                            if (nationality != null) _Badge(icon: Iconsax.global, text: nationality, color: AppColors.info),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, bottomPad + 40),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(staggered([
                    if (_offline && _status == _Status.ready) const _Notice('Offline. Showing the details saved on this phone.'),
                    if (_status == _Status.unavailable) _Unavailable(onRetry: _load),
                    if (_status == _Status.loading && _data == null) _details(skeleton: true),
                    if (_data != null) _details(),
                    const GroupSectionHeading(title: 'Appearance'),
                    const GroupPanel(children: [ThemeChoice()]),
                    const GroupSectionHeading(title: 'Saarthi'),
                    _settingsList(),
                    const SizedBox(height: 32),
                    FilledButton.tonal(
                      onPressed: _logout,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: AppColors.error.withValues(alpha: 0.12),
                        foregroundColor: AppColors.error,
                      ),
                      child: const Text('Log out', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ])),
                ),
              ),
            ],
          ),
          ),
        ],
      ),
    );
  }

  Widget _details({bool skeleton = false}) {
    final d = _data ?? const <String, dynamic>{};
    final rows = <(IconData, String, String)>[
      if (skeleton || _text(d['mobile_number']) != null) (Icons.phone_outlined, 'Phone', _text(d['mobile_number']) ?? '+00 00000 00000'),
      if (skeleton || _email.isNotEmpty) (Iconsax.sms, 'Email', _email.isEmpty ? 'name@example.com' : _email),
      if (skeleton || _text(d['gender']) != null) (Iconsax.personalcard, 'Gender', _text(d['gender']) ?? 'Prefer not to say'),
      if (skeleton || _text(d['nationality']) != null) (Iconsax.global, 'Nationality', _text(d['nationality']) ?? 'Nationality'),
      if (_text(d['age_group']) != null) (Icons.cake_outlined, 'Age group', _text(d['age_group'])!),
      if (_text(d['tour_type']) != null) (Icons.explore_outlined, 'Trip type', _text(d['tour_type'])!),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final panel = GroupPanel(children: [for (final r in rows) _DetailRow(icon: r.$1, label: r.$2, value: r.$3)]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const GroupSectionHeading(title: 'Your details'),
        skeleton ? LoadingSkeleton(child: panel) : panel,
      ],
    );
  }

  Widget _settingsList() {
    return GroupPanel(
      children: [
        _NavTile(
          icon: Iconsax.setting_2,
          title: 'Settings',
          subtitle: 'Safety and tracking, emergency mesh, notifications, permissions',
          onTap: () => context.push(Routes.settings),
        ),
        _NavTile(
          icon: Icons.storage_outlined,
          title: 'Storage and data',
          subtitle: 'What Saarthi keeps on this phone',
          onTap: () => context.push(Routes.settingsStorage),
        ),
        _NavTile(
          icon: Iconsax.cpu,
          title: 'Offline assistant',
          subtitle: 'Models that let Saarthi answer with no internet',
          onTap: () => context.push(Routes.models),
        ),
        _NavTile(
          icon: Iconsax.shield_security,
          title: 'Privacy & account',
          subtitle: 'Sharing choices, data copy, delete account',
          onTap: () => context.push(Routes.settingsPrivacy),
        ),
        _NavTile(
          icon: Iconsax.info_circle,
          title: 'About Saarthi',
          subtitle: _version == null ? 'Version and licenses' : 'Version $_version',
          onTap: () => showAboutDialog(
            context: context,
            applicationName: 'Saarthi',
            applicationVersion: _version,
            applicationLegalese: 'Your travel companion: explore, plan and get around like a local, with safety that works even offline.',
          ),
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.2)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      ],
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md + 2),
      child: Row(
        children: [
          SizedBox(width: 44, child: Icon(icon, size: 20, color: scheme.onSurfaceVariant)),
          const SizedBox(width: AppSpacing.md),
          Text(label, style: theme.textTheme.bodyLarge),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: scheme.onSurface, size: 22),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: Text(subtitle, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
      trailing: Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.offlineAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded, size: 18, color: AppColors.offlineAccent),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: Theme.of(context).textTheme.bodySmall)),
        ],
      ),
    ),
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GroupPanel(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            children: [
              Icon(Icons.cloud_off_rounded, size: 32, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: AppSpacing.md),
              Text('Your profile could not be loaded', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Nothing is saved on this phone yet. Connect to the internet and try again.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Kept only because other files may still import it from here. Nothing in this
// file uses it any more; delete it when the analyzer shows no other user.
// ---------------------------------------------------------------------------
class CircularRevealClipper extends CustomClipper<Path> {
  final Offset center;
  final double radius;

  CircularRevealClipper({required this.center, required this.radius});

  @override
  Path getClip(Size size) => Path()..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(covariant CircularRevealClipper oldClipper) =>
      oldClipper.radius != radius || oldClipper.center != center;
}
