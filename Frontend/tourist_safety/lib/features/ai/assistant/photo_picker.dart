import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/photos/photo_editor.dart';
import '../engine/active_model.dart';
import '../models/model_entry.dart' show ModelCap;
import '../models/model_download_manager.dart';

/// At most this many photos go with one question (the model is opened for three).
const maxSaarthiPhotos = 3;

/// The type of a photo by its first bytes (a picture with transparent parts stays a PNG when it is picked).
String imageMime(Uint8List b) {
  bool at(int i, List<int> want) => b.length >= i + want.length && [for (var k = 0; k < want.length; k++) b[i + k] == want[k]].every((ok) => ok);
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50])) return 'image/webp';
  if (at(4, const [0x66, 0x74, 0x79, 0x70])) return 'image/heic';
  return 'image/jpeg';
}

/// The model on this phone can look at photos (and is downloaded).
bool get localModelSees {
  final entry = ActiveModel.instance.state.value.entry;
  return entry != null &&
      entry.caps.contains(ModelCap.vision) &&
      ModelDownloadManager.instance.readyIds.contains(entry.variantId);
}

/// Camera or gallery, then one photo scaled for the model; null when the user backed out or it failed. Small print needs more pixels ([maxWidth]).
Future<Uint8List?> pickPhotoForSaarthi(BuildContext context, {double maxWidth = 1024, int quality = 80, bool touchUp = true}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Iconsax.camera),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Iconsax.gallery),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return null;
  try {
    if (!context.mounted) return null;
    final path = await PhotoEditor.pick(context, source, maxWidth: maxWidth, imageQuality: quality, touchUp: touchUp);
    return path == null ? null : await File(path).readAsBytes();
  } catch (e) {
    debugPrint('[assistant] photo failed: $e');
    return null;
  }
}
