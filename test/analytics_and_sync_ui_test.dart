import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/analytics/analytics_service.dart';
import 'package:language_quest/analytics/analytics_store.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/sync/cloud_auth_provider.dart';
import 'package:language_quest/sync/cloud_sync_backend.dart';
import 'package:language_quest/sync/sync_coordinator.dart';
import 'package:language_quest/sync/sync_outbox_store.dart';

import 'fake_speech.dart';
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

  group('同期UI・設定画面・学習分析4タブUIテスト', () {
    testWidgets('ホーム画面（320x640）の同期アイコン・学習分析4タブ・設定アカウント欄が例外なく表示される',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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
      final sync = SyncCoordinator(
        content: content,
        progressService: service,
        authProvider: const UnconfiguredCloudAuthProvider(),
        backend: const UnconfiguredCloudSyncBackend(),
        outboxStore: InMemorySyncOutboxStore(),
        autoStart: false,
      );
      await sync.initialize();
      final analytics = AnalyticsService(
        store: InMemoryAnalyticsStore(),
        clock: FakeClock(now).call,
        autoLoad: false,
      );

      await tester.pumpWidget(
        LanguageQuestApp(
          content: content,
          progressService: service,
          settingsService: StudySettingsService.inMemory(isMobile: true),
          syncCoordinator: sync,
          analyticsService: analytics,
          random: Random(1),
          speech: fakeSpeech(),
        ),
      );
      await tester.pumpAndSettle();

      // 同期状態アイコンをタップして詳細シート確認
      expect(find.byKey(const Key('syncStatusButton')), findsOneWidget);
      await tester.tap(find.byKey(const Key('syncStatusButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('syncStatusSheet')), findsOneWidget);
      expect(find.textContaining('未設定（ローカル）'), findsOneWidget);

      // シートから設定画面へ遷移して「アカウント・データ同期」を確認
      await tester.tap(find.byKey(const Key('syncSheetSettingsButton')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('accountSyncCard')),
        300,
      );
      expect(find.text('アカウント・データ同期'), findsOneWidget);
      expect(find.text('現在の保存方式：端末内保存'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 学習分析画面へ遷移し、4タブすべてを巡回
      await tester.ensureVisible(find.byKey(const Key('analyticsButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyticsButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analyticsOverviewList')), findsOneWidget);
      expect(find.text('データなし'), findsWidgets);

      await tester.tap(find.byKey(const Key('analyticsTabRetention')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analyticsRetentionList')), findsOneWidget);

      await tester.tap(find.byKey(const Key('analyticsTabWeakness')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analyticsWeaknessList')), findsOneWidget);

      await tester.tap(find.byKey(const Key('analyticsTabHistory')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analyticsHistoryList')), findsOneWidget);
      expect(tester.takeException(), isNull);

      sync.dispose();
      analytics.dispose();
    });
  });
}
