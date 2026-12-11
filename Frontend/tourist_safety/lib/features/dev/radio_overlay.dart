import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import 'dev_flags.dart';

/// Debug builds only (developer switch "radio overlay"): a small panel over every screen showing what the
/// radio is doing, polled every 3 s: who owned the last advertising slots and how many chat items are on duty.
class RadioOverlay extends StatelessWidget {
  const RadioOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) return child;
    return ValueListenableBuilder<DevFlags>(
      valueListenable: DevFlagsService.instance.flags,
      builder: (context, flags, _) => Stack(
        textDirection: TextDirection.ltr,
        children: [
          Positioned.fill(child: child),
          if (flags.radioOverlay)
            const Positioned(left: 8, bottom: 96, child: IgnorePointer(child: _Panel())),
        ],
      ),
    );
  }
}

class _Panel extends StatefulWidget {
  const _Panel();

  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
  Timer? _timer;
  MeshInfo? _info;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
  }

  Future<void> _poll() async {
    try {
      final i = await SaarthiCore.getMeshState();
      if (mounted) setState(() => _info = i);
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    final slots = (i?.slots ?? const <String?>[]).whereType<String>().map((s) => s == 'sos' ? 'S' : 'C').join(' ');
    return DecoratedBox(
      decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          'slots ${slots.isEmpty ? '-' : slots}\non duty ${i?.dutyItems ?? 0}'
          '  air ${i?.advertising == true ? 'on' : 'off'}  scan ${i?.scanning == true ? 'on' : 'off'}',
          style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.3, fontFamily: 'monospace', decoration: TextDecoration.none),
        ),
      ),
    );
  }
}
