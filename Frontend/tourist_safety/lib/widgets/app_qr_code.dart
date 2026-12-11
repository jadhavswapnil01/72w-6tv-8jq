import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

/// A scannable QR code: square dark modules on white, with a quiet zone, in light and dark mode.
class AppQrCode extends StatelessWidget {
  const AppQrCode(this.data, {super.key, this.size = 200, this.semanticsLabel = 'QR code'});

  final String data;
  final double size;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) => Semantics(
        label: semanticsLabel,
        image: true,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: size,
          child: PrettyQrView(
            qrImage: QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.L)),
            decoration: const PrettyQrDecoration(
              shape: PrettyQrSquaresSymbol(color: Colors.black),
              quietZone: PrettyQrQuietZone.modules(2),
              background: Colors.white,
            ),
          ),
        ),
      );
}
