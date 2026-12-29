import 'package:flutter/widgets.dart';

import 'backup_file_platform.dart' as platform;

/// 学習データバックアップを JSON ファイルとして保存・読み込みする機能。
abstract class BackupFileService {
  factory BackupFileService.platform() => platform.createBackupFileService();

  bool get isSupported;

  Future<bool> saveJsonFile({
    required String fileName,
    required String content,
  });

  Future<bool> saveTextFile({
    required String fileName,
    required String content,
    required String mimeType,
  }) =>
      saveJsonFile(fileName: fileName, content: content);

  Future<String?> pickJsonFile();
}

/// 画面から [BackupFileService] を取り出すための入れ物。
class BackupFileScope extends InheritedWidget {
  const BackupFileScope({
    super.key,
    required this.service,
    required super.child,
  });

  final BackupFileService service;

  static BackupFileService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BackupFileScope>()?.service;

  @override
  bool updateShouldNotify(BackupFileScope oldWidget) =>
      service != oldWidget.service;
}
