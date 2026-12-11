import 'package:material_ui/material_ui.dart';

import 'auth_state.dart';
import 'widgets/saarthi_mark.dart';

/// Shown for the few milliseconds it takes to read the stored token. Matches the native
/// splash (same background, same mark) so the hand-off is invisible.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    if (AuthState.instance.status == AuthStatus.unknown) {
      AuthState.instance.resolveLocally();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final display = View.of(context).display;
    final dy = splashMarkOffset(
      displayHeight: display.size.height / display.devicePixelRatio,
      viewHeight: MediaQuery.sizeOf(context).height,
    );
    return Scaffold(
      body: Center(
        child: Transform.translate(
          offset: Offset(0, dy),
          child: SaarthiMark(
            color: scheme.primary,
            checkColor: scheme.onPrimary,
          ),
        ),
      ),
    );
  }
}
