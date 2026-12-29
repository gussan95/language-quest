import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analytics/analytics_service.dart';
import '../backup/backup_file_service.dart';
import '../data/content_repository.dart';
import '../data/reminder_settings_store.dart';
import '../data/study_settings_store.dart';
import '../logic/choice_question_builder.dart';
import '../logic/level_rules.dart';
import '../logic/progress_service.dart';
import '../logic/review_level.dart';
import '../logic/session_builder.dart';
import '../logic/study_session.dart';
import '../models/progress_backup.dart';
import '../models/study_settings.dart';
import '../reminder/reminder_bridge.dart';
import '../reminder/reminder_coordinator.dart';
import '../sync/sync_coordinator.dart';
import '../update/app_update_models.dart';
import '../update/app_update_service.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/sync_status_widgets.dart';
import 'analytics_screen.dart';
import 'learn_screen.dart';
import 'settings_screen.dart';
import 'study_screen.dart';
import 'word_list_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.content,
    required this.progressService,
    required this.random,
    this.settingsService,
    this.reminderSettingsService,
    this.choicePositionHistory,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final Random random;
  final StudySettingsService? settingsService;
  final ReminderSettingsService? reminderSettingsService;
  final ChoicePositionHistory? choicePositionHistory;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  Timer? _refreshTimer;
  late final StudySettingsService _settingsService =
      widget.settingsService ?? StudySettingsService.inMemory();
  late final ReminderSettingsService _reminderSettingsService =
      widget.reminderSettingsService ?? ReminderSettingsService.inMemory();
  late final ChoicePositionHistory _choicePositionHistory =
      widget.choicePositionHistory ?? ChoicePositionHistory();
  AppUpdateService? _updateService;
  ReminderCoordinator? _reminderCoordinator;
  bool _didAutoCheckUpdate = false;
  bool _isCheckingAutoUpdate = false;
  UpdateCheckResult? _latestUpdateCheck;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reminderCoordinator = ReminderScope.maybeOf(context);
    final service = AppUpdateScope.maybeOf(context);
    if (!identical(_updateService, service)) {
      _updateService = service;
      if (!_didAutoCheckUpdate && (service?.isSupported ?? false)) {
        _didAutoCheckUpdate = true;
        _runAutoUpdateCheck();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runAutoUpdateCheck();
      _reminderCoordinator?.onAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _reminderCoordinator?.syncAll();
    }
  }

  Future<void> _runAutoUpdateCheck() async {
    final service = _updateService;
    if (service == null || !service.isSupported || _isCheckingAutoUpdate) {
      return;
    }
    _isCheckingAutoUpdate = true;
    try {
      final repo = await service.loadRepository();
      if (!mounted) {
        return;
      }
      if (repo.trim().isEmpty) {
        if (_latestUpdateCheck != null) {
          setState(() => _latestUpdateCheck = null);
        }
        return;
      }
      final result = await service.checkForUpdate();
      if (!mounted) {
        return;
      }
      final release = result.latestRelease;
      if (result.status == UpdateCheckStatus.updateAvailable &&
          release != null &&
          AppUpdateService.isUpdateAvailable(
            current: result.currentVersion,
            latest: release.version,
          )) {
        setState(() => _latestUpdateCheck = result);
        return;
      }
      if (result.status == UpdateCheckStatus.networkError ||
          result.status == UpdateCheckStatus.invalidResponse) {
        final cachedRelease = _latestUpdateCheck?.latestRelease;
        if (cachedRelease != null &&
            !AppUpdateService.isUpdateAvailable(
              current: result.currentVersion,
              latest: cachedRelease.version,
            )) {
          setState(() => _latestUpdateCheck = null);
        }
        return;
      }
      if (_latestUpdateCheck != null) {
        setState(() => _latestUpdateCheck = null);
      }
    } finally {
      _isCheckingAutoUpdate = false;
    }
  }

  Future<void> _openUpdateDialog({bool autoStartDownload = false}) async {
    final service = _updateService;
    if (service == null || !service.isSupported) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _AppUpdateDialog(
        updateService: service,
        initialCheck: _latestUpdateCheck,
        autoStartDownload: autoStartDownload,
        onResultChanged: (result) {
          if (!mounted) {
            return;
          }
          setState(() {
            _latestUpdateCheck =
                result?.status == UpdateCheckStatus.updateAvailable
                    ? result
                    : null;
          });
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.progressService.addListener(_onProgressServiceChanged);
    _scheduleRefresh();
    if (widget.progressService.recoveredFromCorruptedData) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        widget.progressService.acknowledgeRecovery();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              key: Key('recoverySnackBar'),
              content: Text('保存データを読み込めなかったため初期状態から開始しました（元データは退避済み）'),
            ),
          );
      });
    }
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.progressService, widget.progressService)) {
      oldWidget.progressService.removeListener(_onProgressServiceChanged);
      widget.progressService.addListener(_onProgressServiceChanged);
    }
    _scheduleRefresh();
  }

  @override
  void dispose() {
    widget.progressService.removeListener(_onProgressServiceChanged);
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _onProgressServiceChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    final next = SessionBuilder.nextAvailableAt(
      content: widget.content,
      progress: widget.progressService.progress,
    );
    if (next == null) {
      return;
    }
    final diff = next.difference(widget.progressService.now());
    if (diff <= Duration.zero) {
      return;
    }
    final delay = diff <= const Duration(minutes: 1)
        ? diff + const Duration(milliseconds: 100)
        : const Duration(minutes: 1);
    _refreshTimer = Timer(delay, () {
      if (!mounted) {
        return;
      }
      setState(() {});
      _reminderCoordinator?.syncAll();
      _scheduleRefresh();
    });
  }

  Future<void> _openWordList() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WordListScreen(
          content: widget.content,
          progressService: widget.progressService,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
      _scheduleRefresh();
    }
  }

  Future<void> _openBackupDialog() async {
    final restored = await showDialog<bool>(
      context: context,
      builder: (_) => _BackupDialog(progressService: widget.progressService),
    );
    if (restored == true && mounted) {
      setState(() {});
      _scheduleRefresh();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('学習データを復元しました')),
        );
    }
  }

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('学習データをリセット'),
        content: const Text(
          '単語の記憶状態・学習途中データ・文章の習得状況・プレイヤーレベル・冠詞の誤りの記録を'
          'すべて消して最初からやり直します。元に戻せません。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: const Key('confirmReset'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('リセット'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      return;
    }
    final done = await widget.progressService.reset();
    if (!mounted) {
      return;
    }
    if (done) {
      _choicePositionHistory.clear();
      unawaited(AnalyticsScope.maybeOf(context)?.reset());
    }
    setState(() {});
    _scheduleRefresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(done ? '学習データをリセットしました' : 'リセットを保存できませんでした'),
      ),
    );
  }

  /// 定着対象がないときの次の復習までの案内（待機専用画面やカウントダウンは設けない）
  String _waitingMessage({RetentionScope scope = RetentionScope.all}) {
    final service = widget.progressService;
    final next = SessionBuilder.nextAvailableAt(
      content: widget.content,
      progress: service.progress,
      scope: scope,
    );
    if (next == null) {
      if (scope == RetentionScope.longTermChallenge) {
        return 'まだ長期記憶チャレンジ（段階9以上）の対象形態がありません';
      }
      return 'まだ復習対象の単語がありません（まず学習モードで新しい単語を覚えましょう）';
    }
    final wait = next.difference(service.now());
    if (wait <= Duration.zero) {
      return 'もうすぐ復習できます';
    }
    return '現在は復習待ちです（次の復習目安：あと'
        '${ReviewLevel.formatDuration(wait, roundUp: true)}）';
  }

  Future<void> _openAnalytics() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnalyticsScreen(
          content: widget.content,
          progressService: widget.progressService,
          analyticsService: AnalyticsScope.maybeOf(context),
          backupFileService: BackupFileScope.maybeOf(context),
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          reminderSettingsService: _reminderSettingsService,
          progressService: widget.progressService,
          bridge: _reminderCoordinator?.bridge,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _addWidgetFromPrompt() async {
    final coordinator = _reminderCoordinator;
    if (coordinator != null && coordinator.isSupported) {
      final status = await coordinator.bridge.getPermissionStatus();
      if (status.canPinWidget) {
        final ok = await coordinator.bridge.requestPinWidget();
        if (ok) {
          await _reminderSettingsService.dismissWidgetPrompt();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('ウィジェット追加の確認画面を開きました')),
            );
          }
          return;
        }
      }
    }
    if (mounted) {
      await showWidgetSetupGuideDialog(context);
    }
  }

  Future<void> _startLearn() async {
    await _reminderCoordinator?.setInAppStudyActive(true);
    try {
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LearnScreen(
            content: widget.content,
            progressService: widget.progressService,
            random: widget.random,
            onProgressChanged: () {
              if (mounted) {
                setState(() {});
                _scheduleRefresh();
              }
            },
          ),
        ),
      );
    } finally {
      await _reminderCoordinator?.setInAppStudyActive(false);
    }
    if (mounted) {
      setState(() {});
      _scheduleRefresh();
    }
  }

  Future<void> _startRetention({
    RetentionScope scope = RetentionScope.shortAndMid,
  }) async {
    final session = StudySession.dynamic(
      nextEntryWithContextProvider: (now, lastEntry) =>
          SessionBuilder.pickNextRetentionEntry(
        content: widget.content,
        progress: widget.progressService.progress,
        now: now,
        random: widget.random,
        userPrefersTyping: _settingsService.mode == StudyMode.typing,
        lastQuestionId: lastEntry?.question.questionId,
        lastAnchorItemId: lastEntry?.anchorItemId,
        lastPrimaryItemIds: lastEntry?.effectivePrimaryItemIds.toSet(),
        scope: scope,
      ),
      progressService: widget.progressService,
      nouns: widget.content.nouns,
    );
    if (session.isFinished) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_waitingMessage(scope: scope))),
      );
      return;
    }
    await _reminderCoordinator?.setInAppStudyActive(true);
    try {
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => StudyScreen(
            session: session,
            content: widget.content,
            settingsService: _settingsService,
            random: widget.random,
            choicePositionHistory: _choicePositionHistory,
            scope: scope,
            onProgressChanged: () {
              if (mounted) {
                setState(() {});
                _scheduleRefresh();
              }
            },
          ),
        ),
      );
    } finally {
      await _reminderCoordinator?.setInAppStudyActive(false);
    }
    if (mounted) {
      setState(() {});
      _scheduleRefresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.progressService;
    final progress = service.progress;
    final now = service.now();

    final unlearnedCount = SessionBuilder.unlearnedCount(
      content: widget.content,
      progress: progress,
    );
    final activeLearn = progress.activeLearnSession;
    final hasResumeLearn = activeLearn != null && !activeLearn.isComplete;

    final learnedCount = SessionBuilder.learnedCount(
      content: widget.content,
      progress: progress,
    );
    final breakdown = SessionBuilder.retentionBreakdown(
      content: widget.content,
      progress: progress,
      now: now,
    );
    final shortMidDueCount = breakdown.shortAndMidForms;
    final longTermDueCount = breakdown.longTermDueForms;

    final level = service.playerLevel;
    final levelProgress =
        LevelRules.progressFor(widget.content, progress, level);
    final isMax = LevelRules.isMaxLevel(widget.content, level);
    final theme = Theme.of(context);

    final learnLabel = hasResumeLearn
        ? '学習を再開する（残り${activeLearn.remainingWordCount}語）'
        : (unlearnedCount > 0 && unlearnedCount < 5
            ? '新しい$unlearnedCount単語を学習する'
            : '新しい5単語を学習する');

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Builder(
                    builder: (context) {
                      final sync = SyncScope.maybeOf(context);
                      if (sync == null) {
                        return const SizedBox(width: 48);
                      }
                      return SyncStatusButton(
                        coordinator: sync,
                        onOpenSettings: _openSettings,
                      );
                    },
                  ),
                  Expanded(
                    child: SingleLineButtonText(
                      'Language Quest',
                      key: const Key('appTitle'),
                      alignment: Alignment.center,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    key: const Key('settingsButton'),
                    tooltip: '学習スタイルと通知設定',
                    icon: const Icon(Icons.settings_outlined),
                    onPressed: _openSettings,
                  ),
                ],
              ),
              if ((_reminderCoordinator?.isSupported ?? false))
                ListenableBuilder(
                  listenable: _reminderSettingsService,
                  builder: (context, _) {
                    final rs = _reminderSettingsService.settings;
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            key: const Key('courseStatusChip'),
                            avatar: Text(rs.course.emoji),
                            label: Text(
                              rs.courseSelected
                                  ? '${rs.course.title}${rs.isPausedAt(now) ? '（停止中）' : ''}'
                                  : '学習スタイル未選択（おすすめ：通常コース）',
                            ),
                            onPressed: _openSettings,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              if ((_updateService?.isSupported ?? false) &&
                  _latestUpdateCheck?.status ==
                      UpdateCheckStatus.updateAvailable &&
                  _latestUpdateCheck?.latestRelease != null) ...[
                const SizedBox(height: 12),
                Card(
                  key: const Key('updateAvailableCard'),
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.system_update,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '新しいバージョンがあります（${_latestUpdateCheck!.latestRelease!.version.displayLabel}）',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                              Text(
                                'アプリ内から直接ダウンロードして更新できます',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          key: const Key('bannerUpdateButton'),
                          onPressed: () =>
                              _openUpdateDialog(autoStartDownload: true),
                          child: const SingleLineButtonText('今すぐ更新'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              // 学習モードカード（未学習単語の学習・復習期限があっても利用可能）
              Card(
                key: const Key('learnModeCard'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.menu_book_outlined,
                              color: theme.colorScheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '学習モード',
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '新しい単語の意味・発音・つづり・活用形を覚えます',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      _StatRow(label: '未学習単語', value: '$unlearnedCount語'),
                      if (hasResumeLearn)
                        _StatRow(
                          label: '学習途中',
                          value: '残り${activeLearn.remainingWordCount}語',
                        ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: Key(hasResumeLearn
                              ? 'resumeLearnButton'
                              : 'startLearnButton'),
                          onPressed: (hasResumeLearn || unlearnedCount > 0)
                              ? _startLearn
                              : null,
                          child: SingleLineButtonText(
                            learnLabel,
                            style: const TextStyle(fontSize: 16.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // 定着モードカード（短期・中期記憶：段階1〜8＋初回復習待ち）
              Card(
                key: const Key('retentionModeCard'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.psychology_outlined,
                              color: theme.colorScheme.secondary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '定着モード',
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '初回復習待ち・短期・中期記憶（段階1〜8）を形態別に復習します',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      _StatRow(
                        label: '復習待ち',
                        value:
                            '${breakdown.shortAndMidWords}単語・${breakdown.shortAndMidForms}形態',
                      ),
                      _StatRow(
                        label: '内訳（初回復習待ち / 短期 / 中期）',
                        value:
                            '${breakdown.firstReviewForms} / ${breakdown.shortDueForms} / ${breakdown.midDueForms} 形態',
                      ),
                      if (shortMidDueCount == 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _waitingMessage(scope: RetentionScope.shortAndMid),
                            key: const Key('waitingMessage'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 50,
                        child: FilledButton.tonal(
                          key: const Key('startRetentionButton'),
                          onPressed: shortMidDueCount > 0
                              ? () => _startRetention(
                                  scope: RetentionScope.shortAndMid)
                              : null,
                          child: SingleLineButtonText(
                            '復習を開始する（${breakdown.shortAndMidWords}単語・$shortMidDueCount形態）',
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // 長期記憶チャレンジカード（段階9〜15：文章入力強制）
              Card(
                key: const Key('longTermChallengeCard'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.auto_awesome_outlined,
                              color: Colors.green.shade700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '長期記憶チャレンジ',
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '長期記憶（段階9〜15）の形態を組み合わせて文章入力に挑戦します',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      _StatRow(
                        label: '長期定着',
                        value:
                            '${breakdown.longTermTotalWords}単語・${breakdown.longTermTotalForms}形態',
                      ),
                      _StatRow(
                        label: '復習待ち',
                        value:
                            '${breakdown.longTermDueWords}単語・${breakdown.longTermDueForms}形態',
                      ),
                      if (longTermDueCount == 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            _waitingMessage(
                                scope: RetentionScope.longTermChallenge),
                            key: const Key('challengeWaitingMessage'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.green.shade800,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 50,
                        child: FilledButton(
                          key: const Key('startChallengeButton'),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.green.shade700,
                          ),
                          onPressed: longTermDueCount > 0
                              ? () => _startRetention(
                                  scope: RetentionScope.longTermChallenge)
                              : null,
                          child: SingleLineButtonText(
                            'チャレンジ開始（${breakdown.longTermDueWords}単語・$longTermDueCount形態）',
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  child: Column(
                    children: [
                      _StatRow(
                        label: 'プレイヤーレベル',
                        value: 'Lv.$level',
                      ),
                      const Divider(),
                      _LevelProgressView(
                        progress: levelProgress,
                        isMaxLevel: isMax,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: _settingsService,
                builder: (context, _) {
                  final mode = _settingsService.mode;
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '定着モードの回答方式',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '※長期定着段階（段階9〜15）では選択式への切り替えができず、入力式が強制されます。',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          SegmentedButton<StudyMode>(
                            key: const Key('studyModeSelector'),
                            style: const ButtonStyle(
                              padding: WidgetStatePropertyAll(
                                EdgeInsets.symmetric(horizontal: 6),
                              ),
                            ),
                            segments: const [
                              ButtonSegment<StudyMode>(
                                value: StudyMode.choice,
                                icon: Icon(Icons.touch_app, size: 18),
                                label: SingleLineButtonText(
                                  '選択式',
                                  key: Key('modeChoice'),
                                ),
                              ),
                              ButtonSegment<StudyMode>(
                                value: StudyMode.typing,
                                icon: Icon(Icons.keyboard, size: 18),
                                label: SingleLineButtonText(
                                  '入力式',
                                  key: Key('modeTyping'),
                                ),
                              ),
                            ],
                            selected: {mode},
                            onSelectionChanged: (selection) {
                              if (selection.isNotEmpty) {
                                _settingsService.setMode(selection.first);
                              }
                            },
                          ),
                          if (mode == StudyMode.choice)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: SwitchListTile(
                                key: const Key('autoAdvanceSwitch'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('正解時に自動で次へ進む'),
                                subtitle: const Text(
                                  '選択式で全問正解のあと自動で次の問題へ移動',
                                ),
                                value: _settingsService.autoAdvanceOnCorrect,
                                onChanged: (value) => _settingsService
                                    .setAutoAdvanceOnCorrect(value),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('wordListButton'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: _openWordList,
                      icon: const Icon(Icons.list_alt, size: 18),
                      label: const SingleLineButtonText('単語一覧（定着段階）'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('analyticsButton'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: _openAnalytics,
                      icon: const Icon(Icons.insights_outlined, size: 18),
                      label: const SingleLineButtonText('学習分析'),
                    ),
                  ),
                ],
              ),
              if ((_reminderCoordinator?.isSupported ?? false) &&
                  learnedCount > 0)
                ListenableBuilder(
                  listenable: _reminderSettingsService,
                  builder: (context, _) {
                    if (_reminderSettingsService.widgetPromptDismissed) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Card(
                        key: const Key('homeWidgetPromptCard'),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'もっと気軽に復習しませんか？',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'ウィジェットをホーム画面に追加しておくと、毎回アプリを開く手間なく、気軽に復習できます。'
                                '通勤中や休憩時間など、ちょっとした隙間時間を活用しましょう。',
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  FilledButton.tonal(
                                    key: const Key('homeAddWidgetButton'),
                                    onPressed: _addWidgetFromPrompt,
                                    child: const SingleLineButtonText(
                                      'ウィジェットを追加する',
                                    ),
                                  ),
                                  OutlinedButton(
                                    key: const Key('homeWidgetGuideButton'),
                                    onPressed: () =>
                                        showWidgetSetupGuideDialog(context),
                                    child: const SingleLineButtonText(
                                      '設定方法を見る',
                                    ),
                                  ),
                                  TextButton(
                                    key: const Key('homeDismissWidgetButton'),
                                    onPressed: () => _reminderSettingsService
                                        .dismissWidgetPrompt(),
                                    child: const SingleLineButtonText(
                                      '後で設定する',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  if (_updateService?.isSupported ?? false)
                    TextButton(
                      key: const Key('appUpdateButton'),
                      onPressed: () => _openUpdateDialog(),
                      child: const SingleLineButtonText('アップデート'),
                    ),
                  TextButton(
                    key: const Key('backupButton'),
                    onPressed: _openBackupDialog,
                    child: const SingleLineButtonText('バックアップ / 復元'),
                  ),
                  TextButton(
                    key: const Key('resetButton'),
                    onPressed: _confirmReset,
                    child: const SingleLineButtonText('学習データをリセット'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                maxLines: 1,
                style: style?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelProgressView extends StatelessWidget {
  const _LevelProgressView({required this.progress, required this.isMaxLevel});

  final LevelProgress progress;
  final bool isMaxLevel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final level = progress.level;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Lv.$levelの単語・文章を習得しよう',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  key: const Key('levelProgressBar'),
                  value: progress.percent / 100,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${progress.percent}%',
                key: const Key('levelProgressPercent'),
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '単語 ${progress.itemsMet} / ${progress.itemsTotal}'
            '（必要 ${progress.itemsRequired}）　'
            '文章 ${progress.sentencesMet} / ${progress.sentencesTotal}'
            '（必要 ${progress.sentencesRequired}）',
            key: const Key('levelProgressDetail'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            isMaxLevel
                ? 'すべてのレベルが解放されています'
                : '次のレベルまで：Lv.$levelの単語の'
                    '${LevelRules.unlockRatioPercent}%が段階10（1日）以上になり、'
                    '文章の${LevelRules.unlockRatioPercent}%を正解すると解放',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _BackupDialog extends StatefulWidget {
  const _BackupDialog({required this.progressService});

  final ProgressService progressService;

  @override
  State<_BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<_BackupDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _saveJsonFile(BackupFileService fileService) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    final saved = await fileService.saveJsonFile(
      fileName: ProgressBackup.defaultFileName(widget.progressService.now()),
      content: widget.progressService.exportJson(),
    );
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (saved) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('バックアップファイルを保存しました')),
        );
    } else {
      setState(() => _errorText = 'バックアップファイルを保存できませんでした');
    }
  }

  Future<void> _pickJsonFile(BackupFileService fileService) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    final raw = await fileService.pickJsonFile();
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (raw == null) {
      return;
    }
    await _verifyAndRestore(raw);
  }

  Future<void> _copyExport() async {
    await Clipboard.setData(
      ClipboardData(text: widget.progressService.exportJson()),
    );
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('学習データをクリップボードにコピーしました')),
      );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null) {
      return;
    }
    setState(() {
      _controller.text = text;
      _errorText = null;
    });
  }

  String _validationErrorMessage(BackupValidationError error) {
    return switch (error) {
      BackupValidationError.empty => 'バックアップデータを入力または選択してください',
      BackupValidationError.invalidJson => 'データの形式が正しくありません（JSON ではありません）',
      BackupValidationError.unsupportedApp => 'このアプリのバックアップではありません',
      BackupValidationError.unsupportedVersion => '対応していないバックアップ形式のバージョンです',
      BackupValidationError.invalidStructure => 'データの形式が正しくありません',
    };
  }

  String _formatDateTime(DateTime dt) {
    final l = dt.toLocal();
    String p(int v) => v.toString().padLeft(2, '0');
    return '${l.year}/${p(l.month)}/${p(l.day)} ${p(l.hour)}:${p(l.minute)}';
  }

  Future<bool> _confirmRestore(ProgressBackup backup) async {
    final exportedLabel = backup.exportedAt != null
        ? '作成日時: ${_formatDateTime(backup.exportedAt!)}'
        : '作成日時: 不明（旧形式データ）';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('confirmRestoreDialog'),
        title: const Text('バックアップから復元'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(exportedLabel),
            const SizedBox(height: 4),
            Text('プレイヤーレベル: Lv.${backup.unlockedLevel}'),
            Text('学習済み単語数: ${backup.learnedItemCount} 語'),
            Text('出題しない単語数: ${backup.excludedItemCount} 語'),
            Text('文章の学習記録: ${backup.sentenceRecordCount} 問'),
            const SizedBox(height: 12),
            const Text(
              '現在の学習データは上書きされます（直前のデータは端末内に自動退避されます）。復元しますか？',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: const Key('confirmRestoreButton'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('復元を実行'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _verifyAndRestore(String raw) async {
    if (_busy) {
      return;
    }
    setState(() => _errorText = null);
    final parsed = widget.progressService.validateBackup(raw);
    if (!parsed.isValid) {
      setState(() => _errorText = _validationErrorMessage(parsed.error!));
      return;
    }
    final confirmed = await _confirmRestore(parsed.backup!);
    if (!confirmed || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    final status = await widget.progressService.importBackup(parsed.backup!);
    if (!mounted) {
      return;
    }
    switch (status) {
      case ImportStatus.saved:
        Navigator.of(context).pop(true);
      case ImportStatus.invalidFormat:
        setState(() {
          _busy = false;
          _errorText = 'データの形式が正しくありません';
        });
      case ImportStatus.saveFailed:
        setState(() {
          _busy = false;
          _errorText = '復元データを保存できませんでした';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final fileService = BackupFileScope.maybeOf(context);
    final fileSupported = fileService?.isSupported ?? false;
    return AlertDialog(
      title: const Text('バックアップ / 復元'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '現在の学習データ（JSON）をファイル保存・コピーして控えたり、保存したデータから復元できます。',
              ),
              const SizedBox(height: 12),
              if (fileSupported) ...[
                FilledButton.tonalIcon(
                  key: const Key('exportBackupFileButton'),
                  onPressed: _busy ? null : () => _saveJsonFile(fileService!),
                  icon: const Icon(Icons.download),
                  label: const Text('JSONファイルとして保存'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('importBackupFileButton'),
                  onPressed: _busy ? null : () => _pickJsonFile(fileService!),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('JSONファイルから読み込む'),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton.icon(
                key: const Key('exportBackupButton'),
                onPressed: _busy ? null : _copyExport,
                icon: const Icon(Icons.copy),
                label: const Text('学習データをコピー'),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  const Text('テキストから復元'),
                  const Spacer(),
                  TextButton.icon(
                    key: const Key('pasteBackupButton'),
                    onPressed: _busy ? null : _pasteFromClipboard,
                    icon: const Icon(Icons.paste, size: 18),
                    label: const Text('貼り付け'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                key: const Key('importBackupInput'),
                controller: _controller,
                maxLines: 5,
                enabled: !_busy,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'コピーした学習データ（JSON）を貼り付け',
                ),
              ),
              if (_errorText != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _errorText!,
                    key: const Key('importErrorText'),
                    style: TextStyle(color: Colors.red.shade700, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('閉じる'),
        ),
        FilledButton(
          key: const Key('importBackupButton'),
          onPressed: _busy ? null : () => _verifyAndRestore(_controller.text),
          child: const Text('復元'),
        ),
      ],
    );
  }
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.updateService,
    this.initialCheck,
    this.autoStartDownload = false,
    this.onResultChanged,
  });

  final AppUpdateService updateService;
  final UpdateCheckResult? initialCheck;
  final bool autoStartDownload;
  final ValueChanged<UpdateCheckResult?>? onResultChanged;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  final TextEditingController _repoController = TextEditingController();
  AppVersion? _currentVersion;
  UpdateCheckResult? _checkResult;
  bool _checking = false;
  bool _downloading = false;
  double? _downloadProgress;
  int _receivedBytes = 0;
  int? _totalBytes;
  String? _downloadedApkPath;
  bool _needsInstallPermission = false;
  String? _statusMessage;
  String? _errorText;

  bool get _busy => _checking || _downloading;

  @override
  void initState() {
    super.initState();
    _checkResult = widget.initialCheck;
    _init();
  }

  @override
  void dispose() {
    _repoController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final current = await widget.updateService.getCurrentVersion();
    final repo = await widget.updateService.loadRepository();
    if (!mounted) {
      return;
    }

    var effectiveCheck = _checkResult;
    var staleNotified = false;
    if (effectiveCheck?.status == UpdateCheckStatus.updateAvailable &&
        effectiveCheck?.latestRelease != null &&
        !AppUpdateService.isUpdateAvailable(
          current: current,
          latest: effectiveCheck!.latestRelease!.version,
        )) {
      effectiveCheck = UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        currentVersion: current,
        latestRelease: effectiveCheck.latestRelease,
      );
      staleNotified = true;
    }

    setState(() {
      _currentVersion = current;
      _repoController.text = repo;
      _checkResult = effectiveCheck;
    });
    if (staleNotified) {
      widget.onResultChanged?.call(effectiveCheck);
    }

    if (widget.autoStartDownload &&
        effectiveCheck?.status == UpdateCheckStatus.updateAvailable &&
        effectiveCheck?.latestRelease != null) {
      await _downloadAndInstall(effectiveCheck!.latestRelease!);
      return;
    }
    if (!widget.autoStartDownload && repo.trim().isNotEmpty) {
      await _checkForUpdate(repoOverride: repo);
    }
  }

  Future<void> _saveAndCheck() async {
    if (_busy) {
      return;
    }
    final raw = _repoController.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = '配信元の GitHub リポジトリを入力してください');
      return;
    }
    final normalized = AppUpdateService.normalizeRepository(raw);
    if (normalized == null) {
      setState(() {
        _errorText = '「ユーザー名/リポジトリ名」または GitHub URL で入力してください';
      });
      return;
    }
    final saved = await widget.updateService.saveRepository(normalized);
    if (!mounted) {
      return;
    }
    if (!saved) {
      setState(() => _errorText = 'リポジトリ設定を保存できませんでした');
      return;
    }
    _repoController.text = normalized;
    await _checkForUpdate(repoOverride: normalized);
  }

  Future<void> _checkForUpdate({String? repoOverride}) async {
    if (_busy) {
      return;
    }
    var targetRepo = repoOverride ?? _repoController.text.trim();
    if (targetRepo.isEmpty) {
      setState(() => _errorText = '先に配信元の GitHub リポジトリを設定してください');
      return;
    }
    final normalized = AppUpdateService.normalizeRepository(targetRepo);
    if (normalized == null) {
      setState(() {
        _errorText = '「ユーザー名/リポジトリ名」または GitHub URL で入力してください';
      });
      return;
    }
    if (repoOverride == null) {
      await widget.updateService.saveRepository(normalized);
      if (!mounted) {
        return;
      }
      _repoController.text = normalized;
    }
    targetRepo = normalized;

    setState(() {
      _checking = true;
      _errorText = null;
      _statusMessage = null;
      _needsInstallPermission = false;
    });

    final result = await widget.updateService.checkForUpdate(
      repositoryOverride: targetRepo,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      _currentVersion = result.currentVersion;
      _checkResult = result;
      _errorText = (result.status == UpdateCheckStatus.upToDate ||
              result.status == UpdateCheckStatus.updateAvailable)
          ? null
          : (result.errorMessage ?? '更新情報を確認できませんでした');
    });
    widget.onResultChanged?.call(result);
  }

  Future<void> _downloadAndInstall(AppReleaseInfo release) async {
    if (_busy) {
      return;
    }
    setState(() {
      _downloading = true;
      _downloadProgress = null;
      _receivedBytes = 0;
      _totalBytes = release.apkSizeBytes;
      _errorText = null;
      _statusMessage = null;
      _needsInstallPermission = false;
    });

    final path = await widget.updateService.downloadApk(
      release,
      onProgress: (received, total) {
        if (!mounted) {
          return;
        }
        setState(() {
          _receivedBytes = received;
          _totalBytes = total ?? release.apkSizeBytes;
          if (_totalBytes != null && _totalBytes! > 0) {
            _downloadProgress = (received / _totalBytes!).clamp(0.0, 1.0);
          }
        });
      },
    );
    if (!mounted) {
      return;
    }
    if (path == null) {
      setState(() {
        _downloading = false;
        _errorText = 'APK のダウンロードに失敗しました。通信状況を確認してください。';
      });
      return;
    }
    setState(() {
      _downloading = false;
      _downloadedApkPath = path;
    });
    await _installDownloadedApk(path);
  }

  Future<void> _installDownloadedApk(String path) async {
    final outcome = await widget.updateService.installApk(path);
    if (!mounted) {
      return;
    }
    switch (outcome) {
      case ApkInstallOutcome.launched:
        setState(() {
          _needsInstallPermission = false;
          _errorText = null;
          _statusMessage = 'インストール画面を開きました。画面の案内に従って「更新」を実行してください。';
        });
      case ApkInstallOutcome.permissionRequired:
        setState(() {
          _needsInstallPermission = true;
          _errorText = null;
          _statusMessage =
              'Android の設定で「この提供元からのアプリを許可」を ON にしたあと、「インストールを実行」を押してください。';
        });
      case ApkInstallOutcome.failed:
        setState(() {
          _needsInstallPermission = false;
          _errorText = 'インストーラーを起動できませんでした。';
        });
    }
  }

  String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final release = _checkResult?.latestRelease;
    final currentLabel = _currentVersion?.displayLabel ?? '読み込み中...';

    return AlertDialog(
      key: const Key('appUpdateDialog'),
      title: const Text('アプリのアップデート'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('現在のバージョン：$currentLabel', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              TextField(
                key: const Key('updateRepoInput'),
                controller: _repoController,
                enabled: !_busy,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '配信元 GitHub リポジトリ',
                  hintText: '例：user/language-quest または GitHub URL',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    key: const Key('saveAndCheckUpdateButton'),
                    onPressed: _busy ? null : _saveAndCheck,
                    icon: const Icon(Icons.save, size: 18),
                    label: const Text('保存して確認'),
                  ),
                  TextButton.icon(
                    key: const Key('checkUpdateNowButton'),
                    onPressed: _busy ? null : () => _checkForUpdate(),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('再確認'),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (_checking)
                const Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Text('更新を確認しています...'),
                  ],
                ),
              if (_downloading) ...[
                Text(
                  _totalBytes != null && _totalBytes! > 0
                      ? 'ダウンロード中... ${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes!)}'
                      : 'ダウンロード中...',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _downloadProgress),
              ],
              if (!_checking &&
                  !_downloading &&
                  _checkResult?.status == UpdateCheckStatus.upToDate)
                Text(
                  '最新バージョンです（$currentLabel）',
                  key: const Key('updateUpToDateText'),
                  style: TextStyle(
                    color: Colors.green.shade700,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              if (!_checking &&
                  !_downloading &&
                  _checkResult?.status == UpdateCheckStatus.updateAvailable &&
                  release != null) ...[
                Text(
                  '新バージョン ${release.version.displayLabel} が利用可能です',
                  key: const Key('updateAvailableVersionText'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
                if (release.apkSizeBytes != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'ファイル：${release.apkFileName}（${_formatMb(release.apkSizeBytes!)}）',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (release.releaseNotes.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      release.releaseNotes,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 12),
                if (!_needsInstallPermission)
                  FilledButton.icon(
                    key: const Key('downloadAndInstallButton'),
                    onPressed: () => _downloadAndInstall(release),
                    icon: const Icon(Icons.download),
                    label: const Text('ダウンロードして更新'),
                  ),
              ],
              if (_needsInstallPermission) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('openInstallPermissionButton'),
                  onPressed: () =>
                      widget.updateService.openInstallPermissionSettings(),
                  icon: const Icon(Icons.settings),
                  label: const Text('許可設定を開く'),
                ),
                if (_downloadedApkPath != null) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('retryInstallButton'),
                    onPressed: () => _installDownloadedApk(_downloadedApkPath!),
                    icon: const Icon(Icons.install_mobile),
                    label: const Text('インストールを実行'),
                  ),
                ],
              ],
              if (_statusMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _statusMessage!,
                    key: const Key('updateStatusText'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (_errorText != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _errorText!,
                    key: const Key('updateErrorText'),
                    style: TextStyle(color: Colors.red.shade700, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
