// Opened by `saarthi://join?invite_token=...` (route /join). Without an invite it offers the camera and pasting.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/features/groups/ui/paste_invite.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class JoinGroupScreen extends StatefulWidget {
  const JoinGroupScreen({super.key, required this.inviteToken, this.accept});

  final String? inviteToken;

  /// Joins with a token (tests).
  final Future<Map<String, dynamic>> Function(String token)? accept;

  @override
  State<JoinGroupScreen> createState() => _JoinGroupScreenState();
}

class _JoinGroupScreenState extends State<JoinGroupScreen> {
  bool _busy = false;
  String? _error;

  String? get _token {
    final t = widget.inviteToken?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  Future<void> _paste() async {
    final token = await askForInvite(context);
    if (token != null && mounted) await _join(token);
  }

  Future<void> _join(String token) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await (widget.accept ?? GroupRepository.instance.acceptInvite)(token);
      if (!mounted) return;
      if (result['success'] != true) throw Exception(result['message'] ?? 'Failed to join group');
      final name = result['group_name'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            name is String ? 'Welcome to $name' : 'You joined the group',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      final id = result['group_id'];
      context.go(
        id is String && id.isNotEmpty ? Routes.group(id) : Routes.groups,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = GroupInvite.describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = _token;
    Widget busyOr(String label) => _busy
        ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary))
        : Text(label);
    return AppPage(
      title: token == null ? 'Join a group' : 'Group invite',
      fallbackRoute: Routes.groups,
      bodyBuilder: (context, inset) => Center(
        child: SingleChildScrollView(
          padding: inset.copyWith(left: AppSpacing.xl, right: AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(token == null ? Iconsax.scan_barcode : Iconsax.people, size: 56, color: scheme.primary),
              const SizedBox(height: AppSpacing.lg),
              Text(
                token == null ? 'Got an invite?' : 'Join this group?',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                token == null
                    ? 'Scan the code on a friend\'s phone, or paste the link they sent.'
                    : 'Members share their chat, SOS alerts and, when they choose, their live location.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
              ],
              const SizedBox(height: AppSpacing.xl),
              if (token == null) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => unawaited(context.push(Routes.scan)),
                    icon: const Icon(Iconsax.scan_barcode, size: 18),
                    label: busyOr('Scan a code'),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => unawaited(_paste()),
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text('Paste a link'),
                  ),
                ),
              ] else ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: _busy ? null : () => unawaited(_join(token)), child: busyOr('Join group')),
                ),
                TextButton(onPressed: _busy ? null : () => context.go(Routes.groups), child: const Text('Not now')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
