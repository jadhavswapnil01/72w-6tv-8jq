// lib/screens/groups/join_group_screen.dart
//
// NEW FILE (C-GRP 2). Opened by `saarthi://join?invite_token=...` (route /join).

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/widgets/app_page.dart';

class JoinGroupScreen extends StatefulWidget {
  const JoinGroupScreen({super.key, required this.inviteToken});

  final String? inviteToken;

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

  Future<void> _join() async {
    final token = _token;
    if (token == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await GroupRepository.instance.acceptInvite(token);
      if (!mounted) return;
      if (result['success'] != true)
        throw Exception(result['message'] ?? 'Failed to join group');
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
    final valid = _token != null;
    return AppPage(
      title: 'Group invite',
      fallbackRoute: Routes.groups,
      bodyBuilder: (context, inset) => Center(
        child: SingleChildScrollView(
          padding: inset.copyWith(left: AppSpacing.xl, right: AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                valid ? Iconsax.people : Iconsax.warning_2,
                size: 56,
                color: valid ? scheme.primary : scheme.error,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                valid ? 'Join this group?' : 'This invite link is not valid',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                valid
                    ? 'Members share their chat, SOS alerts and, when they choose, their live location.'
                    : 'Ask the person who invited you for a new link or QR code.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.error),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              if (valid)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _join,
                    child: _busy
                        ? SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onPrimary,
                            ),
                          )
                        : const Text('Join group'),
                  ),
                ),
              TextButton(
                onPressed: _busy ? null : () => context.go(Routes.groups),
                child: Text(valid ? 'Not now' : 'Open groups'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
