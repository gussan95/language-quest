import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/sync/cloud_auth_provider.dart';
import 'package:language_quest/sync/cloud_sync_backend.dart';
import 'package:language_quest/sync/sync_coordinator.dart';
import 'package:language_quest/sync/sync_models.dart';
import 'package:language_quest/sync/sync_outbox_store.dart';

import 'helpers.dart';

void main() {
  late ContentRepository content;
  final now = DateTime.utc(2026, 12, 27, 12, 0);

  setUpAll(() {
    content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('差分同期・オフライン Outbox・冪等性・無料枠超過テスト', () {
    test('Android 端末の更新が PC 端末へ差分同期され、覚えてる/出題しないも反映される', () async {
      final sharedBackend = InMemoryCloudSyncBackend(currentAuthUid: 'u1');

      // Android 側
      final androidService = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );
      final androidAuth = InMemoryCloudAuthProvider(
        initialUser: const CloudUser(uid: 'u1'),
      );
      final androidSync = SyncCoordinator(
        content: content,
        progressService: androidService,
        authProvider: androidAuth,
        backend: sharedBackend,
        outboxStore: InMemorySyncOutboxStore(),
        debounceDuration: const Duration(hours: 1),
        autoStart: false,
      );
      await androidSync.initialize();
      await androidSync.applyInitialMergeChoice(InitialMergeChoice.safeMerge);

      // PC 側
      final pcService = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );
      final pcAuth = InMemoryCloudAuthProvider(
        initialUser: const CloudUser(uid: 'u1'),
      );
      final pcSync = SyncCoordinator(
        content: content,
        progressService: pcService,
        authProvider: pcAuth,
        backend: sharedBackend,
        outboxStore: InMemorySyncOutboxStore(),
        debounceDuration: const Duration(hours: 1),
        autoStart: false,
      );
      await pcSync.initialize();
      await pcSync.applyInitialMergeChoice(InitialMergeChoice.safeMerge);

      final writesBefore = sharedBackend.totalWrites;

      // Android で「覚えてる」と「出題しない」を変更して差分同期
      await androidService.markKnown('noun_perro');
      await androidService.setExcluded('noun_agua', true);
      expect(await androidSync.syncNow(), isTrue);

      // 全チャンク再送信ではなく、該当チャンク＋メタ＋操作ログのみ書き込まれる
      final deltaWrites = sharedBackend.totalWrites - writesBefore;
      expect(deltaWrites, lessThan(10));

      // PC で差分取得
      expect(await pcSync.syncNow(), isTrue);
      expect(pcService.formStateFor('noun_perro::singular').reviewStage, 14);
      expect(pcService.progress.isExcluded('noun_agua'), isTrue);

      androidSync.dispose();
      pcSync.dispose();
      androidAuth.dispose();
      pcAuth.dispose();
      sharedBackend.dispose();
    });

    test('オフライン中・アプリ再起動後も送信待ち Outbox が永続化され復帰時に同期される', () async {
      final outboxStore = InMemorySyncOutboxStore();
      final backend = InMemoryCloudSyncBackend(currentAuthUid: 'u1');
      final store = InMemoryProgressStore();

      final service1 = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: content,
      );
      final auth1 = InMemoryCloudAuthProvider(
        initialUser: const CloudUser(uid: 'u1'),
      );
      final sync1 = SyncCoordinator(
        content: content,
        progressService: service1,
        authProvider: auth1,
        backend: backend,
        outboxStore: outboxStore,
        debounceDuration: const Duration(hours: 1),
        autoStart: false,
      );
      await sync1.initialize();
      await sync1.applyInitialMergeChoice(InitialMergeChoice.safeMerge);

      // オフラインにして学習操作
      backend.simulateOffline = true;
      await service1.markKnown('daily_casa');
      expect(await sync1.syncNow(), isFalse);
      expect(sync1.status, SyncStatus.offline);
      expect(sync1.pendingOperationCount, 1);
      sync1.dispose();
      auth1.dispose();

      // 強制終了・再起動を模擬（同じ store と outboxStore から再構築）
      final service2 = await ProgressService.load(
        store,
        clock: FakeClock(now.add(const Duration(minutes: 5))).call,
        content: content,
      );
      final auth2 = InMemoryCloudAuthProvider(
        initialUser: const CloudUser(uid: 'u1'),
      );
      final sync2 = SyncCoordinator(
        content: content,
        progressService: service2,
        authProvider: auth2,
        backend: backend,
        outboxStore: outboxStore,
        debounceDuration: const Duration(hours: 1),
        autoStart: false,
      );
      await sync2.initialize();
      expect(sync2.pendingOperationCount, 1);

      // オンライン復帰して同期
      backend.simulateOffline = false;
      expect(await sync2.syncNow(), isTrue);
      expect(sync2.pendingOperationCount, 0);
      expect(sync2.status, SyncStatus.synced);

      final cloud = await backend.fetchAllUserData('u1');
      expect(cloud.progress.formStateFor('daily_casa::singular').reviewStage, 14);
      sync2.dispose();
      auth2.dispose();
      backend.dispose();
    });

    test('同一 operationId の再送信は二重適用されない（冪等性）', () async {
      final backend = InMemoryCloudSyncBackend(currentAuthUid: 'u1');
      final op = SyncOperation(
        operationId: 'op_fixed_1',
        deviceId: 'dev_a',
        clientTimestamp: now,
        baseRevision: 0,
        kind: SyncOperationKind.answer,
        affectedFormIds: const ['noun_perro::singular'],
      );
      final profile = CloudProfileMeta(
        schemaVersion: 1,
        contentVersion: SyncSchemaVersion.contentVersion,
        revision: 0,
        unlockedLevel: 1,
        lastDeviceId: 'dev_a',
        updatedAt: now,
      );
      final chunks = SyncChunker.splitProgress(
        Progress(states: {
          'noun_perro': learnedState(
            'noun_perro',
            stage: 3,
            nextReviewAt: now.add(const Duration(minutes: 3)),
          ),
        }),
      );
      final r1 = await backend.writeChunksAndProfile(
        uid: 'u1',
        profile: profile,
        chunksToWrite: chunks,
        operations: [op],
      );
      expect(r1.appliedOperationIds, ['op_fixed_1']);
      expect(r1.skippedOperationIds, isEmpty);

      final r2 = await backend.writeChunksAndProfile(
        uid: 'u1',
        profile: profile,
        chunksToWrite: chunks,
        operations: [op],
      );
      expect(r2.appliedOperationIds, isEmpty);
      expect(r2.skippedOperationIds, ['op_fixed_1']);
      backend.dispose();
    });

    test('無料枠上限（resource-exhausted）時は自動一時停止しローカル学習を継続できる', () async {
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );
      final backend = InMemoryCloudSyncBackend(currentAuthUid: 'u1');
      final auth = InMemoryCloudAuthProvider(
        initialUser: const CloudUser(uid: 'u1'),
      );
      final sync = SyncCoordinator(
        content: content,
        progressService: service,
        authProvider: auth,
        backend: backend,
        outboxStore: InMemorySyncOutboxStore(),
        debounceDuration: const Duration(hours: 1),
        autoStart: false,
      );
      await sync.initialize();
      await sync.applyInitialMergeChoice(InitialMergeChoice.safeMerge);

      backend.simulateQuotaExceeded = true;
      await service.markKnown('noun_libro');
      expect(await sync.syncNow(), isFalse);
      expect(sync.status, SyncStatus.quotaExceeded);
      expect(sync.diagnostics.quotaPaused, isTrue);

      // 無料枠超過後もローカル学習は問題なく継続可能
      expect(await service.markKnown('noun_pan'), isTrue);
      expect(service.stateFor('noun_pan').learned, isTrue);
      sync.dispose();
      auth.dispose();
      backend.dispose();
    });
  });
}
