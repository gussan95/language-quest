import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import 'backup_file_service.dart';
import 'backup_file_stub.dart';

BackupFileService createBackupFileService() => Platform.isAndroid
    ? AndroidBackupFileService()
    : UnsupportedBackupFileService();

class AndroidBackupFileService implements BackupFileService {
  static const MethodChannel _channel =
      MethodChannel('language_quest/backup_file');

  @override
  bool get isSupported => true;

  @override
  Future<bool> saveJsonFile({
    required String fileName,
    required String content,
  }) async {
    try {
      final saved = await _channel.invokeMethod<bool>('saveJsonFile', {
        'fileName': fileName,
        'content': content,
      });
      return saved ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> saveTextFile({
    required String fileName,
    required String content,
    required String mimeType,
  }) =>
      saveJsonFile(fileName: fileName, content: content);

  @override
  Future<String?> pickJsonFile() async {
    try {
      return await _channel.invokeMethod<String>('pickJsonFile');
    } catch (_) {
      return null;
    }
  }
}
