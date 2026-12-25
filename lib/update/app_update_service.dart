import 'package:flutter/widgets.dart';

import 'app_update_models.dart';
import 'app_update_platform.dart' as platform;

/// Android のアプリ内アップデート（GitHub Releases 確認・ダウンロード・インストール起動）。
abstract class AppUpdateService {
  factory AppUpdateService.platform() => platform.createAppUpdateService();

  /// ビルド時に `--dart-define=UPDATE_REPO=owner/repo` で指定された既定リポジトリ。
  static const String defaultRepository = String.fromEnvironment(
    'UPDATE_REPO',
    defaultValue: '',
  );

  /// ビルド時に `--dart-define=APP_VERSION=X.Y.Z+N` で指定された既定アプリバージョン。
  static const String defaultAppVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.3.2+12',
  );

  /// プラットフォーム側から取得できない場合等に用いるフォールバックバージョン。
  static AppVersion get fallbackVersion =>
      AppVersion.tryParse(defaultAppVersion) ??
      const AppVersion(major: 1, minor: 3, patch: 2, buildNumber: 12);

  /// 最新バージョンが現在バージョンより新しい場合のみ `true` を返す（同一またはそれ以上は `false`）。
  static bool isUpdateAvailable({
    required AppVersion current,
    required AppVersion latest,
  }) =>
      latest.isNewerThan(current);

  /// `owner/repo` や GitHub URL を `owner/repo` 形式へ正規化する。不正形式は null。
  static String? normalizeRepository(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.host.toLowerCase() != 'github.com') {
        return null;
      }
      final segments = [
        for (final s in uri.pathSegments)
          if (s.isNotEmpty) s,
      ];
      if (segments.length < 2) {
        return null;
      }
      trimmed = '${segments[0]}/${segments[1]}';
    } else if (trimmed.toLowerCase().startsWith('github.com/')) {
      trimmed = trimmed.substring('github.com/'.length);
    }

    final parts = trimmed.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) {
      return null;
    }
    final owner = parts[0];
    var repo = parts[1];
    if (repo.endsWith('.git')) {
      repo = repo.substring(0, repo.length - 4);
    }
    final validSegment = RegExp(r'^[A-Za-z0-9_.-]+$');
    if (owner == '.' ||
        owner == '..' ||
        repo == '.' ||
        repo == '..' ||
        !validSegment.hasMatch(owner) ||
        !validSegment.hasMatch(repo)) {
      return null;
    }
    return '$owner/$repo';
  }

  /// GitHub `/releases/latest` API の JSON から APK 付きリリース情報を抽出する。
  static AppReleaseInfo? parseGitHubLatestRelease(Map<String, dynamic> json) {
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    final releaseName = (json['name'] as String?)?.trim() ?? '';

    var version = AppVersion.tryParse(tagName);
    if (version == null && releaseName.isNotEmpty) {
      version = _extractVersionFromText(releaseName);
    } else if (version != null &&
        version.buildNumber == 0 &&
        releaseName.isNotEmpty) {
      final fromName = _extractVersionFromText(releaseName);
      if (fromName != null &&
          fromName.major == version.major &&
          fromName.minor == version.minor &&
          fromName.patch == version.patch &&
          fromName.buildNumber > 0) {
        version = fromName;
      }
    }
    if (version == null) {
      return null;
    }

    final rawAssets = json['assets'];
    if (rawAssets is! List) {
      return null;
    }

    Map<String, dynamic>? preferredApk;
    Map<String, dynamic>? firstApk;
    for (final entry in rawAssets) {
      if (entry is! Map<String, dynamic>) {
        continue;
      }
      final url = (entry['browser_download_url'] as String?)?.trim() ?? '';
      final fileName = (entry['name'] as String?)?.trim() ?? '';
      if (!url.startsWith('https://')) {
        continue;
      }
      final lowerName = fileName.toLowerCase();
      final lowerUrl =
          Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
      if (!lowerName.endsWith('.apk') && !lowerUrl.endsWith('.apk')) {
        continue;
      }
      firstApk ??= entry;
      if (lowerName == 'languagequest.apk') {
        preferredApk = entry;
        break;
      }
    }

    final chosen = preferredApk ?? firstApk;
    if (chosen == null) {
      return null;
    }

    final apkUrl = (chosen['browser_download_url'] as String).trim();
    final apkFileName = (chosen['name'] as String?)?.trim();
    final size = chosen['size'];

    return AppReleaseInfo(
      tagName: tagName.isNotEmpty ? tagName : version.displayLabel,
      version: version,
      apkUrl: apkUrl,
      apkFileName: apkFileName != null && apkFileName.isNotEmpty
          ? apkFileName
          : 'LanguageQuest.apk',
      apkSizeBytes: size is int ? size : null,
      releaseNotes: (json['body'] as String?)?.trim() ?? '',
      htmlUrl: (json['html_url'] as String?)?.trim(),
    );
  }

  static AppVersion? _extractVersionFromText(String text) {
    final direct = AppVersion.tryParse(text);
    if (direct != null) {
      return direct;
    }
    final match = RegExp(
      r'v?\d+\.\d+\.\d+(?:(?:\+|-b(?:uild\.?)?|\.)\d+)?',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) {
      return null;
    }
    return AppVersion.tryParse(match.group(0)!);
  }

  bool get isSupported;

  Future<String> loadRepository();

  Future<bool> saveRepository(String repository);

  Future<AppVersion> getCurrentVersion();

  Future<UpdateCheckResult> checkForUpdate({String? repositoryOverride});

  Future<String?> downloadApk(
    AppReleaseInfo release, {
    DownloadProgressCallback? onProgress,
  });

  Future<bool> canRequestPackageInstalls();

  Future<bool> openInstallPermissionSettings();

  Future<ApkInstallOutcome> installApk(String filePath);
}

/// 画面ツリーから [AppUpdateService] を取得するためのスコープ。
class AppUpdateScope extends InheritedWidget {
  const AppUpdateScope({
    super.key,
    required this.service,
    required super.child,
  });

  final AppUpdateService service;

  static AppUpdateService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppUpdateScope>()?.service;

  @override
  bool updateShouldNotify(AppUpdateScope oldWidget) =>
      service != oldWidget.service;
}
