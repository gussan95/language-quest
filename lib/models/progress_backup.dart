import 'dart:convert';

import 'progress.dart';

enum BackupValidationError {
  empty,
  invalidJson,
  unsupportedApp,
  unsupportedVersion,
  invalidStructure,
}

class BackupParseResult {
  const BackupParseResult({this.backup, this.error});

  final ProgressBackup? backup;
  final BackupValidationError? error;

  bool get isValid => backup != null && error == null;
}

/// 学習データバックアップのファイル形式（マスターデータは含めない）。
class ProgressBackup {
  const ProgressBackup({
    required this.app,
    required this.backupVersion,
    required this.dataVersion,
    required this.exportedAt,
    required this.progress,
  });

  static const String appId = 'language_quest';
  static const int currentBackupVersion = 1;

  factory ProgressBackup.create(
    Progress progress, {
    required DateTime exportedAt,
  }) {
    return ProgressBackup(
      app: appId,
      backupVersion: currentBackupVersion,
      dataVersion: Progress.currentVersion,
      exportedAt: exportedAt,
      progress: progress,
    );
  }

  final String app;
  final int backupVersion;
  final int dataVersion;

  /// バックアップ作成日時（旧形式の生 Progress JSON 互換読み込み時のみ null）
  final DateTime? exportedAt;
  final Progress progress;

  int get learnedItemCount =>
      progress.states.values.where((s) => s.learned).length;

  int get excludedItemCount => progress.excludedItemIds.length;

  int get sentenceRecordCount => progress.sentenceRecords.length;

  int get unlockedLevel => progress.unlockedLevel;

  Map<String, dynamic> toJson() {
    return {
      'app': app,
      'backupVersion': backupVersion,
      'dataVersion': dataVersion,
      'exportedAt': exportedAt?.toUtc().toIso8601String(),
      'progress': progress.toJson(),
    };
  }

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  static String defaultFileName(DateTime at) {
    final local = at.toLocal();
    String pad2(int v) => v.toString().padLeft(2, '0');
    return 'language_quest_backup_'
        '${local.year}${pad2(local.month)}${pad2(local.day)}_'
        '${pad2(local.hour)}${pad2(local.minute)}${pad2(local.second)}.json';
  }

  static BackupParseResult parse(String raw) {
    if (raw.trim().isEmpty) {
      return const BackupParseResult(error: BackupValidationError.empty);
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const BackupParseResult(error: BackupValidationError.invalidJson);
    }
    if (decoded is! Map<String, dynamic>) {
      return const BackupParseResult(error: BackupValidationError.invalidJson);
    }

    // エンベロープ形式
    if (decoded.containsKey('progress') ||
        decoded.containsKey('backupVersion') ||
        decoded.containsKey('app')) {
      return _parseEnvelope(decoded);
    }

    // 旧形式（生 Progress JSON）の互換読み込み
    if (decoded.containsKey('states') || decoded.containsKey('version')) {
      return _parseLegacyProgress(decoded);
    }

    return const BackupParseResult(
      error: BackupValidationError.invalidStructure,
    );
  }

  static BackupParseResult _parseEnvelope(Map<String, dynamic> decoded) {
    if (decoded['app'] != appId) {
      return const BackupParseResult(
        error: BackupValidationError.unsupportedApp,
      );
    }
    final backupVersion = decoded['backupVersion'];
    if (backupVersion is! int ||
        backupVersion < 1 ||
        backupVersion > currentBackupVersion) {
      return const BackupParseResult(
        error: BackupValidationError.unsupportedVersion,
      );
    }
    final dataVersion = decoded['dataVersion'];
    if (dataVersion is! int ||
        dataVersion < 1 ||
        dataVersion > Progress.currentVersion) {
      return const BackupParseResult(
        error: BackupValidationError.unsupportedVersion,
      );
    }
    final rawExportedAt = decoded['exportedAt'];
    if (rawExportedAt is! String) {
      return const BackupParseResult(
        error: BackupValidationError.invalidStructure,
      );
    }
    final exportedAt = DateTime.tryParse(rawExportedAt);
    if (exportedAt == null) {
      return const BackupParseResult(
        error: BackupValidationError.invalidStructure,
      );
    }
    final rawProgress = decoded['progress'];
    if (rawProgress is! Map<String, dynamic>) {
      return const BackupParseResult(
        error: BackupValidationError.invalidStructure,
      );
    }
    final innerVersion = rawProgress['version'];
    if (innerVersion != null) {
      if (innerVersion is! int ||
          innerVersion < 1 ||
          innerVersion > Progress.currentVersion) {
        return const BackupParseResult(
          error: BackupValidationError.unsupportedVersion,
        );
      }
    }
    try {
      final progress = Progress.fromJson(rawProgress);
      return BackupParseResult(
        backup: ProgressBackup(
          app: appId,
          backupVersion: backupVersion,
          dataVersion: dataVersion,
          exportedAt: exportedAt,
          progress: progress,
        ),
      );
    } catch (_) {
      return const BackupParseResult(
        error: BackupValidationError.invalidStructure,
      );
    }
  }

  static BackupParseResult _parseLegacyProgress(Map<String, dynamic> decoded) {
    final version = decoded['version'];
    if (version != null) {
      if (version is! int || version < 1 || version > Progress.currentVersion) {
        return const BackupParseResult(
          error: BackupValidationError.unsupportedVersion,
        );
      }
    }
    try {
      final progress = Progress.fromJson(decoded);
      return BackupParseResult(
        backup: ProgressBackup(
          app: appId,
          backupVersion: 0,
          dataVersion: version is int ? version : 1,
          exportedAt: null,
          progress: progress,
        ),
      );
    } catch (_) {
      return const BackupParseResult(
        error: BackupValidationError.invalidStructure,
      );
    }
  }
}
