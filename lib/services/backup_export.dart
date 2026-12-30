import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart'
    show XTypeGroup, getSaveLocation;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'store.dart';

/// One completed export and the message shown to the user afterwards.
class BackupExportResult {
  const BackupExportResult({
    required this.name,
    required this.sizeLabel,
    this.location = '',
  });

  final String name;
  final String sizeLabel;

  /// Full path on desktop; empty on Android where the user picks a SAF document.
  final String location;

  String get message => location.isEmpty
      ? '已导出 $name（$sizeLabel）'
      : '已导出 $name（$sizeLabel）\n$location';
}

/// Platform-aware backup export.
///
/// Desktop uses the native save dialog from `file_selector`. Android's
/// `file_selector_android` has no getSavePath implementation, so Android goes
/// through the app's own SAF channel (BackupExport.kt) that streams bytes into
/// the document selected with ACTION_CREATE_DOCUMENT.
class BackupExport {
  const BackupExport._();

  static const _channel = MethodChannel('app.laicuiba/backup_export');

  @visibleForTesting
  static bool? forceAndroid;

  @visibleForTesting
  static MethodChannel? channelOverride;

  static bool get _isAndroid => forceAndroid ?? Platform.isAndroid;
  static MethodChannel get _methodChannel => channelOverride ?? _channel;

  /// Returns null when the user cancels the save dialog.
  static Future<BackupExportResult?> save(
    AppStore store, {
    Set<String>? categories,
    Set<String>? excluded,
  }) async {
    final name = LcbBackup.suggestedFileName();
    if (_isAndroid) {
      final bytes = Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert(
            LcbBackup.buildBundle(
              store,
              categories: categories,
              excluded: excluded,
            ),
          ),
        ),
      );
      final reply = await _methodChannel.invokeMethod<Object?>(
        'saveBytes',
        <String, Object?>{'fileName': name, 'bytes': bytes},
      );
      if (reply == null) return null;
      final info = reply is Map ? reply : null;
      return BackupExportResult(
        name: (info?['name'] as String?) ?? name,
        sizeLabel: formatBackupSize(
          (info?['bytes'] as num?)?.toInt() ?? bytes.length,
        ),
      );
    }
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: const [
        XTypeGroup(label: '备份文件', extensions: ['json']),
      ],
    );
    if (location == null) return null;
    final file = await LcbBackup.write(
      store,
      categories: categories,
      excluded: excluded,
      path: location.path,
    );
    return BackupExportResult(
      name: file.name,
      sizeLabel: file.sizeLabel,
      location: file.path,
    );
  }

  /// User-facing text for a failed export, so the settings page never shows a
  /// raw PlatformException dump.
  static String describeError(Object error) {
    if (error is PlatformException) {
      switch (error.code) {
        case 'NO_PICKER':
          return '没有可用的系统文件选择器';
        case 'WRITE_FAILED':
          return '写入所选文件失败';
        case 'NO_ACTIVITY':
          return '无法打开系统文件选择器';
        case 'BAD_ARGUMENT':
          return '备份数据无效';
        case 'BUSY':
          return '已有导出正在进行';
      }
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) return message;
      return error.code;
    }
    return '$error';
  }
}
