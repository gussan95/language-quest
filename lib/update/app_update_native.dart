import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_update_models.dart';
import 'app_update_service.dart';

AppUpdateService createAppUpdateService() => _NativeAppUpdateService();

class _NativeAppUpdateService implements AppUpdateService {
  static const MethodChannel _channel =
      MethodChannel('language_quest/app_update');
  static const String _repoPrefKey = 'language_quest_update_repo';
  static const Duration _timeout = Duration(seconds: 15);

  @override
  bool get isSupported => Platform.isAndroid;

  @override
  Future<String> loadRepository() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_repoPrefKey)?.trim() ?? '';
      if (saved.isNotEmpty) {
        return saved;
      }
    } catch (_) {
      // 読み込み失敗時はビルド時既定値へフォールバック
    }
    return AppUpdateService.normalizeRepository(
          AppUpdateService.defaultRepository,
        ) ??
        '';
  }

  @override
  Future<bool> saveRepository(String repository) async {
    final trimmed = repository.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (trimmed.isEmpty) {
        return await prefs.remove(_repoPrefKey);
      }
      final normalized = AppUpdateService.normalizeRepository(trimmed);
      if (normalized == null) {
        return false;
      }
      return await prefs.setString(_repoPrefKey, normalized);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<AppVersion> getCurrentVersion() async {
    final fallback = AppUpdateService.fallbackVersion;
    if (!isSupported) {
      return fallback;
    }
    try {
      final map =
          await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (map == null) {
        return fallback;
      }
      final versionName =
          (map['versionName'] as String?) ?? '${fallback.major}.${fallback.minor}.${fallback.patch}';
      final buildNumber = (map['buildNumber'] as int?) ?? 0;
      final parsed = AppVersion.tryParse(versionName);
      if (parsed == null) {
        return AppVersion(
          major: fallback.major,
          minor: fallback.minor,
          patch: fallback.patch,
          buildNumber: buildNumber > 0 ? buildNumber : fallback.buildNumber,
        );
      }
      return AppVersion(
        major: parsed.major,
        minor: parsed.minor,
        patch: parsed.patch,
        buildNumber: buildNumber > 0 ? buildNumber : parsed.buildNumber,
      );
    } catch (_) {
      return fallback;
    }
  }

  @override
  Future<UpdateCheckResult> checkForUpdate({String? repositoryOverride}) async {
    final current = await getCurrentVersion();
    final rawRepo = repositoryOverride ?? await loadRepository();
    if (rawRepo.trim().isEmpty) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.notConfigured,
        currentVersion: current,
        errorMessage: '配信元の GitHub リポジトリ（例：ユーザー名/リポジトリ名）を設定してください。',
      );
    }
    final repo = AppUpdateService.normalizeRepository(rawRepo);
    if (repo == null) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.notConfigured,
        currentVersion: current,
        errorMessage: 'リポジトリ名は「ユーザー名/リポジトリ名」または GitHub URL で入力してください。',
      );
    }

    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final latestUri =
          Uri.https('api.github.com', '/repos/$repo/releases/latest');
      final response = await _getJson(client, latestUri);
      if (response.statusCode == 404) {
        final repoUri = Uri.https('api.github.com', '/repos/$repo');
        final repoRes = await _getJson(client, repoUri);
        if (repoRes.statusCode == 200) {
          return UpdateCheckResult(
            status: UpdateCheckStatus.noRelease,
            currentVersion: current,
            errorMessage: 'まだ GitHub Releases に公開バージョンがありません。',
          );
        }
        return UpdateCheckResult(
          status: UpdateCheckStatus.notFound,
          currentVersion: current,
          errorMessage: 'リポジトリ「$repo」が見つかりません（公開リポジトリか確認してください）。',
        );
      }
      if (response.statusCode == 403 || response.statusCode == 429) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.networkError,
          currentVersion: current,
          errorMessage: 'GitHub API の回数制限に達しました。しばらく待ってから再試行してください。',
        );
      }
      if (response.statusCode != 200 || response.json == null) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.invalidResponse,
          currentVersion: current,
          errorMessage: '更新情報の取得に失敗しました（HTTP ${response.statusCode}）。',
        );
      }

      final release = AppUpdateService.parseGitHubLatestRelease(response.json!);
      if (release == null) {
        final hasTag =
            ((response.json!['tag_name'] as String?)?.trim() ?? '').isNotEmpty;
        return UpdateCheckResult(
          status: hasTag
              ? UpdateCheckStatus.noApkAsset
              : UpdateCheckStatus.invalidResponse,
          currentVersion: current,
          errorMessage: hasTag
              ? '最新リリースに .apk ファイルが見つかりませんでした。'
              : '最新リリースのバージョン表記を解析できませんでした。',
        );
      }

      if (AppUpdateService.isUpdateAvailable(
        current: current,
        latest: release.version,
      )) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          currentVersion: current,
          latestRelease: release,
        );
      }
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        currentVersion: current,
        latestRelease: release,
      );
    } on TimeoutException {
      return UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        currentVersion: current,
        errorMessage: '通信がタイムアウトしました。ネット接続を確認してください。',
      );
    } on SocketException {
      return UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        currentVersion: current,
        errorMessage: 'ネットワークに接続できませんでした。',
      );
    } catch (_) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        currentVersion: current,
        errorMessage: '更新確認中にエラーが発生しました。',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<({int statusCode, Map<String, dynamic>? json})> _getJson(
    HttpClient client,
    Uri uri,
  ) async {
    final req = await client.getUrl(uri).timeout(_timeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'LanguageQuest-App');
    req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    req.headers.set(HttpHeaders.pragmaHeader, 'no-cache');
    req.headers.set('X-GitHub-Api-Version', '2022-11-28');
    final res = await req.close().timeout(_timeout);
    final body = await utf8.decoder.bind(res).join().timeout(_timeout);
    if (res.statusCode != 200) {
      return (statusCode: res.statusCode, json: null);
    }
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      return (statusCode: res.statusCode, json: decoded);
    }
    return (statusCode: res.statusCode, json: null);
  }

  @override
  Future<String?> downloadApk(
    AppReleaseInfo release, {
    DownloadProgressCallback? onProgress,
  }) async {
    if (!isSupported) {
      return null;
    }
    final uri = Uri.tryParse(release.apkUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      return null;
    }
    final dirPath = await _channel.invokeMethod<String>('getUpdateCacheDir');
    if (dirPath == null || dirPath.isEmpty) {
      return null;
    }

    final partFile =
        File('$dirPath${Platform.pathSeparator}LanguageQuest.apk.part');
    final targetFile =
        File('$dirPath${Platform.pathSeparator}LanguageQuest.apk');
    if (partFile.existsSync()) {
      try {
        partFile.deleteSync();
      } catch (_) {}
    }

    final client = HttpClient()..connectionTimeout = _timeout;
    IOSink? sink;
    try {
      final req = await client.getUrl(uri).timeout(_timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'LanguageQuest-App');
      final res = await req.close().timeout(_timeout);
      if (res.statusCode != 200) {
        return null;
      }
      final contentType = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (contentType == 'text/html') {
        return null;
      }

      final total =
          res.contentLength > 0 ? res.contentLength : release.apkSizeBytes;
      sink = partFile.openWrite();
      var received = 0;
      var lastReported = 0;
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        if (received - lastReported >= 65536 ||
            (total != null && received >= total)) {
          lastReported = received;
          onProgress?.call(received, total);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (received <= 0) {
        if (partFile.existsSync()) {
          partFile.deleteSync();
        }
        return null;
      }
      onProgress?.call(received, total);
      if (targetFile.existsSync()) {
        targetFile.deleteSync();
      }
      final renamed = await partFile.rename(targetFile.path);
      return renamed.path;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (partFile.existsSync()) {
          partFile.deleteSync();
        }
      } catch (_) {}
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    if (!isSupported) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openInstallPermissionSettings() async {
    if (!isSupported) {
      return false;
    }
    try {
      return await _channel
              .invokeMethod<bool>('openInstallPermissionSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<ApkInstallOutcome> installApk(String filePath) async {
    if (!isSupported) {
      return ApkInstallOutcome.failed;
    }
    if (!File(filePath).existsSync()) {
      return ApkInstallOutcome.failed;
    }
    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      return ApkInstallOutcome.permissionRequired;
    }
    try {
      final launched = await _channel.invokeMethod<bool>(
            'installApk',
            {'path': filePath},
          ) ??
          false;
      return launched ? ApkInstallOutcome.launched : ApkInstallOutcome.failed;
    } catch (_) {
      return ApkInstallOutcome.failed;
    }
  }
}
