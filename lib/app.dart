import 'dart:math';

import 'package:flutter/material.dart';

import 'backup/backup_file_service.dart';
import 'data/content_repository.dart';
import 'data/study_settings_store.dart';
import 'logic/choice_question_builder.dart';
import 'logic/progress_service.dart';
import 'screens/home_screen.dart';
import 'speech/speech_services.dart';
import 'update/app_update_service.dart';

class LanguageQuestApp extends StatefulWidget {
  const LanguageQuestApp({
    super.key,
    required this.content,
    required this.progressService,
    this.settingsService,
    this.random,
    this.speech,
    this.backupFileService,
    this.updateService,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final StudySettingsService? settingsService;

  /// 出題順のランダム化に使う。テストではシードを固定して渡す。
  final Random? random;

  /// 音声機能（読み上げ・音声入力）。省略時はブラウザの Web Speech API を使う。
  /// テストでは偽物のエンジンを渡す。
  final SpeechServices? speech;

  /// バックアップファイルの保存・読み込み。省略時は実行環境に合った実装を使う。
  final BackupFileService? backupFileService;

  /// Android アプリ内アップデート。省略時は実行環境に合った実装を使う。
  final AppUpdateService? updateService;

  @override
  State<LanguageQuestApp> createState() => _LanguageQuestAppState();
}

class _LanguageQuestAppState extends State<LanguageQuestApp> {
  late final SpeechServices _speech =
      widget.speech ?? SpeechServices.platform();
  late final BackupFileService _backupFileService =
      widget.backupFileService ?? BackupFileService.platform();
  late final AppUpdateService _updateService =
      widget.updateService ?? AppUpdateService.platform();
  late final StudySettingsService _settingsService =
      widget.settingsService ?? StudySettingsService.inMemory();
  late final Random _random = widget.random ?? Random();
  final ChoicePositionHistory _choicePositionHistory = ChoicePositionHistory();

  @override
  void dispose() {
    if (widget.speech == null) {
      _speech.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Language Quest',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      builder: (context, child) => BackupFileScope(
        service: _backupFileService,
        child: AppUpdateScope(
          service: _updateService,
          child: SpeechScope(services: _speech, child: child!),
        ),
      ),
      home: HomeScreen(
        content: widget.content,
        progressService: widget.progressService,
        random: _random,
        settingsService: _settingsService,
        choicePositionHistory: _choicePositionHistory,
      ),
    );
  }
}
