import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/routes.dart';
import '../../../../app/theme/tokens.dart';
import '../../../../core/photos/photo_editor.dart';
import '../../../../services/api_service.dart';
import '../../../groups/group_repository.dart';
import '../../data/chat_models.dart';
import 'conversation_tile.dart';

/// Tap a picture in Messages and it opens large with what can be done with it: write, see the info, change the
/// photo (a group's admin) or open the live map (a group). Info opens the person's or the group's own page.
Future<void> showAvatarPeek(BuildContext context, ChatConversation c, {required VoidCallback onMessage}) {
  unawaited(HapticFeedback.selectionClick());
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: const Duration(milliseconds: 240),
    transitionBuilder: (context, a, _, child) {
      final t = Curves.easeOutBack.transform(a.value.clamp(0.0, 1.0));
      return FadeTransition(opacity: a, child: Transform.scale(scale: 0.82 + 0.18 * t, child: child));
    },
    pageBuilder: (context, _, _) => _AvatarPeek(conversation: c, onMessage: onMessage),
  );
}

class _AvatarPeek extends StatefulWidget {
  const _AvatarPeek({required this.conversation, required this.onMessage});

  final ChatConversation conversation;
  final VoidCallback onMessage;

  @override
  State<_AvatarPeek> createState() => _AvatarPeekState();
}

class _AvatarPeekState extends State<_AvatarPeek> {
  bool _admin = false;
  bool _busy = false;
  String? _members;

  ChatConversation get _c => widget.conversation;
  bool get _group => _c.kind == ConversationKind.group;

  @override
  void initState() {
    super.initState();
    final id = _c.groupId;
    if (_group && id != null) {
      unawaited(GroupRepository.instance.byId(id).then((g) {
        if (!mounted || g == null) return;
        setState(() {
          _admin = g.isAdmin;
        });
      }));
    }
  }

  void _go(String route) {
    final nav = Navigator.of(context);
    final router = GoRouter.of(context);
    nav.pop();
    unawaited(router.push<Object?>(route));
  }

  Future<void> _change() async {
    final id = _c.groupId;
    if (id == null) return;
    final picked = await PhotoEditor.pick(context, ImageSource.gallery, maxWidth: 1600, imageQuality: 88);
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ApiService().setGroupPhoto(id, File(picked));
      messenger?.showSnackBar(const SnackBar(content: Text('Group photo changed')));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(content: Text('Could not change the photo. Check your connection and try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final size = (width * 0.62).clamp(180.0, 280.0);
    return Center(
      child: Material(
        color: scheme.surface,
        elevation: 12,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.xl)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width * 0.82,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xl, AppSpacing.lg, AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    ConversationAvatar(conversation: _c, radius: size / 2),
                    if (_busy) const CircularProgressIndicator(),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  _c.title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  _members ?? (_group ? 'Group' : 'Chat'),
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: AppSpacing.lg,
                  runSpacing: AppSpacing.md,
                  children: [
                    _Action(
                      icon: Iconsax.message_text_1,
                      label: 'Message',
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onMessage();
                      },
                    ),
                    _Action(
                      icon: Iconsax.info_circle,
                      label: 'Info',
                      onTap: () {
                        final id = _c.groupId, peer = _c.peerId;
                        if (_group && id != null) {
                          _go(Routes.group(id));
                        } else if (peer != null) {
                          _go(Routes.person(peer, name: _c.title, conversation: _c.id));
                        }
                      },
                    ),
                    if (_group && _admin)
                      _Action(icon: Iconsax.camera, label: 'Change', onTap: _busy ? null : _change),
                    if (_group && _c.groupId != null)
                      _Action(icon: Iconsax.location, label: 'Live map', onTap: () => _go(Routes.groupMap(_c.groupId!))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: SizedBox(
          width: 64,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary.withValues(alpha: onTap == null ? 0.05 : 0.12)),
                child: Icon(icon, size: 22, color: scheme.primary),
              ),
              const SizedBox(height: 6),
              Text(label, maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
