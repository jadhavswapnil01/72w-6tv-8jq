// lib/features/photo_ideas/frame_camera.dart
//
// A camera with the framing of an idea as a faint outline over it. The picture goes into the gallery like any other; nothing is sent.
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../app/theme/tokens.dart';
import '../../widgets/app_feedback.dart';
import '../flex/media.dart';
import 'frames.dart';
import 'photo_ideas.dart';

class FrameCamera extends StatefulWidget {
  const FrameCamera(this.idea, {super.key});

  final PhotoIdea idea;

  static Future<void> open(BuildContext context, PhotoIdea idea) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => FrameCamera(idea)));

  @override
  State<FrameCamera> createState() => _FrameCameraState();
}

class _FrameCameraState extends State<FrameCamera> with WidgetsBindingObserver {
  List<CameraDescription> _all = const [];
  CameraController? _camera;
  String? _refused;
  bool _lines = true, _busy = false, _starting = false;
  CameraLensDirection _side = CameraLensDirection.back;
  int _wait = 0, _left = 0;
  Timer? _count;
  File? _last;
  double _zoom = 1, _zoomFrom = 1, _zoomMost = 1;
  Offset? _focus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
    unawaited(_start());
  }

  /// Also comes back from the background, and from Android's question whether the camera may be used: only one at a time.
  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    try {
      if (_all.isEmpty) _all = await availableCameras();
      final d = _all.where((c) => c.lensDirection == _side).firstOrNull ?? _all.firstOrNull;
      if (d == null) throw CameraException('NoCamera', null);
      final c = CameraController(d, ResolutionPreset.max, enableAudio: false);
      await c.initialize();
      final most = await c.getMaxZoomLevel();
      if (!mounted) return await c.dispose();
      setState(() {
        _camera = c;
        _refused = null;
        _zoom = 1;
        _zoomMost = most.clamp(1, 8).toDouble();
      });
    } on Exception catch (e) {
      final code = e is CameraException ? e.code : '$e';
      debugPrint('[frame] $code');
      if (mounted) {
        setState(
          () => _refused = switch (code) {
            'NoCamera' => 'This phone shows no camera.',
            final c when c.startsWith('CameraAccess') => 'Saarthi may not use the camera.',
            _ => 'The camera did not start.',
          },
        );
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _turn() async {
    final c = _camera, to = _side == CameraLensDirection.back ? CameraLensDirection.front : CameraLensDirection.back;
    final d = _all.where((x) => x.lensDirection == to).firstOrNull;
    if (c == null || d == null || _starting) return;
    _starting = true;
    try {
      await c.setDescription(d);
      final most = await c.getMaxZoomLevel();
      if (mounted) {
        setState(() {
          _side = to;
          _zoom = 1;
          _zoomMost = most.clamp(1, 8).toDouble();
        });
      }
    } on CameraException catch (e) {
      debugPrint('[frame] turn: ${e.code}');
    } finally {
      _starting = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _camera;
    if (state == AppLifecycleState.inactive && c != null) {
      _stopCount();
      setState(() => _camera = null);
      unawaited(c.dispose());
    } else if (state == AppLifecycleState.resumed && c == null) {
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _count?.cancel();
    unawaited(_camera?.dispose());
    unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  void _stopCount() {
    _count?.cancel();
    _count = null;
    if (mounted) setState(() => _left = 0);
  }

  void _press() {
    if (_count != null) return _stopCount();
    if (_wait == 0) return unawaited(_take());
    setState(() => _left = _wait);
    _count = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left > 1) return setState(() => _left--);
      _stopCount();
      unawaited(_take());
    });
  }

  Future<void> _take() async {
    final c = _camera;
    if (c == null || !c.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      unawaited(HapticFeedback.mediumImpact());
      final shot = await c.takePicture(), at = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final name = 'IMG_${at.year}${two(at.month)}${two(at.day)}_${two(at.hour)}${two(at.minute)}${two(at.second)}.jpg';
      final kept = await Media.keep(shot.path, name, 'image/jpeg');
      if (!mounted) return;
      setState(() => _last = File(shot.path));
      if (!kept) AppFeedback.show(context, 'Your phone did not take it into the gallery', kind: FeedbackKind.info);
    } catch (e) {
      debugPrint('[frame] take: $e');
      if (mounted) AppFeedback.error(context, 'That did not work. Try once more.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tapped(TapDownDetails d, Size box) async {
    final c = _camera;
    if (c == null) return;
    setState(() => _focus = d.localPosition);
    final at = Offset((d.localPosition.dx / box.width).clamp(0, 1), (d.localPosition.dy / box.height).clamp(0, 1));
    try {
      await c.setFocusPoint(at);
      await c.setExposurePoint(at);
    } on CameraException catch (e) {
      debugPrint('[frame] focus: ${e.code}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted) setState(() => _focus = null);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.idea, c = _camera, ready = c != null && c.value.isInitialized;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0D10),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xs, AppSpacing.xs, AppSpacing.md, AppSpacing.sm),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      tooltip: 'Close',
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            i.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            _wait > 0 && i.solo != null ? i.solo! : i.how,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 12.5, height: 1.3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: ClipRRect(
                      borderRadius: AppRadii.lgAll,
                      child: LayoutBuilder(
                        builder: (context, box) => Stack(
                          fit: StackFit.expand,
                          children: [
                            const ColoredBox(color: Color(0xFF171B20)),
                            if (ready)
                              GestureDetector(
                                onTapDown: (d) => unawaited(_tapped(d, box.biggest)),
                                onScaleStart: (_) => _zoomFrom = _zoom,
                                onScaleUpdate: (d) {
                                  if (d.pointerCount < 2) return;
                                  _zoom = (_zoomFrom * d.scale).clamp(1, _zoomMost);
                                  unawaited(c.setZoomLevel(_zoom));
                                },
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: SizedBox(
                                    width: c.value.previewSize?.height ?? 3,
                                    height: c.value.previewSize?.width ?? 4,
                                    child: CameraPreview(c),
                                  ),
                                ),
                              ),
                            if (_refused != null)
                              _Refused(_refused!, onSettings: _refused!.contains('may not') ? () => unawaited(openAppSettings()) : null)
                            else
                              IgnorePointer(
                                child: AnimatedOpacity(
                                  opacity: _lines ? 0.62 : 0,
                                  duration: AppMotion.medium,
                                  child: CustomPaint(painter: FramePainter(i.frame, outline: true)),
                                ),
                              ),
                            if (_focus case final f?)
                              Positioned(
                                left: f.dx - 26,
                                top: f.dy - 26,
                                child: IgnorePointer(
                                  child: Container(
                                    width: 52,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      borderRadius: AppRadii.mdAll,
                                      border: Border.all(color: const Color(0xFFFFD166), width: 1.6),
                                    ),
                                  ),
                                ),
                              ),
                            if (_left > 0)
                              Center(
                                child: Text(
                                  '$_left',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 96,
                                    fontWeight: FontWeight.w700,
                                    shadows: [Shadow(blurRadius: 18)],
                                  ),
                                ),
                              ),
                            if (_busy) const ColoredBox(color: Color(0x66FFFFFF)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _Small(
                      icon: _lines ? Iconsax.eye : Iconsax.eye_slash,
                      label: _lines ? 'Outline' : 'No outline',
                      onTap: () => setState(() => _lines = !_lines),
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    _Small(
                      icon: Iconsax.timer_1,
                      label: _wait == 0 ? 'No timer' : '$_wait seconds',
                      onTap: () => setState(
                        () => _wait = switch (_wait) {
                          0 => 3,
                          3 => 10,
                          _ => 0,
                        },
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.xs, AppSpacing.xl, AppSpacing.lg),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SizedBox.square(
                      dimension: 52,
                      child: _last == null
                          ? null
                          : Semantics(
                              label: 'The last picture is in your gallery',
                              child: ClipRRect(
                                borderRadius: AppRadii.mdAll,
                                child: Image.file(_last!, fit: BoxFit.cover, cacheWidth: 160),
                              ),
                            ),
                    ),
                    Semantics(
                      button: true,
                      label: _count != null ? 'Stop the timer' : 'Take the picture',
                      child: GestureDetector(
                        onTap: ready ? _press : null,
                        child: AnimatedContainer(
                          duration: AppMotion.short,
                          width: 74,
                          height: 74,
                          padding: EdgeInsets.all(_busy ? 10 : 5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3.5),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: ready ? Colors.white : const Color(0x55FFFFFF)),
                            child: _count != null ? const Icon(Icons.stop_rounded, color: Color(0xFF0B0D10), size: 30) : null,
                          ),
                        ),
                      ),
                    ),
                    SizedBox.square(
                      dimension: 52,
                      child: _all.length < 2
                          ? null
                          : IconButton.filled(
                              style: IconButton.styleFrom(backgroundColor: const Color(0x26FFFFFF), foregroundColor: Colors.white),
                              tooltip: 'Other camera',
                              onPressed: ready ? () => unawaited(_turn()) : null,
                              icon: const Icon(Iconsax.refresh, size: 22),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Small extends StatelessWidget {
  const _Small({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      backgroundColor: const Color(0x1FFFFFFF),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
    ),
    icon: Icon(icon, size: 17),
    label: Text(label),
  );
}

class _Refused extends StatelessWidget {
  const _Refused(this.text, {this.onSettings});

  final String text;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Iconsax.camera_slash, color: Colors.white70, size: 38),
        const SizedBox(height: AppSpacing.md),
        Text(text, style: const TextStyle(color: Colors.white, fontSize: 15)),
        if (onSettings != null)
          TextButton(
            onPressed: onSettings,
            child: const Text(
              'Open settings',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    ),
  );
}
