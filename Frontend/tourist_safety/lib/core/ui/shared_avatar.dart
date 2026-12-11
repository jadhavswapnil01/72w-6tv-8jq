// lib/core/ui/shared_avatar.dart
import 'package:material_ui/material_ui.dart';

/// Hero tags for avatars that travel between screens. One tag per avatar per screen: two heroes
/// with the same tag in the same route is an error, so only put a [SharedAvatar] where the
/// avatar is the single, obvious "source" of a screen (Home's profile button, a group card, a
/// chat header), never on every avatar in a list of messages.
abstract final class AvatarTags {
  static const me = 'avatar:me';
  static String person(String id) => 'avatar:person:$id';
  static String group(String id) => 'avatar:group:$id';
}

/// An avatar that flies to the same avatar on the next screen (and back).
///
/// [builder] draws the avatar at any size. During the flight the shuttle is rebuilt at the size
/// of the moving rectangle, so the picture scales smoothly instead of staying at its start size
/// and jumping at the end (which is what a plain Hero around a fixed-radius CircleAvatar does).
///
/// With "remove animations" on, no Hero is built and the avatar simply appears.
class SharedAvatar extends StatelessWidget {
  const SharedAvatar({super.key, required this.tag, required this.size, required this.builder});

  final Object tag;
  final double size;
  final Widget Function(double size) builder;

  @override
  Widget build(BuildContext context) {
    final avatar = SizedBox.square(dimension: size, child: builder(size));
    if (MediaQuery.disableAnimationsOf(context)) return avatar;
    return Hero(
      tag: tag,
      flightShuttleBuilder: (flightContext, animation, direction, fromContext, toContext) => LayoutBuilder(
        builder: (context, box) {
          final side = box.biggest.shortestSide;
          return builder(side.isFinite && side > 0 ? side : size);
        },
      ),
      child: avatar,
    );
  }
}
