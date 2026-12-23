import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:iconsax/iconsax.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/features/groups/ui/paste_invite.dart';

/// "Scan or join" in Messages: the camera opens right away; a photo of the code or the invite link work too.
class QRScannerScreen extends StatefulWidget {
  const QRScannerScreen({super.key});

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _isProcessing = false;

  @override
  void reassemble() {
    super.reassemble();
    // On hot reload we restart/stop camera as needed
    if (Platform.isAndroid) {
      _controller.stop();
    }
    _controller.start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// A code from the camera or a photo, or a pasted invite: joins and opens the group.
  Future<void> _use(String data) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      await _controller.stop(); // no second scan while this one is handled
      final token = GroupInvite.tokenFrom(data);
      if (token == null) throw Exception('Invalid invite: not a group invite.');
      // Through the repository: it settles anything pending for that group first.
      final joined = await GroupRepository.instance.acceptInvite(token);
      if (!mounted) return;
      if (joined['success'] != true) throw Exception(joined['message'] ?? 'Failed to join group');
      unawaited(HapticFeedback.mediumImpact());
      final name = joined['group_name'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(name is String && name.isNotEmpty ? 'Welcome to $name' : 'You joined the group'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      final id = joined['group_id'];
      if (id is String && id.isNotEmpty) {
        context.pushReplacement(Routes.group(id)); // Back leads to Messages, not to the camera
      } else {
        context.go(Routes.groups);
      }
    } catch (e) {
      debugPrint('[invite] not joined: ${e.runtimeType}');
      if (!mounted) return;
      await _explain(GroupInvite.describeError(e));
    }
  }

  /// What went wrong, on a card over the paused camera; closing it scans again.
  Future<void> _explain(String why) async {
    await showQuickCard<void>(
      context,
      builder: (context) {
        final theme = Theme.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(Iconsax.scan_barcode, size: 32, color: theme.colorScheme.primary),
            const SizedBox(height: AppSpacing.md),
            Text(why, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Scan again')),
          ],
        );
      },
    );
    if (!mounted) return;
    setState(() => _isProcessing = false);
    try {
      await _controller.start();
    } catch (_) {} // the camera view says what is wrong
  }

  Future<void> _paste() async {
    if (_isProcessing) return;
    try {
      await _controller.stop(); // the keyboard covers the frame
    } catch (_) {}
    if (!mounted) return;
    final token = await askForInvite(context);
    if (!mounted) return;
    if (token != null) return _use(token);
    try {
      await _controller.start();
    } catch (_) {}
  }

