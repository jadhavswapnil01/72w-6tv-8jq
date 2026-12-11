import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';

import '../../../people/group_photos.dart';

/// Saarthi, beside its answers in a group.
class SaarthiMark extends StatelessWidget {
  const SaarthiMark({super.key, this.radius = 14});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Saarthi',
      excludeSemantics: true,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: scheme.tertiaryContainer,
        child: Icon(
          Iconsax.magic_star,
          size: radius,
          color: scheme.onTertiaryContainer,
        ),
      ),
    );
  }
}

/// A group: its photo when it has one, otherwise a group mark. A new photo shows as soon as the
/// app hears of it.
class GroupAvatar extends StatefulWidget {
  const GroupAvatar({
    super.key,
    required this.id,
    required this.name,
    this.radius = 20,
    this.photos,
  });

  final String id;
  final String name;
  final double radius;

  /// Where photos come from (the app's cache when left out).
  final GroupPhotos? photos;

  @override
  State<GroupAvatar> createState() => _GroupAvatarState();
}

class _GroupAvatarState extends State<GroupAvatar> {
  GroupPhotos get _photos => widget.photos ?? GroupPhotos.instance;
  late Future<File?> _photo = _photos.photo(widget.id);

  @override
  void initState() {
    super.initState();
    _photos.addListener(_reload);
  }

  @override
  void didUpdateWidget(GroupAvatar old) {
    super.didUpdateWidget(old);
    final was = old.photos ?? GroupPhotos.instance;
    if (was != _photos) {
      was.removeListener(_reload);
      _photos.addListener(_reload);
    }
    if (old.id != widget.id || was != _photos)
      _photo = _photos.photo(widget.id);
  }

  @override
  void dispose() {
    _photos.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _photo = _photos.photo(widget.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final r = widget.radius;
    return Semantics(
      label: widget.name,
      excludeSemantics: true,
      child: FutureBuilder<File?>(
        future: _photo,
        builder: (context, snap) {
          final file = snap.data;
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: file != null
                ? CircleAvatar(
                    key: ValueKey(file.path),
                    radius: r,
                    backgroundColor: scheme.primary.withValues(alpha: 0.14),
                    backgroundImage: FileImage(file),
                    onBackgroundImageError: (_, _) {},
                  )
                : CircleAvatar(
                    key: const ValueKey('mark'),
                    radius: r,
                    backgroundColor: scheme.primary.withValues(alpha: 0.14),
                    foregroundColor: scheme.primary,
                    child: Icon(Iconsax.people, size: r),
                  ),
          );
        },
      ),
    );
  }
}
