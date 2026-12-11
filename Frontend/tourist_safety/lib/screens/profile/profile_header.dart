// lib/screens/profile/profile_header.dart
//
// REPLACES the old file. The pinned bar and hero moved to lib/core/ui/collapsing_header.dart
// (shared with the group page and other people's profiles). What stays here is the user's own
// avatar. ProfileTopBar, ProfileHero and profileTitleOpacity are gone: delete or rewrite any
// test that used them.
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../utils/app_colors.dart';

/// Kept for callers that still want the old tint.
Color profileHeaderColor() => Color.alphaBlend(AppColors.primary.withValues(alpha: 0.15), AppColors.background);

/// The user's photo, or their initial on the brand colour.
///
/// The photo is always decoded at the same width, whatever size it is drawn at: the collapsing
/// header and the hero flight draw it at a new size every frame, and a new decode width per
/// frame would decode the file again every frame.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.name, required this.photoPath, required this.size});

  static const _decodeWidth = 320;

  final String name;
  final String? photoPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : '?';
    Widget initials() => ColoredBox(
      color: AppColors.primary,
      child: Center(
        child: Text(initial, style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w700, color: Colors.white)),
      ),
    );
    final path = photoPath;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: path == null
            ? initials()
            : Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: _decodeWidth,
                gaplessPlayback: true,
                errorBuilder: (context, error, stack) => initials(),
              ),
      ),
    );
  }
}
