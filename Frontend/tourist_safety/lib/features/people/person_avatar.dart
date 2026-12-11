import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../utils/app_colors.dart';
import 'person_photos.dart';

/// "AK" from "Asha Kumar", "R" from "Ravi".
String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.first.characters.first + (parts.length > 1 ? parts.last.characters.first : '')).toUpperCase();
}

/// A person: their profile photo when they have one, otherwise their initials on a colour that
/// stays the same for them. [online] adds a green dot.
class PersonAvatar extends StatefulWidget {
  const PersonAvatar({
    super.key,
    required this.id,
    required this.name,
    this.radius = 20,
    this.online = false,
    this.photos,
  });

  final String id;
  final String name;
  final double radius;
  final bool online;

  /// Where photos come from (the app's cache when left out).
  final PersonPhotos? photos;

  @override
  State<PersonAvatar> createState() => _PersonAvatarState();
}

class _PersonAvatarState extends State<PersonAvatar> {
  late Future<File?> _photo;

  @override
  void initState() {
    super.initState();
    _photo = _load();
  }

  @override
  void didUpdateWidget(PersonAvatar old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _photo = _load();
  }

  Future<File?> _load() => (widget.photos ?? PersonPhotos.instance).photo(widget.id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = [
      (scheme.primaryContainer, scheme.onPrimaryContainer),
      (scheme.secondaryContainer, scheme.onSecondaryContainer),
      (scheme.tertiaryContainer, scheme.onTertiaryContainer),
    ];
    final (bg, ink) = colors[widget.name.codeUnits.fold(0, (a, b) => a + b) % colors.length];
    final r = widget.radius;
    return Semantics(
      label: widget.online ? '${widget.name}, online' : widget.name,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: r * 2,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            FutureBuilder<File?>(
              future: _photo,
              builder: (context, snap) {
                final file = snap.data;
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: file != null
                      ? CircleAvatar(
                          key: const ValueKey('photo'),
                          radius: r,
                          backgroundColor: bg,
                          backgroundImage: FileImage(file),
                          onBackgroundImageError: (_, _) {},
                        )
                      : CircleAvatar(
                          key: const ValueKey('initials'),
                          radius: r,
                          backgroundColor: bg,
                          child: Text(
                            initialsOf(widget.name),
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: r * 0.8,
                            ),
                          ),
                        ),
                );
              },
            ),
            if (widget.online)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: r * 0.55,
                  height: r * 0.55,
                  decoration: BoxDecoration(
                    color: AppColors.success,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.surface, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
