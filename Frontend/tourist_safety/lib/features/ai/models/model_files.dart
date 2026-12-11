import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

/// Lower-case hex SHA-256 of the file at [path], read as a stream on a background
/// isolate so a multi-gigabyte model never blocks the UI or sits in memory.
Future<String> sha256OfFile(String path) => Isolate.run(
  () async => (await sha256.bind(File(path).openRead()).first).toString(),
);

/// Whether the file at [path] exists and hashes to [expected] (any case).
Future<bool> fileMatches(String path, String expected) async {
  if (!await File(path).exists()) return false;
  return (await sha256OfFile(path)) == expected.toLowerCase();
}
