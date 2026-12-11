// lib/features/privacy/account_service.dart
//
// Data export + the local half of account deletion.
// The server half is ApiService.deleteMyAccount() (see 3_patches/PATCH_api_service.md).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tourist_safety/core/session/session_manager.dart';
import 'package:tourist_safety/services/draft_file_store.dart';

abstract final class AccountService {
  /// Writes the export JSON to the temp folder (OS-cleaned) and returns the file.
  static Future<File> writeExportFile(Map<String, dynamic> data) async {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final file = File(p.join(dir.path, 'saarthi_data_export_$stamp.json'));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data), flush: true);
    return file;
  }

  /// Removes everything this phone holds about the account. Call ONLY after the server confirmed
  /// deletion.
  static Future<void> wipeLocalData() async {
    await _guard('draft files', DraftFileStore.clearAll);
    await _guard('session teardown', SessionManager.instance.teardown);
  }

  static Future<void> _guard(String what, Future<void> Function() step) async {
    try {
      await step();
    } catch (e) {
      debugPrint('[account] wipe step "$what" failed: $e');
    }
  }
}
