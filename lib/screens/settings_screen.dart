import 'package:flutter/material.dart';

import '../data/reminder_settings_store.dart';
import '../logic/progress_service.dart';
import '../models/reminder_settings.dart';
import '../reminder/reminder_bridge.dart';
import '../reminder/reminder_models.dart';
import '../sync/sync_coordinator.dart';
import '../sync/sync_models.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/sync_status_widgets.dart';

/// 一時停止期間を選択する共通ボトムシート（設定・クイック復習・通知アクションから共用）。
Future<bool> showPauseDurationSheet(
  BuildContext context, {
  required ReminderSettingsService settingsService,
  required DateTime now,
}) async {
  final picked = await showModalBottomSheet<PauseDuration>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '通知・自動ポップアップを一時停止',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              '停止中も復習期限は通常どおり進み、アプリ内やウィジェットからいつでも復習できます。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            for (final duration in PauseDuration.values)
              ListTile(
                key: Key('pauseOption_${duration.name}'),
                leading: const Icon(Icons.pause_circle_outline),
                title: Text(duration.label),
                onTap: () => Navigator.of(context).pop(duration),
              ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) {
    return false;
  }
  return settingsService.pauseFor(picked, now);
}

/// ウィジェットをホーム画面に追加する手順ダイアログ（OS非対応時や案内用）。
Future<void> showWidgetSetupGuideDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('widgetSetupGuideDialog'),
      title: const Text('ウィジェットの追加方法'),
      content: const SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Android のホーム画面から以下の手順で追加できます：'),
            SizedBox(height: 12),
            Text('1. ホーム画面の空いている場所を長押しします。'),
            SizedBox(height: 6),
            Text('2.「ウィジェット」をタップします。'),
            SizedBox(height: 6),
            Text('3.「Language Quest」を探してホーム画面へ配置します（推奨サイズ：4×1）。'),
            SizedBox(height: 12),
            Text(
              '復習待ちの語数を確認し、タップだけで直接クイック復習を開けます。',
              style: TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

/// 学習スタイル（コース）・復習通知・おやすみ時間・ウィジェットの設定画面。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.reminderSettingsService,
    required this.progressService,
    this.bridge,
  });

  final ReminderSettingsService reminderSettingsService;
  final ProgressService progressService;
  final ReminderBridge? bridge;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  ReminderBridge? _resolvedBridge;
  ReminderPermissionStatus _permissionStatus =
      ReminderPermissionStatus.unsupported;
  bool _loadingPermissions = false;

  ReminderBridge? get _bridge =>
      widget.bridge ?? ReminderScope.maybeOf(context)?.bridge ?? _resolvedBridge;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolvedBridge ??= widget.bridge ?? ReminderScope.maybeOf(context)?.bridge;
    _refreshPermissions();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refreshPermissions() async {
    final bridge = _bridge;
    if (bridge == null || !bridge.isSupported || _loadingPermissions) {
      return;
    }
    _loadingPermissions = true;
    try {
      final status = await bridge.getPermissionStatus();
      if (mounted) {
        setState(() => _permissionStatus = status);
      }
    } finally {
      _loadingPermissions = false;
    }
  }

  Future<void> _selectCourse(LearningCourse course) async {
    final settingsService = widget.reminderSettingsService;
    final bridge = _bridge;

    if (course == LearningCourse.relaxed) {
      await settingsService.setCourse(course);
      return;
    }

    if (bridge != null && bridge.isSupported) {
      await _refreshPermissions();
      if (!mounted) {
        return;
      }
      if (!_permissionStatus.notificationsGranted) {
        final allowPrompt = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: const Key('notificationPermissionExplainDialog'),
            title: const Text('復習通知の許可について'),
            content: Text(
              '${course.displayName}では、復習周期が15分以上の単語が期限に達したときにお知らせします。\n'
              '通知を許可しない場合でも、アプリ内やウィジェットからの学習・復習は通常どおり利用できます。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('今は許可しない'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('許可を進める'),
              ),
            ],
          ),
        );
        if (allowPrompt == true) {
          await bridge.requestNotificationPermission();
        }
      }

      if (course == LearningCourse.effort && mounted) {
        await _refreshPermissions();
        if (mounted && !_permissionStatus.overlayGranted) {
          final openOverlay = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              key: const Key('overlayPermissionExplainDialog'),
              title: const Text('自動ポップアップ表示の許可について'),
              content: const Text(
                '努力コースでは、画面点灯・ロック解除中などの条件を満たすときに'
                'クイック復習を自動表示します。\n\n'
                'Android の設定画面で「他のアプリの上に重ねて表示」を許可してください。'
                '許可しない場合でも、通常の復習通知に自動で切り替わるため復習機能は利用できます。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('通常通知で使う'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('設定を開く'),
                ),
              ],
            ),
          );
          if (openOverlay == true) {
            await bridge.openOverlayPermissionSettings();
          }
        }
      }
      await _refreshPermissions();
    }

    await settingsService.setCourse(course);
  }

  Future<void> _pickQuietTime({required bool isStart}) async {
    final qh = widget.reminderSettingsService.quietHours;
    final minutes = isStart ? qh.normalizedStart : qh.normalizedEnd;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    );
    if (picked == null) {
      return;
    }
    final nextMinutes = picked.hour * 60 + picked.minute;
    await widget.reminderSettingsService.setQuietHours(
      isStart
          ? qh.copyWith(startMinutes: nextMinutes)
          : qh.copyWith(endMinutes: nextMinutes),
    );
  }

  Future<void> _addWidget() async {
    final bridge = _bridge;
    if (bridge != null &&
        bridge.isSupported &&
        _permissionStatus.canPinWidget) {
      final requested = await bridge.requestPinWidget();
      if (requested && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ウィジェット追加の確認画面を開きました')),
        );
        return;
      }
    }
    if (mounted) {
      await showWidgetSetupGuideDialog(context);
    }
  }

  String _notificationStatusSummary(ReminderSettings settings, DateTime now) {
    if (!settings.course.notificationsEnabled) {
      return 'のんびりコースのため通知・自動ポップアップは無効です';
    }
    if (settings.pausedIndefinitely) {
      return '一時停止中（手動で再開するまで）';
    }
    if (settings.isPausedAt(now)) {
      final until = settings.pauseUntil!.toLocal();
      final hh = until.hour.toString().padLeft(2, '0');
      final mm = until.minute.toString().padLeft(2, '0');
      return '一時停止中（$hh:$mm まで）';
    }
    if (settings.quietHours.contains(now.toLocal())) {
      return 'おやすみ時間中（${settings.quietHours.rangeLabel}）';
    }
    if ((_bridge?.isSupported ?? false) &&
        !_permissionStatus.notificationsGranted) {
      return '有効（Android の通知権限が未許可です）';
    }
    if (settings.course == LearningCourse.effort &&
        (_bridge?.isSupported ?? false) &&
        !_permissionStatus.overlayGranted) {
      return '有効（ポップアップ権限未許可のため通常通知で動作）';
    }
    return settings.course == LearningCourse.effort
        ? '有効（通知＋条件一致時の自動ポップアップ）'
        : '有効（復習通知でお知らせ）';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAndroidSupported = _bridge?.isSupported ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('学習スタイルと通知設定')),
      body: ListenableBuilder(
        listenable: widget.reminderSettingsService,
        builder: (context, _) {
          final settings = widget.reminderSettingsService.settings;
          final now = widget.progressService.now();
          final isPaused = settings.isPausedAt(now);

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              if (!isAndroidSupported)
                Card(
                  key: const Key('platformNoticeCard'),
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: const ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('通知・ウィジェット・自動ポップアップは Android 専用です'),
                    subtitle: Text(
                      '現在の環境ではブラウザ／デスクトップ上のアプリ内学習・定着モードをご利用いただけます。',
                    ),
                  ),
                ),
              Text(
                '学習スタイル',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (final course in LearningCourse.values) ...[
                _CourseCard(
                  key: Key('courseCard_${course.id}'),
                  course: course,
                  selected: settings.course == course,
                  recommended:
                      !settings.courseSelected && course == LearningCourse.standard,
                  onTap: () => _selectCourse(course),
                ),
                const SizedBox(height: 8),
              ],
              Card(
                color: theme.colorScheme.secondaryContainer.withValues(
                  alpha: 0.45,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.schedule, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '短い復習周期はアプリ内での連続学習に使用されます。'
                          '通知や自動ポップアップは15分以上の復習周期（段階6以上）を対象とします。',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '復習通知・表示制御',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      key: const Key('notificationStatusTile'),
                      leading: Icon(
                        settings.course.notificationsEnabled
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_off_outlined,
                      ),
                      title: const Text('現在の通知状態'),
                      subtitle: Text(_notificationStatusSummary(settings, now)),
                    ),
                    if (isAndroidSupported) ...[
                      const Divider(height: 1),
                      ListTile(
                        key: const Key('notificationPermissionTile'),
                        leading: Icon(
                          _permissionStatus.notificationsGranted
                              ? Icons.check_circle_outline
                              : Icons.warning_amber_outlined,
                          color: _permissionStatus.notificationsGranted
                              ? Colors.green.shade700
                              : theme.colorScheme.error,
                        ),
                        title: const Text('通知権限'),
                        subtitle: Text(
                          _permissionStatus.notificationsGranted
                              ? '許可されています'
                              : '未許可（タップして設定・許可を開く）',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final ok =
                              await _bridge?.requestNotificationPermission() ??
                                  false;
                          if (!ok) {
                            await _bridge?.openNotificationSettings();
                          }
                          await _refreshPermissions();
                        },
                      ),
                      const Divider(height: 1),
                      ListTile(
                        key: const Key('overlayPermissionTile'),
                        leading: Icon(
                          _permissionStatus.overlayGranted
                              ? Icons.layers_outlined
                              : Icons.layers_clear_outlined,
                          color: _permissionStatus.overlayGranted
                              ? Colors.green.shade700
                              : null,
                        ),
                        title: const Text('自動ポップアップ表示権限（努力コース）'),
                        subtitle: Text(
                          _permissionStatus.overlayGranted
                              ? '許可されています'
                              : '未許可（努力コースで未許可の場合は通常通知で案内します）',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await _bridge?.openOverlayPermissionSettings();
                          await _refreshPermissions();
                        },
                      ),
                    ],
                    if (settings.course.notificationsEnabled) ...[
                      const Divider(height: 1),
                      if (isPaused)
                        ListTile(
                          key: const Key('resumePauseTile'),
                          leading: const Icon(Icons.play_arrow_outlined),
                          title: const Text('一時停止を解除する'),
                          subtitle: const Text('復習通知・自動ポップアップを再開します'),
                          onTap: () =>
                              widget.reminderSettingsService.resumePause(),
                        )
                      else
                        ListTile(
                          key: const Key('pauseNotificationsTile'),
                          leading: const Icon(Icons.pause_circle_outline),
                          title: const Text('通知・ポップアップを一時停止'),
                          subtitle: const Text('30分 / 1時間 / 3時間 / 今日いっぱい / 手動再開'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => showPauseDurationSheet(
                            context,
                            settingsService: widget.reminderSettingsService,
                            now: widget.progressService.now(),
                          ),
                        ),
                      const Divider(height: 1),
                      SwitchListTile(
                        key: const Key('quietHoursSwitch'),
                        secondary: const Icon(Icons.bedtime_outlined),
                        title: const Text('おやすみ時間'),
                        subtitle: Text(
                          settings.quietHours.enabled
                              ? '${settings.quietHours.rangeLabel} は通知・自動表示を停止'
                              : '指定した時間帯の通知・自動表示を停止（例: 23:00〜翌08:00）',
                        ),
                        value: settings.quietHours.enabled,
                        onChanged: (enabled) =>
                            widget.reminderSettingsService.setQuietHours(
                          settings.quietHours.copyWith(enabled: enabled),
                        ),
                      ),
                      if (settings.quietHours.enabled)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const Key('quietStartButton'),
                                  onPressed: () =>
                                      _pickQuietTime(isStart: true),
                                  icon: const Icon(Icons.nights_stay_outlined),
                                  label: SingleLineButtonText(
                                    '開始 ${QuietHours.formatMinutes(settings.quietHours.normalizedStart)}',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const Key('quietEndButton'),
                                  onPressed: () =>
                                      _pickQuietTime(isStart: false),
                                  icon: const Icon(Icons.wb_sunny_outlined),
                                  label: SingleLineButtonText(
                                    '終了 ${QuietHours.formatMinutes(settings.quietHours.normalizedEnd)}',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'ホーム画面ウィジェット',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'もっと気軽に復習しませんか？',
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'ウィジェットをホーム画面に追加しておくと、毎回アプリを開く手間なく、気軽に復習できます。\n'
                        '通勤中や休憩時間など、ちょっとした隙間時間を活用しましょう。',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            key: const Key('addWidgetButton'),
                            onPressed: _addWidget,
                            icon: const Icon(Icons.widgets_outlined),
                            label: const SingleLineButtonText('ウィジェットを追加する'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('widgetGuideButton'),
                            onPressed: () =>
                                showWidgetSetupGuideDialog(context),
                            icon: const Icon(Icons.help_outline),
                            label: const SingleLineButtonText('設定方法を見る'),
                          ),
                        ],
                      ),
                      if (isAndroidSupported) ...[
                        const Divider(height: 24),
                        ListTile(
                          key: const Key('exactAlarmPermissionTile'),
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            _permissionStatus.exactAlarmAllowed
                                ? Icons.alarm_on_outlined
                                : Icons.alarm_off_outlined,
                            color: _permissionStatus.exactAlarmAllowed
                                ? Colors.green.shade700
                                : theme.colorScheme.error,
                          ),
                          title: const Text('正確な時刻での自動更新'),
                          subtitle: Text(
                            _permissionStatus.exactAlarmAllowed
                                ? '許可されています（復習期限ちょうどに語数を更新）'
                                : '未許可（タップして「アラームとリマインダー」を許可すると遅延なく更新）',
                          ),
                          trailing: _permissionStatus.exactAlarmAllowed
                              ? null
                              : const Icon(Icons.chevron_right),
                          onTap: _permissionStatus.exactAlarmAllowed
                              ? null
                              : () async {
                                  await _bridge?.openExactAlarmSettings();
                                  await _refreshPermissions();
                                },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              _buildAccountSyncSection(context, theme),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAccountSyncSection(BuildContext context, ThemeData theme) {
    final coordinator = SyncScope.maybeOf(context);
    if (coordinator == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ListenableBuilder(
        listenable: coordinator,
        builder: (ctx, _) {
          final user = coordinator.currentUser;
          final isConfigured = coordinator.isConfigured;
          final diag = coordinator.diagnostics;
          final pendingMerge = coordinator.pendingInitialMerge;
          return Card(
            key: const Key('accountSyncCard'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'アカウント・データ同期',
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  if (user == null) ...[
                    const Text('現在の保存方式：端末内保存'),
                    const SizedBox(height: 4),
                    Text(
                      isConfigured
                          ? 'PC・スマホ間で学習データを同期できます。ログインなしでも引き続き学習できます。'
                          : 'Firebase 設定未完了（ローカルモードで動作中）。'
                              '端末内保存で全学習機能を利用できます。設定手順は docs/firebase_sync_setup.md を参照してください。',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('googleSignInButton'),
                      onPressed: () async {
                        final res = await coordinator.signInWithGoogle();
                        if (!ctx.mounted) return;
                        if (res.isSuccess &&
                            coordinator.pendingInitialMerge != null) {
                          await showInitialSyncMergeDialog(
                            ctx,
                            coordinator: coordinator,
                            pending: coordinator.pendingInitialMerge!,
                          );
                        } else if (res.messageJa != null) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(res.messageJa!)),
                          );
                        }
                      },
                      icon: const Icon(Icons.login),
                      label: SingleLineButtonText(
                        isConfigured ? 'Googleでログイン' : 'Googleでログイン（要Firebase設定）',
                      ),
                    ),
                  ] else ...[
                    Text(
                      'アカウント：${user.displayLabel}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (user.email != null)
                      Text(user.email!, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Text(
                      '同期状態：${coordinator.status.labelJa}｜'
                      '最終同期：${formatSyncDateTime(coordinator.lastSyncAt)}｜'
                      '未同期：${coordinator.pendingOperationCount}件',
                      style: theme.textTheme.bodySmall,
                    ),
                    SwitchListTile(
                      key: const Key('autoSyncSwitch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('自動同期'),
                      subtitle: const Text('OFFにしても端末内の学習データは削除されません'),
                      value: coordinator.autoSyncEnabled,
                      onChanged: (v) => coordinator.setAutoSyncEnabled(v),
                    ),
                    if (pendingMerge != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: FilledButton(
                          onPressed: () => showInitialSyncMergeDialog(
                            ctx,
                            coordinator: coordinator,
                            pending: pendingMerge,
                          ),
                          child: const SingleLineButtonText('初回データ統合を確認'),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonal(
                            key: const Key('settingsSyncNowButton'),
                            onPressed: coordinator.status == SyncStatus.syncing
                                ? null
                                : () => coordinator.syncNow(),
                            child: const SingleLineButtonText('今すぐ同期'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            key: const Key('googleSignOutButton'),
                            onPressed: () => coordinator.signOut(),
                            child: const SingleLineButtonText('ログアウト'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'クラウド診断（推定）：同期${diag.syncCount}回・読${diag.estimatedReads}／書${diag.estimatedWrites}',
                      style: theme.textTheme.labelSmall,
                    ),
                    if (coordinator.pendingConflictCount > 0 ||
                        coordinator.shelvedLearnSessions.isNotEmpty)
                      TextButton(
                        onPressed: () => showSyncConflictResolutionSheet(
                          ctx,
                          coordinator: coordinator,
                        ),
                        child: SingleLineButtonText(
                          'クラウドデータ管理・競合解決（${coordinator.pendingConflictCount}件）',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    super.key,
    required this.course,
    required this.selected,
    required this.recommended,
    required this.onTap,
  });

  final LearningCourse course;
  final bool selected;
  final bool recommended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: selected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.6)
          : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? theme.colorScheme.primary : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          course.displayName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (recommended)
                          const Chip(
                            label: Text('初回おすすめ'),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      course.tagline,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(course.description, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
