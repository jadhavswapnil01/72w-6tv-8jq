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

/// The model on this phone can look at photos (and is downloaded).
bool get localModelSees {
  final entry = ActiveModel.instance.state.value.entry;
  return entry != null &&
      entry.caps.contains(ModelCap.vision) &&
      ModelDownloadManager.instance.readyIds.contains(entry.variantId);
}

/// Camera or gallery, then one photo scaled for the model; null when the user backed out or it failed.
Future<Uint8List?> pickPhotoForSaarthi(BuildContext context) async {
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
    final path = await PhotoEditor.pick(context, source, maxWidth: 1024, imageQuality: 80);
    return path == null ? null : await File(path).readAsBytes();
  } catch (e) {
    debugPrint('[assistant] photo failed: $e');
    return null;
  }
}
