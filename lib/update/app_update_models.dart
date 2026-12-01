/// アプリバージョン（セマンティックバージョン＋ビルド番号）
class AppVersion implements Comparable<AppVersion> {
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.buildNumber = 0,
  });

  final int major;
  final int minor;
  final int patch;
  final int buildNumber;

  /// `0.1.0+2`, `v0.1.0+2`, `v0.1.0-b2`, `v0.1.0-build.2`, `0.2.0` 等を解析する。
  static AppVersion? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final match = RegExp(
      r'^v?(\d+)\.(\d+)\.(\d+)(?:(?:\+|-b(?:uild\.?)?|\.)(\d+))?(?:[-+].*)?$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (match == null) {
      return null;
    }
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) {
      return null;
    }
    final build =
        match.group(4) != null ? (int.tryParse(match.group(4)!) ?? 0) : 0;
    return AppVersion(
      major: major,
      minor: minor,
      patch: patch,
      buildNumber: build,
    );
  }

  /// 「v0.1.0+2」形式の人間向け表記。
  String get displayLabel => buildNumber > 0
      ? 'v$major.$minor.$patch+$buildNumber'
      : 'v$major.$minor.$patch';

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    return buildNumber.compareTo(other.buildNumber);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppVersion &&
          major == other.major &&
          minor == other.minor &&
          patch == other.patch &&
          buildNumber == other.buildNumber;

  @override
  int get hashCode => Object.hash(major, minor, patch, buildNumber);

  @override
  String toString() => displayLabel;
}

/// GitHub Releases の最新リリース情報。
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.apkUrl,
    required this.apkFileName,
    this.apkSizeBytes,
    this.releaseNotes = '',
    this.htmlUrl,
  });

  final String tagName;
  final AppVersion version;
  final String apkUrl;
  final String apkFileName;
  final int? apkSizeBytes;
  final String releaseNotes;
  final String? htmlUrl;
}

/// アップデート確認の結果種別。
enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  notConfigured,
  notFound,
  noRelease,
  noApkAsset,
  networkError,
  invalidResponse,
}

/// アップデート確認の戻り値。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.latestRelease,
    this.errorMessage,
  });

  final UpdateCheckStatus status;
  final AppVersion currentVersion;
  final AppReleaseInfo? latestRelease;
  final String? errorMessage;
}

/// APK インストーラー起動時の結果。
enum ApkInstallOutcome {
  launched,
  permissionRequired,
  failed,
}

typedef DownloadProgressCallback = void Function(
  int receivedBytes,
  int? totalBytes,
);
