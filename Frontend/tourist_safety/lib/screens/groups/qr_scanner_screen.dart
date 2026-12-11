// lib/screens/groups/qr_scanner_screen.dart

import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:image_picker/image_picker.dart';
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';

class QRScannerScreen extends StatefulWidget {
  const QRScannerScreen({Key? key}) : super(key: key);

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final MobileScannerController? _controller = MobileScannerController();
  bool _isProcessing = false;


  @override
  void reassemble() {
    super.reassemble();
    // On hot reload we restart/stop camera as needed
    if (Platform.isAndroid) {
      _controller?.stop();
    }
    _controller?.start();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

   Future<void> _processQRCode(String qrData) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      await _controller?.stop(); // no second scan while this one is handled
      final inviteToken = GroupInvite.tokenFrom(qrData);
      if (inviteToken == null) throw Exception('Invalid invite: this QR code is not a group invite.');

      // Through the repository: it settles anything pending for that group first.
      final response = await GroupRepository.instance.acceptInvite(inviteToken);
      if (!mounted) return;
      if (response['success'] == true) {
        _showSuccessDialog(
          response['group_name'] ?? 'Unknown Group',
          response['message'] ?? 'Successfully joined group!',
        );
        return; // stays "processing": the success dialog leaves the screen
      }
      throw Exception(response['message'] ?? 'Failed to join group');
    } catch (e) {
      if (!mounted) return;
      final bool retry = await _showErrorDialog(e.toString());
      if (!mounted) return;
      if (retry) {
        await _controller?.start();
        setState(() => _isProcessing = false);
      } else {
        Navigator.pop(context, false);
      }
    }
  }

    /// True to scan again, false to leave the scanner.
  Future<bool> _showErrorDialog(String error) async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Iconsax.warning_2, color: AppColors.error, size: 24),
            const SizedBox(width: 8),
            const Text('Could not join'),
          ],
        ),
        content: Text(GroupInvite.describeError(error), style: TextStyle(color: AppColors.textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Try again')),
        ],
      ),
    );
    return retry ?? true; // tapping outside the dialog = try again
  }

    Future<void> _pickFromGallery() async {
    if (_isProcessing) return;
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    final capture = await _controller?.analyzeImage(picked.path);
    final raw = capture?.barcodes.firstOrNull?.rawValue;
    if (!mounted) return;
    if (raw == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No QR code found in that photo.'), behavior: SnackBarBehavior.floating),
      );
      return;
    }
    await _processQRCode(raw);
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
                    ? 'Allow the camera for Saarthi in your phone settings (Settings > Apps > Saarthi > '
                        'Permissions), then try again. You can also pick a photo of the QR code.'
                    : 'Try again, or pick a photo of the QR code.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14),
              ),
              const SizedBox(height: 20),
              FilledButton(onPressed: () => _controller?.start(), child: const Text('Try again')),
              TextButton.icon(
                onPressed: _pickFromGallery,
                icon: const Icon(Iconsax.gallery),
                label: const Text('Choose a photo'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSuccessDialog(String groupName, String message) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha:0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Iconsax.tick_circle,
                  color: AppColors.success,
                  size: 30,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Welcome to $groupName!',
                style:  TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context); // Close dialog
              Navigator.pop(context, true); // Return to groups screen with success
            },
            child:  Text(
              'Continue',
              style: TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller?.toggleTorch();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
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
                _processQRCode(raw);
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
              title: 'Scan an invite',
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
                    'Hold the invite\'s QR code inside the frame.',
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
