import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Placeholder content shown as a skeleton while a section loads. Nothing shows for the first
/// [delay], so a quick load (the phone's own database) does not flash placeholders.
class LoadingSkeleton extends StatefulWidget {
  const LoadingSkeleton({super.key, required this.child, this.delay = defaultDelay});

  static const defaultDelay = Duration(milliseconds: 150);

  /// Placeholder widgets shaped like the real content.
  final Widget child;
  final Duration delay;

  @override
  State<LoadingSkeleton> createState() => _LoadingSkeletonState();
}

class _LoadingSkeletonState extends State<LoadingSkeleton> {
  Timer? _timer;
  late bool _shown = widget.delay == Duration.zero;

  @override
  void initState() {
    super.initState();
    if (!_shown) {
      _timer = Timer(widget.delay, () {
        if (mounted) setState(() => _shown = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _shown
      ? Skeletonizer(child: ExcludeSemantics(child: widget.child))
      : const SizedBox.shrink();
}
