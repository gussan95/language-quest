import 'app_update_models.dart';
import 'app_update_service.dart';

AppUpdateService createAppUpdateService() => _StubAppUpdateService();

class _StubAppUpdateService implements AppUpdateService {
  @override
  bool get isSupported => false;

  @override
  Future<String> loadRepository() async => '';

  @override
  Future<bool> saveRepository(String repository) async => false;

  @override
  Future<AppVersion> getCurrentVersion() async =>
      const AppVersion(major: 0, minor: 1, patch: 0, buildNumber: 2);

  @override
  Future<UpdateCheckResult> checkForUpdate(
          {String? repositoryOverride}) async =>
      UpdateCheckResult(
        status: UpdateCheckStatus.notConfigured,
        currentVersion: await getCurrentVersion(),
      );

  @override
  Future<String?> downloadApk(
    AppReleaseInfo release, {
    DownloadProgressCallback? onProgress,
  }) async =>
      null;

  @override
  Future<bool> canRequestPackageInstalls() async => false;

  @override
  Future<bool> openInstallPermissionSettings() async => false;

  @override
  Future<ApkInstallOutcome> installApk(String filePath) async =>
      ApkInstallOutcome.failed;
}
