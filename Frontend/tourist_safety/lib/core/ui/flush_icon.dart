import 'package:material_ui/material_ui.dart';

/// [Icon] for the few Iconsax signs that sit on code points meaning "accent" (the filled tick, the filled route).
/// The text engine gives an accent no width of its own, so [Icon], which centres the sign, paints it half its size too
/// far right. This moves it back; every other icon is drawn as usual.
class FlushIcon extends StatelessWidget {
  const FlushIcon(this.icon, {super.key, this.size, this.color, this.semanticLabel});

  final IconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  static final _mark = RegExp(r'^\p{M}$', unicode: true);
  static final _known = <int, bool>{};

  /// Whether the sign has no width of its own.
  static bool isMark(int codePoint) =>
      _known[codePoint] ??= _mark.hasMatch(String.fromCharCode(codePoint));

  @override
  Widget build(BuildContext context) {
    final sign = Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
    if (!isMark(icon.codePoint)) return sign;
    final side = size ?? IconTheme.of(context).size ?? 24;
    return Transform.translate(offset: Offset(-side / 2, 0), child: sign);
  }
}
