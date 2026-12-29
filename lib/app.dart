import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'analytics/analytics_service.dart';
import 'analytics/analytics_store.dart';
import 'backup/backup_file_service.dart';
import 'data/content_repository.dart';
import 'data/reminder_settings_store.dart';
import 'data/study_settings_store.dart';
import 'logic/choice_question_builder.dart';
import 'logic/progress_service.dart';
import 'reminder/reminder_bridge.dart';
import 'reminder/reminder_coordinator.dart';
import 'reminder/reminder_models.dart';
import 'screens/home_screen.dart';
import 'screens/learn_screen.dart';
import 'screens/quick_review_screen.dart';
import 'screens/settings_screen.dart';
import 'speech/speech_services.dart';
import 'sync/cloud_auth_provider.dart';
import 'sync/cloud_sync_backend.dart';
import 'sync/sync_coordinator.dart';
import 'sync/sync_outbox_store.dart';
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
    this.syncCoordinator,
    this.analyticsService,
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

  /// クラウド同期コーディネーター。省略時は未設定（ローカルモード）スタブを使う。
  final SyncCoordinator? syncCoordinator;

  /// 学習分析サービス。省略時はインメモリ実装を使う（既存テスト互換）。
  final AnalyticsService? analyticsService;

  @override
  State<LanguageQuestApp> createState() => _LanguageQuestAppState();
}

class _LanguageQuestAppState extends State<LanguageQuestApp>
    with WidgetsBindingObserver {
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
  late final SyncCoordinator _syncCoordinator = widget.syncCoordinator ??
      SyncCoordinator(
        content: widget.content,
        progressService: widget.progressService,
        authProvider: const UnconfiguredCloudAuthProvider(),
        backend: const UnconfiguredCloudSyncBackend(),
        outboxStore: InMemorySyncOutboxStore(),
        autoStart: false,
      );
  late final AnalyticsService _analyticsService = widget.analyticsService ??
      AnalyticsService(
        store: InMemoryAnalyticsStore(),
        clock: widget.progressService.now,
        autoLoad: false,
      );
  late final Random _random = widget.random ?? Random();
  final ChoicePositionHistory _choicePositionHistory = ChoicePositionHistory();
  StreamSubscription<PendingLaunchAction>? _launchSub;
  bool _openingAction = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncCoordinator.onAppResumed());
      _analyticsService.timeTracker.resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_syncCoordinator.onAppPaused());
      unawaited(_analyticsService
          .recordTimeSpan(_analyticsService.timeTracker.pause()));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _launchSub?.cancel();
    _reminderCoordinator.dispose();
    if (widget.syncCoordinator == null) {
      _syncCoordinator.dispose();
    }
    if (widget.analyticsService == null) {
      _analyticsService.dispose();
    }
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
      // 旧ウィジェットの PendingIntent キャッシュが残っていても、
      // ウィジェットタップ時は特別な小さい画面等を出さず通常のホーム画面を開く
      if (action.source == QuickReviewLaunchSource.widget) {
        return;
      }
      switch (action.type) {
        case PendingLaunchActionType.none:
          break;
        case PendingLaunchActionType.quickReview:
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
      builder: (context, child) => SyncScope(
        coordinator: _syncCoordinator,
        child: AnalyticsScope(
          service: _analyticsService,
          child: ReminderScope(
            coordinator: _reminderCoordinator,
            child: BackupFileScope(
              service: _backupFileService,
              child: AppUpdateScope(
                service: _updateService,
                child: SpeechScope(services: _speech, child: child!),
              ),
            ),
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
