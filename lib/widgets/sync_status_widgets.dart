import 'package:flutter/material.dart';

import '../sync/sync_coordinator.dart';
import '../sync/sync_models.dart';
import 'compact_buttons.dart';

String formatSyncDateTime(DateTime? dt) {
  if (dt == null) return '未同期';
  final local = dt.toLocal();
  String p2(int n) => n.toString().padLeft(2, '0');
  return '${local.month}/${local.day} ${p2(local.hour)}:${p2(local.minute)}';
}

/// ホーム画面ヘッダー左に配置するコンパクトな同期状態アイコン。
class SyncStatusButton extends StatelessWidget {
  const SyncStatusButton({
    super.key,
    required this.coordinator,
    this.onOpenSettings,
  });

  final SyncCoordinator coordinator;
  final VoidCallback? onOpenSettings;

  IconData _iconFor(SyncStatus status) {
    return switch (status) {
      SyncStatus.notConfigured => Icons.cloud_off_outlined,
      SyncStatus.notSignedIn => Icons.cloud_outlined,
      SyncStatus.synced => Icons.cloud_done_outlined,
      SyncStatus.syncing => Icons.cloud_sync_outlined,
      SyncStatus.pendingUpload => Icons.cloud_upload_outlined,
      SyncStatus.offline => Icons.cloud_off_outlined,
      SyncStatus.error => Icons.error_outline,
      SyncStatus.quotaExceeded => Icons.pause_circle_outline,
      SyncStatus.incompatibleVersion => Icons.warning_amber_outlined,
    };
  }

  Color _colorFor(BuildContext context, SyncStatus status) {
    final scheme = Theme.of(context).colorScheme;
    return switch (status) {
      SyncStatus.notConfigured => scheme.outline,
      SyncStatus.notSignedIn => scheme.onSurfaceVariant,
      SyncStatus.synced => Colors.green.shade700,
      SyncStatus.syncing => scheme.primary,
      SyncStatus.pendingUpload => Colors.orange.shade800,
      SyncStatus.offline => scheme.outline,
      SyncStatus.error => scheme.error,
      SyncStatus.quotaExceeded => Colors.orange.shade800,
      SyncStatus.incompatibleVersion => scheme.error,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final status = coordinator.status;
        final pending = coordinator.pendingOperationCount;
        final conflicts = coordinator.pendingConflictCount;
        final hasBadge = pending > 0 || conflicts > 0;
        return IconButton(
          key: const Key('syncStatusButton'),
          tooltip: 'クラウド同期：${status.labelJa}',
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(_iconFor(status), color: _colorFor(context, status)),
              if (hasBadge)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: conflicts > 0
                          ? Theme.of(context).colorScheme.error
                          : Colors.orange.shade700,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          onPressed: () => showSyncStatusSheet(
            context,
            coordinator: coordinator,
            onOpenSettings: onOpenSettings,
          ),
        );
      },
    );
  }
}

