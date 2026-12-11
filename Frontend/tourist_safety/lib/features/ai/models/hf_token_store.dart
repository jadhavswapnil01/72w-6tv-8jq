// lib/features/ai/models/hf_token_store.dart
//
// The Hugging Face token is the USER'S OWN, typed in once and kept in secure storage.
// Release builds no longer compile a token into the APK; public models need none, gated
// ones ask the user to add their own (they must also accept the licence on huggingface.co).
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract final class HfTokenStore {
  static const _key = 'hf.token';
  static const _storage = FlutterSecureStorage();

  static Future<String?> read() async {
    try {
      final v = (await _storage.read(key: _key))?.trim();
      return (v == null || v.isEmpty) ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// Whether a gated download can authenticate: a token the user saved, or one built into a debug build.
  static final ValueNotifier<bool> available = ValueNotifier(
    const String.fromEnvironment('HUGGINGFACE_TOKEN').trim().isNotEmpty,
  );

  static Future<void> refresh() async {
    available.value = available.value || await read() != null;
  }

  static Future<void> write(String token) async {
    await _storage.write(key: _key, value: token.trim());
    available.value = true;
  }

  static Future<void> clear() async {
    await _storage.delete(key: _key);
    available.value = const String.fromEnvironment(
      'HUGGINGFACE_TOKEN',
    ).trim().isNotEmpty;
  }
}

/// "Add Hugging Face token" dialog for the model hub. Returns true if a token was saved.
Future<bool> showHfTokenDialog(BuildContext context) async {
  final controller = TextEditingController();
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Hugging Face token'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Some models (such as Gemma) need a free Hugging Face account. Accept the model licence on its '
            'huggingface.co page, then create a read-only token at huggingface.co/settings/tokens. It stays on this phone.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Token (hf_...)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            final value = controller.text.trim();
            if (value.isNotEmpty) await HfTokenStore.write(value);
            if (ctx.mounted) Navigator.pop(ctx, value.isNotEmpty);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  return saved ?? false;
}