  Future<void> _pickFromGallery() async {
    if (_isProcessing) return;
    String? raw;
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      raw = (await _controller.analyzeImage(picked.path))?.barcodes.firstOrNull?.rawValue;
    } catch (e) {
      debugPrint('[invite] photo not read: ${e.runtimeType}'); // said below, like a photo without a code
    }
    if (!mounted) return;
    if (raw == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No QR code found in that photo.'), behavior: SnackBarBehavior.floating),
      );
      return;
    }
    await _use(raw);
  }

  Widget _cameraProblem(MobileScannerException error) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Iconsax.camera, color: Colors.white, size: 48),
              const SizedBox(height: 16),
              Text(
                denied ? 'Camera access is off' : 'The camera could not start',
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                denied
                    ? 'Allow it once in Settings, or use a photo of the code.'
                    : 'Try again, or use a photo of the code.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14),
              ),
              const SizedBox(height: 20),
              if (denied)
                FilledButton(onPressed: () => unawaited(openAppSettings()), child: const Text('Open settings'))
              else
                FilledButton(onPressed: () => _controller.start(), child: const Text('Try again')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            errorBuilder: (context, error) => _cameraProblem(error),
            fit: BoxFit.cover,
            onDetect: (BarcodeCapture capture) {
              if (_isProcessing) return;
              final List<Barcode> barcodes = capture.barcodes;
              if (barcodes.isEmpty) return;
              final String? raw = barcodes.first.rawValue;
              if (raw != null && !_isProcessing) {
                _use(raw);
              }
            },
          ),
          // Everything but the frame is dimmed, and its corners are marked: where to hold the code.
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _Viewfinder(color: AppColors.primary))),
          ),
          // A dark fade under the status bar and the bar, so both read over any picture.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: padding.top + 104,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.6), Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SaarthiTopBar(
              title: 'Scan or join',
              scrim: false,
              leading: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(24, 48, 24, 24 + padding.bottom),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black.withValues(alpha: 0.8), Colors.black],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Scan a group invite',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Hold the code inside the frame.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  // Torch and photo below the frame, in thumb reach, leaving the bar its title.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ValueListenableBuilder<MobileScannerState>(
                        valueListenable: controller,
                        builder: (context, state, _) {
                          if (state.torchState == TorchState.unavailable) return const SizedBox.shrink();
                          final on = state.torchState == TorchState.on;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: _ScanAction(
                              icon: on ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
                              label: on ? 'Torch on' : 'Torch',
                              selected: on,
                              tooltip: on ? 'Turn off the torch' : 'Turn on the torch',
                              onTap: _toggleTorch,
                            ),
                          );
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _ScanAction(
                          icon: Iconsax.gallery,
                          label: 'From photo',
                          tooltip: 'Scan a QR code from a photo',
                          onTap: _pickFromGallery,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _ScanAction(
                          icon: Icons.content_paste_rounded,
                          label: 'Paste link',
                          tooltip: 'Join with an invite link',
                          onTap: _paste,
                        ),
                      ),
                    ],
                  ),
                  if (_isProcessing) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Joining…',
                            style: TextStyle(color: AppColors.primary, fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dims the camera picture outside a centred 250 dp frame and draws the frame's four corners.
class _Viewfinder extends CustomPainter {
  const _Viewfinder({required this.color});

  final Color color;
  static const double side = 250;
  static const double radius = 20;
  static const double arm = 32;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(center: size.center(Offset.zero), width: side, height: side);
    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(radius)));
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.45));
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const r = Radius.circular(radius);
    canvas
      ..drawPath(
        Path()
          ..moveTo(rect.left, rect.top + arm)
          ..lineTo(rect.left, rect.top + radius)
          ..arcToPoint(Offset(rect.left + radius, rect.top), radius: r)
          ..lineTo(rect.left + arm, rect.top),
        pen,
      )
      ..drawPath(
        Path()
          ..moveTo(rect.right - arm, rect.top)
          ..lineTo(rect.right - radius, rect.top)
          ..arcToPoint(Offset(rect.right, rect.top + radius), radius: r)
          ..lineTo(rect.right, rect.top + arm),
        pen,
      )
      ..drawPath(
        Path()
          ..moveTo(rect.right, rect.bottom - arm)
          ..lineTo(rect.right, rect.bottom - radius)
          ..arcToPoint(Offset(rect.right - radius, rect.bottom), radius: r)
          ..lineTo(rect.right - arm, rect.bottom),
        pen,
      )
      ..drawPath(
        Path()
          ..moveTo(rect.left + arm, rect.bottom)
          ..lineTo(rect.left + radius, rect.bottom)
          ..arcToPoint(Offset(rect.left, rect.bottom - radius), radius: r)
          ..lineTo(rect.left, rect.bottom - arm),
        pen,
      );
  }

  @override
  bool shouldRepaint(_Viewfinder old) => old.color != color;
}

/// A round button with its name under it, on the camera picture.
class _ScanAction extends StatelessWidget {
  const _ScanAction({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        toggled: label.startsWith('Torch') ? selected : null,
        label: tooltip,
        excludeSemantics: true,
        child: Tooltip(
          message: tooltip,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: selected ? Colors.white : Colors.white.withValues(alpha: 0.16),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: SizedBox.square(
                    dimension: 56,
                    child: Icon(icon, color: selected ? Colors.black : Colors.white, size: 24),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
}
