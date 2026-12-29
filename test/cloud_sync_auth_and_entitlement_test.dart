import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/sync/cloud_auth_provider.dart';
import 'package:language_quest/sync/cloud_sync_backend.dart';
import 'package:language_quest/sync/sync_coordinator.dart';
import 'package:language_quest/sync/sync_entitlement.dart';
import 'package:language_quest/sync/sync_models.dart';
import 'package:language_quest/sync/sync_outbox_store.dart';

import 'helpers.dart';

void main() {
  late ContentRepository content;
  final now = DateTime.utc(2026, 12, 27, 10, 0);

  setUpAll(() {
    content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('Firebase 未設定・認証・権限分離テスト', () {
    test('Firebase 未設定でもローカルモードで正常起動・学習操作できる', () async {
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );
      final coordinator = SyncCoordinator(
        content: content,
        progressService: service,
        authProvider: const UnconfiguredCloudAuthProvider(),
        backend: const UnconfiguredCloudSyncBackend(),
        outboxStore: InMemorySyncOutboxStore(),
        autoStart: false,
      );
      await coordinator.initialize();
      expect(coordinator.isConfigured, isFalse);
      expect(coordinator.status, SyncStatus.notConfigured);

      final signInRes = await coordinator.signInWithGoogle();
      expect(signInRes.status, CloudSignInStatus.notConfigured);
      expect(await service.markKnown('noun_perro'), isTrue);
      expect(service.stateFor('noun_perro').learned, isTrue);
      coordinator.dispose();
    });

    test('ログアウトしても端末内の学習データは削除されない', () async {
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'noun_perro': learnedState(
            'noun_perro',
            stage: 5,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        })),
        clock: FakeClock(now).call,
        content: content,
      );
      final auth = InMemoryCloudAuthProvider(
        nextSignInUser: const CloudUser(uid: 'u1', email: 'u1@example.com'),
      );
      final backend = InMemoryCloudSyncBackend(currentAuthUid: 'u1');
      final coordinator = SyncCoordinator(
        content: content,
        progressService: service,
        authProvider: auth,
        backend: backend,
        outboxStore: InMemorySyncOutboxStore(),
        autoStart: false,
      );
      await coordinator.initialize();
      await coordinator.signInWithGoogle();
      await coordinator.applyInitialMergeChoice(InitialMergeChoice.safeMerge);

      await coordinator.signOut();
      expect(coordinator.isSignedIn, isFalse);
      expect(service.stateFor('noun_perro').learned, isTrue);
      expect(service.stateFor('noun_perro').reviewStage, 5);
      coordinator.dispose();
      auth.dispose();
      backend.dispose();
    });

    test('アカウント切替時に前アカウントの学習データを新アカウントへ自動送信しない', () async {
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'noun_perro': learnedState(
            'noun_perro',
            stage: 6,
            nextReviewAt: now.add(const Duration(minutes: 30)),
          ),
        })),
        clock: FakeClock(now).call,
        content: content,
      );
      final auth = InMemoryCloudAuthProvider(
        nextSignInUser: const CloudUser(uid: 'user_a', email: 'a@example.com'),
      );
      final backend = InMemoryCloudSyncBackend(currentAuthUid: 'user_a');
      final coordinator = SyncCoordinator(
        content: content,
        progressService: service,
        authProvider: auth,
        backend: backend,
        outboxStore: InMemorySyncOutboxStore(),
        autoStart: false,
      );
      await coordinator.initialize();
      await coordinator.signInWithGoogle();
      await coordinator.applyInitialMergeChoice(InitialMergeChoice.safeMerge);
      await coordinator.signOut();

      // 別アカウント B に切り替え
      auth.nextSignInUser =
          const CloudUser(uid: 'user_b', email: 'b@example.com');
      backend.currentAuthUid = 'user_b';
      await coordinator.signInWithGoogle();

      // 初回統合の確認待ちになり、無断で user_b へ書き込みされない
      expect(coordinator.pendingInitialMerge, isNotNull);
      expect(backend.hasUserData('user_b'), isFalse);

      // キャンセルでサインアウト
      await coordinator.applyInitialMergeChoice(InitialMergeChoice.cancel);
      expect(coordinator.isSignedIn, isFalse);
      expect(backend.hasUserData('user_b'), isFalse);
      coordinator.dispose();
      auth.dispose();
      backend.dispose();
    });

    test('未認証・他ユーザーアクセスはバックエンドで拒否される', () async {
      final backend = InMemoryCloudSyncBackend(currentAuthUid: null);
      await expectLater(
        () => backend.fetchProfile('user_a'),
        throwsA(isA<CloudBackendException>().having(
          (e) => e.isPermissionDenied,
          'isPermissionDenied',
          isTrue,
        )),
      );
      backend.currentAuthUid = 'user_b';
      await expectLater(
        () => backend.fetchAllUserData('user_a'),
        throwsA(isA<CloudBackendException>().having(
          (e) => e.isPermissionDenied,
          'isPermissionDenied',
          isTrue,
        )),
      );
      backend.dispose();
    });

    test('権限判定は分離されており、サーバー管理 entitlement で同期許可を制御できる', () {
      const ent = SyncEntitlementService();
      expect(ent.canUseCloudSync(ent.resolve(null)), isTrue);
      expect(
        ent.canUseCloudSync(
          ent.resolve({'tier': 'free', 'cloudSyncAllowed': false, 'reasonJa': '制限中'}),
        ),
        isFalse,
      );
      expect(
        ent.resolve({'tier': 'plus', 'cloudSyncAllowed': true}).tier,
        AccountTier.plus,
      );
      // クライアント書き込みマップに entitlement は絶対に含まれない
      final meta = CloudProfileMeta(
        schemaVersion: 1,
        contentVersion: SyncSchemaVersion.contentVersion,
        revision: 1,
        unlockedLevel: 1,
        lastDeviceId: 'dev_1',
        updatedAt: now,
        entitlementMap: const {'tier': 'developer', 'cloudSyncAllowed': true},
      );
      expect(meta.toClientWriteMap().containsKey('entitlement'), isFalse);
    });
  });
}
