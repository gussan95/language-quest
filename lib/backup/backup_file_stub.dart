import 'backup_file_service.dart';

BackupFileService createBackupFileService() => UnsupportedBackupFileService();

class UnsupportedBackupFileService implements BackupFileService {
  @override
  bool get isSupported => false;

  @override
  Future<bool> saveJsonFile({
    required String fileName,
    required String content,
  }) async =>
      false;

  @override
  Future<bool> saveTextFile({
    required String fileName,
    required String content,
    required String mimeType,
  }) async =>
      false;

  @override
  Future<String?> pickJsonFile() async => null;
}
