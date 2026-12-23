// The invite to a group: a code to scan, and the same invite as a link to send.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../../app/theme/tokens.dart';
import '../../../models/group_model.dart';
import '../../../widgets/app_qr_code.dart';
import '../../../widgets/loading_skeleton.dart';
import '../group_invite.dart';

/// One invite lets one person in. While the card is open it watches the group: as soon as somebody joined it says who,
/// and shows the next code, so friends can scan one after the other.
class InviteCard extends StatefulWidget {
  const InviteCard({
    super.key,
    required this.groupName,
    required this.create,
    required this.members,
    required this.known,
    this.onJoined,
    this.every = const Duration(seconds: 4),
  });

  final String groupName;

  /// Makes a new invite and returns its token.
  final Future<String> Function() create;

  /// The group's members now.
  final Future<List<GroupMemberModel>> Function() members;

  /// The members the page already shows.
  final List<GroupMemberModel> known;
  final ValueChanged<List<GroupMemberModel>>? onJoined;
  final Duration every;

  @override
  State<InviteCard> createState() => _InviteCardState();
}

class _InviteCardState extends State<InviteCard> {
  String? _token;
  bool _failed = false;
  String? _joined;
  late Set<String> _seen = {for (final m in widget.known) m.touristId};
  Timer? _watch;
  bool _looking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_make());
    _watch = Timer.periodic(widget.every, (_) => unawaited(_look()));
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _make() async {
    if (_failed) setState(() => _failed = false);
    try {
      final t = await widget.create();
      if (mounted) setState(() => _token = t);
    } catch (e) {
      debugPrint('[group] invite not made: $e');
      if (mounted) setState(() => _failed = _token == null);
    }
  }

  Future<void> _look() async {
    if (_looking || !mounted) return;
    _looking = true;
    try {
      final now = await widget.members();
      if (!mounted || now.isEmpty) return;
      // Nothing was known yet (the page was still loading): these are the members, not newcomers.
      final fresh = _seen.isEmpty ? const <GroupMemberModel>[] : [for (final m in now) if (!_seen.contains(m.touristId)) m];
      _seen = {for (final m in now) m.touristId};
      if (fresh.isEmpty) return;
      final names = [for (final m in fresh) m.name.trim().split(' ').first].where((n) => n.isNotEmpty).toList();
      setState(() => _joined = names.isEmpty ? 'Someone joined' : '${names.join(' and ')} joined');
      unawaited(HapticFeedback.mediumImpact());
      widget.onJoined?.call(now);
      await _make(); // the old code is used up
    } catch (_) {
      // Looked again in a few seconds.
    } finally {
      _looking = false;
    }
  }

  Future<void> _copy() async {
    final t = _token;
    if (t == null) return;
    await Clipboard.setData(ClipboardData(text: GroupInvite.link(t)));
    if (mounted) setState(() => _joined = 'Link copied');
  }

  Future<void> _share() async {
    final t = _token;
    if (t == null) return;
    if (!await GroupInvite.share(widget.groupName, t)) await _copy();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = _token;
    final Widget code = _failed
        ? SizedBox(
            width: 220,
            height: 220,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // The box is white in both themes (it holds the code).
                const Text(
                  'No connection for a new invite.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black87),
                ),
                TextButton(onPressed: () => unawaited(_make()), child: const Text('Try again')),
              ],
            ),
          )
        : token == null
            ? LoadingSkeleton(child: Bone.square(size: 220, borderRadius: AppRadii.mdAll))
            : AppQrCode(GroupInvite.link(token), key: ValueKey(token), size: 220, semanticsLabel: 'Invite code');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Invite to ${widget.groupName}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: AppSpacing.lg),
        ClipRRect(
          borderRadius: AppRadii.mdAll,
          child: ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: AnimatedSwitcher(duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium, child: code),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // One line that never moves the rest: how to use the code, or who just joined.
        Semantics(
          liveRegion: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(_joined == null ? Iconsax.scan_barcode : Icons.check_circle_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  _joined ?? 'Scan it in Saarthi > Messages',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _joined == null ? scheme.onSurfaceVariant : scheme.onSurface,
                    fontWeight: _joined == null ? null : FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: token == null ? null : () => unawaited(_copy()),
                icon: const Icon(Iconsax.copy, size: 18),
                label: const Text('Copy link'),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: FilledButton.icon(
                onPressed: token == null ? null : () => unawaited(_share()),
                icon: const Icon(Iconsax.share, size: 18),
                label: const Text('Send link'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
