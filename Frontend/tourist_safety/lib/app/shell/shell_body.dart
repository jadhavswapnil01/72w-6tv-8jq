import 'package:flutter/widgets.dart';

/// The tab pages under the shell's Scaffold, with room for the SOS banner when it shows.
///
/// Everything is read from this widget's own context, under the Scaffold: the Scaffold has made
/// room for the keyboard and taken it out of the MediaQuery. A MediaQuery rebuilt from a context
/// above the Scaffold would put the keyboard back, and every page with a Scaffold of its own would
/// make room for it a second time (a blank band the keyboard's height above it).
class ShellBody extends StatelessWidget {
  const ShellBody({super.key, required this.bannerSpace, required this.child});

  /// The SOS banner's height and the gap under it; null when there is no banner.
  final double? bannerSpace;
  final Widget child;

  /// The same widgets with or without the banner, only their values change: a different shape
  /// would rebuild every page from scratch and send the pager back to its first page.
  @override
  Widget build(BuildContext context) {
    final banner = bannerSpace;
    return Padding(
      padding: EdgeInsets.only(
        top: banner == null ? 0 : MediaQuery.paddingOf(context).top + banner,
      ),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: banner != null,
        child: child,
      ),
    );
  }
}
