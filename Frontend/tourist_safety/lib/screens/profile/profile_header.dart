// lib/screens/profile/profile_header.dart
//
// The user's own avatar, the same everywhere it is drawn (Home's profile button, the profile page, the
// hero flight between them): same initials, same colours, text that scales with the circle.
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../utils/app_colors.dart';

/// Kept for callers that still want the old tint.
Color profileHeaderColor() => Color.alphaBlend(AppColors.primary.withValues(alpha: 0.15), AppColors.background);

/// Up to two initials ("Asha Rao" -> "AR"); empty when there is no usable name.
String initialsOf(String? name) {
  final parts = (name ?? '').trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '';
  String first(String p) => String.fromCharCode(p.runes.first).toUpperCase();
  return parts.length == 1 ? first(parts.first) : first(parts.first) + first(parts.last);
}

/// What the app knows about the signed-in user's look, kept in memory so a screen opening it (the profile
/// page, mid hero flight) starts with the real name and photo instead of a placeholder.
abstract final class MeLook {
  static final ValueNotifier<({String? name, String? photoPath})> current =
      ValueNotifier((name: null, photoPath: null));

  static void update({String? name, String? photoPath, bool clearPhoto = false}) {
    final now = current.value;
    final n = (name ?? '').trim().isEmpty ? now.name : name!.trim();
    final p = clearPhoto ? null : (photoPath ?? now.photoPath);
    if (n != now.name || p != now.photoPath) current.value = (name: n, photoPath: p);
  }

  static void clear() => current.value = (name: null, photoPath: null);
}

/// The user's photo, or their initials on the brand colour (a person icon when the name is not known yet).
///
/// The photo is always decoded at the same width, whatever size it is drawn at: the collapsing header and
/// the hero flight draw it at a new size every frame, and a new decode width per frame would decode the
/// file again every frame. The initials are fitted into the circle, so no size (a flight's first frames
/// included) can make them overflow.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.name, required this.photoPath, required this.size});

  static const _decodeWidth = 320;

  final String? name;
  final String? photoPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = initialsOf(name);
    Widget fallback() => ColoredBox(
          color: AppColors.primary,
          child: Padding(
            padding: EdgeInsets.all(size * 0.24),
            child: FittedBox(
              child: initials.isEmpty
                  ? const Icon(Icons.person_rounded, color: Colors.white)
                  : Text(
                      initials,
                      maxLines: 1,
                      textScaler: TextScaler.noScaling, // the circle sets the size, not the text setting
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white, height: 1),
                    ),
            ),
          ),
        );
    final path = photoPath;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: path == null
            ? fallback()
            : Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: _decodeWidth,
                gaplessPlayback: true,
                errorBuilder: (context, error, stack) => fallback(),
              ),
      ),
    );
  }
}