/// 同期状態の詳細ボトムシート。
Future<void> showSyncStatusSheet(
  BuildContext context, {
  required SyncCoordinator coordinator,
  VoidCallback? onOpenSettings,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListenableBuilder(
        listenable: coordinator,
        builder: (ctx, _) {
          final theme = Theme.of(ctx);
          final status = coordinator.status;
          final diag = coordinator.diagnostics;
          final pendingMerge = coordinator.pendingInitialMerge;
          return SingleChildScrollView(
            key: const Key('syncStatusSheet'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'クラウド同期',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                _DetailRow(label: '状態', value: status.labelJa),
                _DetailRow(
                  label: 'アカウント',
                  value: coordinator.currentUser?.displayLabel ?? '未ログイン（端末内保存）',
                ),
                _DetailRow(
                  label: '最終同期',
                  value: formatSyncDateTime(coordinator.lastSyncAt),
                ),
                _DetailRow(
                  label: '未送信操作',
                  value: '${coordinator.pendingOperationCount}件',
                ),
                _DetailRow(
                  label: '未解決競合',
                  value: '${coordinator.pendingConflictCount}件',
                ),
                if (coordinator.lastErrorMessage != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    coordinator.lastErrorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                if (status == SyncStatus.notConfigured) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Firebase が未設定のためローカルモードで動作しています。'
                    '既存の学習・復習・分析はすべて端末内で利用できます。'
                    '設定手順は docs/firebase_sync_setup.md を参照してください。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 10),
                if (pendingMerge != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton(
                      key: const Key('openInitialMergeButton'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        showInitialSyncMergeDialog(
                          context,
                          coordinator: coordinator,
                          pending: pendingMerge,
                        );
                      },
                      child: const SingleLineButtonText('初回データ統合を確認'),
                    ),
                  ),
                if (coordinator.pendingConflictCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      key: const Key('openConflictSheetButton'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        showSyncConflictResolutionSheet(
                          context,
                          coordinator: coordinator,
                        );
                      },
                      child: SingleLineButtonText(
                        '競合を解決（${coordinator.pendingConflictCount}件）',
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonal(
                        key: const Key('syncSheetNowButton'),
                        onPressed: coordinator.isConfigured &&
                                coordinator.isSignedIn &&
                                status != SyncStatus.syncing
                            ? () => coordinator.syncNow()
                            : null,
                        child: const SingleLineButtonText('今すぐ同期'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('syncSheetSettingsButton'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onOpenSettings?.call();
                        },
                        child: const SingleLineButtonText('同期設定'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '診断情報（アプリ内推定値）',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  children: [
                    _DetailRow(label: '同期回数', value: '${diag.syncCount}回'),
                    _DetailRow(
                      label: '推定読み込み数',
                      value: '${diag.estimatedReads} doc',
                    ),
                    _DetailRow(
                      label: '推定書き込み数',
                      value: '${diag.estimatedWrites} doc',
                    ),
                    _DetailRow(
                      label: '推定データ量',
                      value:
                          '${(diag.estimatedBytesTransferred / 1024).toStringAsFixed(1)} KB',
                    ),
                    _DetailRow(
                      label: '同期エラー回数',
                      value: '${diag.errorCount}回',
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '※アプリ内での推定値です。正確な無料枠残量は Firebase コンソールでご確認ください。',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// 初回ログイン・アカウント切替時の既存データ比較・統合ダイアログ。
Future<void> showInitialSyncMergeDialog(
  BuildContext context, {
  required SyncCoordinator coordinator,
  required PendingInitialMerge pending,
}) async {
  final summary = pending.mergeResult.summary;
  final choice = await showDialog<InitialMergeChoice>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      key: const Key('initialSyncMergeDialog'),
      title: const Text('既存データの統合方法'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '統合前に端末内・クラウド双方のバックアップを自動退避します。',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            _CompareCard(
              title: '端末内データ',
              words: summary.localLearnedWords,
              forms: summary.localLearnedForms,
              lastAt: summary.localLastAnsweredAt,
              level: summary.localUnlockedLevel,
              hasSession: summary.localHasActiveSession,
            ),
            const SizedBox(height: 8),
            _CompareCard(
              title: 'クラウドデータ',
              words: summary.remoteLearnedWords,
              forms: summary.remoteLearnedForms,
              lastAt: summary.remoteLastAnsweredAt,
              level: summary.remoteUnlockedLevel,
              hasSession: summary.remoteHasActiveSession,
            ),
            if (summary.conflictCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                '※自動統合できない競合が${summary.conflictCount}件あります（安全に統合を選んだ場合は保留して後から確認できます）。',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.error,
                ),
              ),
            ],
            if (summary.hasDifferentSessions) ...[
              const SizedBox(height: 4),
              const Text(
                '※異なる学習途中セッションは両方退避され、継続対象を選べます。',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              key: const Key('mergeChoiceSafe'),
              onPressed: () =>
                  Navigator.of(ctx).pop(InitialMergeChoice.safeMerge),
              child: const SingleLineButtonText('安全に統合する（推奨）'),
            ),
            const SizedBox(height: 6),
            OutlinedButton(
              key: const Key('mergeChoiceLocal'),
              onPressed: () =>
                  Navigator.of(ctx).pop(InitialMergeChoice.useLocal),
              child: const SingleLineButtonText('端末内データを使用する'),
            ),
            const SizedBox(height: 6),
            OutlinedButton(
              key: const Key('mergeChoiceRemote'),
              onPressed: () =>
                  Navigator.of(ctx).pop(InitialMergeChoice.useRemote),
              child: const SingleLineButtonText('クラウドデータを使用する'),
            ),
            const SizedBox(height: 4),
            TextButton(
              key: const Key('mergeChoiceCancel'),
              onPressed: () => Navigator.of(ctx).pop(InitialMergeChoice.cancel),
              child: const SingleLineButtonText('キャンセル'),
            ),
          ],
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return;

  // 上書きを伴う選択時は確認ダイアログを表示する
  if (choice == InitialMergeChoice.useLocal ||
      choice == InitialMergeChoice.useRemote) {
    final label =
        choice == InitialMergeChoice.useLocal ? '端末内データでクラウドを上書き' : 'クラウドデータで端末内を上書き';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('overwriteConfirmDialog'),
        title: const Text('上書きの確認'),
        content: Text('$labelします。よろしいですか？\n（直前の状態は自動バックアップされます）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const SingleLineButtonText('戻る'),
          ),
          FilledButton(
            key: const Key('overwriteConfirmYes'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const SingleLineButtonText('実行する'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
  }

  await coordinator.applyInitialMergeChoice(choice);
}

/// 保留された競合・退避セッションを解決するシート。
Future<void> showSyncConflictResolutionSheet(
  BuildContext context, {
  required SyncCoordinator coordinator,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListenableBuilder(
        listenable: coordinator,
        builder: (ctx, _) {
          final conflicts = coordinator.pendingConflicts;
          final shelved = coordinator.shelvedLearnSessions;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.78,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                Text(
                  '未解決の同期競合（${conflicts.length}件）',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (conflicts.isEmpty && shelved.isEmpty)
                  const Text('未解決の競合はありません。'),
                for (final c in conflicts)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.entityId,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(c.reasonJa, style: const TextStyle(fontSize: 12)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => coordinator.resolveConflict(
                                    c.conflictId,
                                    useLocal: true,
                                  ),
                                  child: const SingleLineButtonText('端末内を採用'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => coordinator.resolveConflict(
                                    c.conflictId,
                                    useLocal: false,
                                  ),
                                  child: const SingleLineButtonText('クラウドを採用'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (shelved.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    '退避された学習途中セッション',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  for (final entry in shelved.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${entry.value.itemIds.length}語（残り${entry.value.remainingWordCount}語）',
                      ),
                      subtitle: Text('ID: ${entry.key}'),
                      trailing: TextButton(
                        onPressed: () =>
                            coordinator.resumeShelvedSession(entry.key),
                        child: const SingleLineButtonText('これを再開'),
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _CompareCard extends StatelessWidget {
  const _CompareCard({
    required this.title,
    required this.words,
    required this.forms,
    required this.lastAt,
    required this.level,
    required this.hasSession,
  });

  final String title;
  final int words;
  final int forms;
  final DateTime? lastAt;
  final int level;
  final bool hasSession;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('学習済み：$words語・$forms形態（Lv.$level）'),
          Text('最終学習：${formatSyncDateTime(lastAt)}'),
          if (hasSession) const Text('学習途中セッション：あり'),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
