import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

/// Saarthi's photo editor: crop and rotate first, then adjust, filters, draw, text and blur (to hide a
/// number before sharing). No emoji or sticker tools. Every photo the app takes or picks passes through
/// it, and tapping a picked photo opens it again.
///
/// The result is a new JPEG next to the app's other temporary files; the original is never changed.
class PhotoEditor {
  PhotoEditor._();

  /// Edits [path]; the edited file's path, or null when the traveller backs out.
  static Future<String?> edit(BuildContext context, String path) async {
    final out = await Navigator.of(
      context,
      rootNavigator: true,
    ).push<String>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _EditorPage(path: path)));
    return out;
  }

  /// Takes or picks one photo and opens it in the editor. Backing out of the editor keeps the photo as taken. Without [touchUp] it comes as it
  /// is: a ticket or a poster is there to be read, not to be made beautiful.
  static Future<String?> pick(
    BuildContext context,
    ImageSource source, {
    int imageQuality = 88,
    double maxWidth = 2400,
    CameraDevice camera = CameraDevice.rear,
    bool touchUp = true,
  }) async {
    final x = await ImagePicker().pickImage(
      source: source,
      imageQuality: imageQuality,
      maxWidth: maxWidth,
      preferredCameraDevice: camera,
    );
    if (x == null || !context.mounted) return null;
    if (!touchUp) return x.path;
    return await edit(context, x.path) ?? x.path;
  }

  /// Several photos from the gallery, each opened in the editor in turn.
  static Future<List<String>> pickMany(BuildContext context, {int limit = 10, int imageQuality = 85, bool touchUp = true}) async {
    final xs = await ImagePicker().pickMultiImage(imageQuality: imageQuality, maxWidth: 2400, limit: limit);
    if (!touchUp) return [for (final x in xs) x.path];
    final out = <String>[];
    for (final x in xs) {
      if (!context.mounted) break;
      out.add(await edit(context, x.path) ?? x.path);
    }
    return out;
  }

  /// Edits a photo held in memory (a chat attachment); the edited bytes, or null when nothing changed.
  static Future<Uint8List?> editBytes(BuildContext context, Uint8List bytes) async {
    final src = await save(bytes);
    if (!context.mounted) return null;
    final out = await edit(context, src);
    return out == null ? null : await File(out).readAsBytes();
  }

  static bool isPhoto(String path) =>
      const {'.jpg', '.jpeg', '.png', '.webp', '.heic', '.heif'}.contains(p.extension(path).toLowerCase());

  @visibleForTesting
  static Future<String> save(Uint8List bytes) async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'edited_photos'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'photo_${DateTime.now().millisecondsSinceEpoch}.jpg'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}

class _EditorPage extends StatefulWidget {
  const _EditorPage({required this.path});

  final String path;

  @override
  State<_EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<_EditorPage> {
  String? _saved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ProImageEditor.file(
      File(widget.path),
      configs: ProImageEditorConfigs(
        theme: theme,
        designMode: ImageEditorDesignMode.material,
        mainEditor: const MainEditorConfigs(
          tools: [
            SubEditorMode.cropRotate,
            SubEditorMode.tune,
            SubEditorMode.filter,
            SubEditorMode.paint,
            SubEditorMode.text,
            SubEditorMode.blur,
          ],
        ),
      ),
      callbacks: ProImageEditorCallbacks(
        onImageEditingComplete: (bytes) async {
          _saved = await PhotoEditor.save(bytes);
        },
        onCloseEditor: (mode) {
          if (mode != EditorMode.main) {
            if (Navigator.canPop(context)) Navigator.pop(context);
            return;
          }
          if (mounted) Navigator.of(context).pop(_saved);
        },
      ),
    );
  }
}
