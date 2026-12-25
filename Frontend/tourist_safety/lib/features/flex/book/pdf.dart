// lib/features/flex/book/pdf.dart
//
// A PDF of whole pages, each one picture. Written page by page, so that a long book never lies in the memory. It says nothing about
// who made it or when.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class PagesPdf {
  PagesPdf._(this._out);

  static Future<PagesPdf> open(String path) async {
    final pdf = PagesPdf._(await File(path).open(mode: FileMode.write));
    // The four high bytes tell every program that this is no plain text.
    await pdf._put([...ascii.encode('%PDF-1.4\n%'), 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    return pdf;
  }

  /// A4 in points.
  static const width = 595.28, height = 841.89;

  final RandomAccessFile _out;

  /// Where each object begins. The first two, the catalogue and the list of pages, are written last.
  final _at = <int, int>{};
  int _length = 0, _pages = 0;

  int get pages => _pages;

  Future<void> _put(List<int> bytes) async {
    await _out.writeFrom(bytes);
    _length += bytes.length;
  }

  Future<void> _object(int n, String head, [List<int>? stream]) async {
    _at[n] = _length;
    await _put(ascii.encode('$n 0 obj\n$head\n'));
    if (stream != null) {
      await _put(ascii.encode('stream\n'));
      await _put(stream);
      await _put(ascii.encode('\nendstream\n'));
    }
    await _put(ascii.encode('endobj\n'));
  }

  /// A JPEG in colour, [w] by [h] pixels, over the whole page.
  Future<void> add(Uint8List jpeg, int w, int h) async {
    final n = 3 + _pages * 3, draw = ascii.encode('q $width 0 0 $height 0 0 cm /P Do Q');
    await _object(
      n,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $width $height] /Resources << /XObject << /P ${n + 2} 0 R >> >> /Contents ${n + 1} 0 R >>',
    );
    await _object(n + 1, '<< /Length ${draw.length} >>', draw);
    await _object(
      n + 2,
      '<< /Type /XObject /Subtype /Image /Width $w /Height $h /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${jpeg.length} >>',
      jpeg,
    );
    _pages++;
  }

  Future<void> close() async {
    await _object(1, '<< /Type /Catalog /Pages 2 0 R >>');
    await _object(2, '<< /Type /Pages /Count $_pages /Kids [${[for (var i = 0; i < _pages; i++) '${3 + i * 3} 0 R'].join(' ')}] >>');
    final start = _length, count = 3 + _pages * 3;
    final table = StringBuffer('xref\n0 $count\n0000000000 65535 f \n');
    for (var n = 1; n < count; n++) {
      table.write('${'${_at[n]}'.padLeft(10, '0')} 00000 n \n');
    }
    await _put(ascii.encode('${table}trailer\n<< /Size $count /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n'));
    await _out.close();
  }

  /// It was stopped: the file is let go of as it is.
  Future<void> drop() => _out.close();
}
