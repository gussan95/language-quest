import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'backup/backup_file_service.dart';
import 'data/content_repository.dart';
import 'data/reminder_settings_store.dart';
import 'data/study_settings_store.dart';
import 'logic/choice_question_builder.dart';
import 'logic/progress_service.dart';
import 'logic/session_builder.dart';
import 'logic/study_session.dart';
import 'models/study_settings.dart';
import 'reminder/reminder_bridge.dart';
import 'reminder/reminder_coordinator.dart';
import 'reminder/reminder_models.dart';
import 'screens/home_screen.dart';
import 'screens/learn_screen.dart';
import 'screens/quick_review_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/study_screen.dart';
import 'speech/speech_services.dart';
import 'update/app_update_service.dart';

class LanguageQuestApp extends StatefulWidget {
  const LanguageQuestApp({
    super.key,
    required this.content,
    required this.progressService,
    this.settingsService,
    this.reminderSettingsService,
    this.reminderBridge,
    this.random,
    this.speech,
    this.backupFileService,
    this.updateService,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final StudySettingsService? settingsService;
  final ReminderSettingsService? reminderSettingsService;
  final ReminderBridge? reminderBridge;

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
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final SpeechServices _speech =
      widget.speech ?? SpeechServices.platform();
  late final BackupFileService _backupFileService =
      widget.backupFileService ?? BackupFileService.platform();
  late final AppUpdateService _updateService =
      widget.updateService ?? AppUpdateService.platform();
  late final StudySettingsService _settingsService =
      widget.settingsService ?? StudySettingsService.inMemory();
  late final ReminderSettingsService _reminderSettingsService =
      widget.reminderSettingsService ?? ReminderSettingsService.inMemory();
  late final ReminderBridge _reminderBridge =
      widget.reminderBridge ?? ReminderBridge.platform();
  late final ReminderCoordinator _reminderCoordinator = ReminderCoordinator(
    content: widget.content,
    progressService: widget.progressService,
    settingsService: _reminderSettingsService,
    bridge: _reminderBridge,
    ownsBridge: widget.reminderBridge == null,
  );
  late final Random _random = widget.random ?? Random();
  final ChoicePositionHistory _choicePositionHistory = ChoicePositionHistory();
  StreamSubscription<PendingLaunchAction>? _launchSub;
  bool _openingAction = false;

  @override
  void initState() {
    super.initState();
    _launchSub = _reminderBridge.launchActions.listen(_handleLaunchAction);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        return;
      }
      await _reminderCoordinator.onAppResumed();
      final initial = await _reminderBridge.consumeInitialLaunchAction();
      if (initial != null && mounted) {
        await _handleLaunchAction(initial);
      }
    });
  }

  @override
  void dispose() {
    _launchSub?.cancel();
    _reminderCoordinator.dispose();
    if (widget.speech == null) {
      _speech.dispose();
    }
    super.dispose();
  }

  Future<void> _handleLaunchAction(PendingLaunchAction action) async {
    if (!mounted || _openingAction) {
      return;
    }
    final nav = _navigatorKey.currentState;
    if (nav == null) {
      return;
    }
    _openingAction = true;
    try {
      await _reminderCoordinator.onAppResumed();
      await widget.progressService.reloadFromStore();
      if (!mounted) {
        return;
      }
      switch (action.type) {
        case PendingLaunchActionType.none:
          break;
        case PendingLaunchActionType.quickReview:
          if (action.source == QuickReviewLaunchSource.widget) {
            if (_reminderCoordinator.inAppStudyActive) {
              return;
            }
            final session = StudySession.dynamic(
              nextEntryProvider: (now, lastQuestionId) =>
                  SessionBuilder.pickNextRetentionEntry(
                content: widget.content,
                progress: widget.progressService.progress,
                now: now,
                random: _random,
                userPrefersTyping: _settingsService.mode == StudyMode.typing,
                lastQuestionId: lastQuestionId,
              ),
              progressService: widget.progressService,
              nouns: widget.content.nouns,
            );
            if (session.isFinished) {
              final ctx = _navigatorKey.currentContext;
              if (ctx != null && ctx.mounted) {
                ScaffoldMessenger.of(ctx)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(content: Text('現在、復習対象の単語はありません')),
                  );
              }
              return;
            }
            await _reminderCoordinator.setInAppStudyActive(true);
            try {
              await nav.push(
                MaterialPageRoute<void>(
                  builder: (_) => StudyScreen(
                    session: session,
                    content: widget.content,
                    settingsService: _settingsService,
                    random: _random,
                    choicePositionHistory: _choicePositionHistory,
                  ),
                ),
              );
            } finally {
              await _reminderCoordinator.setInAppStudyActive(false);
            }
            break;
          }
          if (_reminderCoordinator.quickReviewOpen) {
            return;
          }
          await nav.push(
            PageRouteBuilder<void>(
              opaque: false,
              barrierDismissible: false,
              pageBuilder: (_, __, ___) => QuickReviewScreen(
                content: widget.content,
                progressService: widget.progressService,
                studySettingsService: _settingsService,
                reminderSettingsService: _reminderSettingsService,
                source: action.source,
                random: _random,
                choicePositionHistory: _choicePositionHistory,
              ),
            ),
          );
          break;
        case PendingLaunchActionType.learn:
          await _reminderCoordinator.setInAppStudyActive(true);
          try {
            await nav.push(
              MaterialPageRoute<void>(
                builder: (_) => LearnScreen(
                  content: widget.content,
                  progressService: widget.progressService,
                  random: _random,
                ),
              ),
            );
          } finally {
            await _reminderCoordinator.setInAppStudyActive(false);
          }
          break;
        case PendingLaunchActionType.pauseSheet:
          final ctx = _navigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            await showPauseDurationSheet(
              ctx,
              settingsService: _reminderSettingsService,
              now: widget.progressService.now(),
            );
            if (action.source != QuickReviewLaunchSource.inApp) {
              await _reminderBridge.finishQuickReviewHost();
            }
          }
          break;
      }
    } finally {
      _openingAction = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Language Quest',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      builder: (context, child) => ReminderScope(
        coordinator: _reminderCoordinator,
        child: BackupFileScope(
          service: _backupFileService,
          child: AppUpdateScope(
            service: _updateService,
            child: SpeechScope(services: _speech, child: child!),
          ),
        ),
      ),
      home: HomeScreen(
        content: widget.content,
        progressService: widget.progressService,
        random: _random,
        settingsService: _settingsService,
        reminderSettingsService: _reminderSettingsService,
        choicePositionHistory: _choicePositionHistory,
      ),
    );
  }
}
