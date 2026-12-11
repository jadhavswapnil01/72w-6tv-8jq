import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the private key lives.
abstract interface class KeyVault {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

class SecureKeyVault implements KeyVault {
  const SecureKeyVault();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// This user's X25519 key pair for direct messages over Bluetooth. Made on this phone and never
/// leaves it; the public half is published (`PUT /mesh/identity`) so group members can write to them.
class ChatIdentity {
  ChatIdentity({required this.vault, required this.upload});

  final KeyVault vault;

  /// Publishes the base64 public keys: X25519 (encryption) and Ed25519 (signing).
  final Future<void> Function(String x25519, String ed25519) upload;

  static String _name(String userId) => 'chat_x25519_$userId';
  static String _signerName(String userId) => 'chat_ed25519_$userId';

  /// This user's Ed25519 key pair: signs every Bluetooth message, so phones can check it offline (spec section 8).
  Future<SimpleKeyPair> signer(String userId) async {
    final algorithm = Ed25519();
    final stored = await vault.read(_signerName(userId));
    if (stored != null) return algorithm.newKeyPairFromSeed(base64.decode(stored));
    final pair = await algorithm.newKeyPair();
    await vault.write(_signerName(userId), base64.encode(await pair.extractPrivateKeyBytes()));
    return pair;
  }

  Future<SimpleKeyPair> ensure(
    String userId, {
    required String? serverPub,
    String? serverSigner,
  }) async {
    final algorithm = X25519();
    final stored = await vault.read(_name(userId));
    final SimpleKeyPair pair;
    if (stored != null) {
      pair = await algorithm.newKeyPairFromSeed(base64.decode(stored));
    } else {
      pair = await algorithm.newKeyPair();
      await vault.write(
        _name(userId),
        base64.encode(await pair.extractPrivateKeyBytes()),
      );
    }
    final pub = base64.encode((await pair.extractPublicKey()).bytes);
    final signing = base64.encode((await (await signer(userId)).extractPublicKey()).bytes);
    if (pub != serverPub || signing != serverSigner) {
      try {
        await upload(pub, signing);
      } catch (e) {
        debugPrint('[chat] public key not published yet: $e');
      }
    }
    return pair;
  }

  Future<void> forget(String userId) => vault.delete(_name(userId));
}
