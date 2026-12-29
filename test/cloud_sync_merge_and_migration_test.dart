import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/progress_backup.dart';
import 'package:language_quest/sync/sync_merger.dart';
import 'package:language_quest/sync/sync_models.dart';

import 'helpers.dart';

void main() {
  late ContentRepository content;
  final now = DateTime.utc(2026, 12, 27, 15, 0);

  setUpAll(() {
    content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('初回データ統合・競合解決・旧バックアップ互換テスト', () {
    test('片方にしか存在しないデータと未知IDをすべて保持し、不正解による段階低下も採用する', () {
      final local = Progress(
        unlockedLevel: 2,
        states: {
          'noun_perro': learnedState(
            'noun_perro',
            stage: 5,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        },
        formStates: {
          'noun_perro::singular': MemoryState(
            itemId: 'noun_perro::singular',
            level: 2,
            lastAnsweredAt: now.subtract(const Duration(minutes: 2)),
            nextReviewAt: now.add(const Duration(minutes: 10)),
            correctCount: 5,
            incorrectCount: 1, // 合計6回
            learned: true,
            reviewStage: 4, // 不正解で段階5へ低下した後の状態
            srsStarted: true,
          ),
          'future_item_9999::base': learnedState(
            'future_item_9999::base',
            stage: 7,
            nextReviewAt: now.add(const Duration(hours: 1)),
          ),
        },
      );
      final remote = Progress(
        unlockedLevel: 3,
        states: {
          'noun_casa': learnedState(
            'noun_casa',
            stage: 4,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        },
        formStates: {
          'noun_perro::singular': MemoryState(
            itemId: 'noun_perro::singular',
            level: 3,
            lastAnsweredAt: now.subtract(const Duration(hours: 1)),
            nextReviewAt: now.add(const Duration(hours: 3)),
            correctCount: 5,
            incorrectCount: 0, // 合計5回（古い状態だが段階は高い）
            learned: true,
            reviewStage: 7,
            srsStarted: true,
          ),
          'noun_casa::singular': learnedState(
            'noun_casa::singular',
            stage: 4,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        },
      );

      final res = SyncMerger.analyzeAndMerge(
        local: local,
        remote: remote,
        now: now,
      );
      expect(res.hasConflicts, isFalse);
      // 段階が高い方ではなく、真に後続の不正解による段階低下(4)を採用する
      expect(res.mergedProgress.formStateFor('noun_perro::singular').reviewStage, 4);
      // 未知IDも削除せず保持
      expect(res.mergedProgress.formStates.containsKey('future_item_9999::base'), isTrue);
      // クラウドのみの形態も保持
      expect(res.mergedProgress.formStates.containsKey('noun_casa::singular'), isTrue);
      // 解放レベルは下がらない
      expect(res.mergedProgress.unlockedLevel, 3);
    });

    test('更新順序が不明な並行競合は推測で合成せず SyncConflict として保留する', () {
      final t = now.subtract(const Duration(minutes: 10));
      final local = Progress(
        states: const {},
        formStates: {
          'verb_tener::present_1sg': MemoryState(
            itemId: 'verb_tener::present_1sg',
            level: 2,
            lastAnsweredAt: t,
            nextReviewAt: t.add(const Duration(minutes: 30)),
            correctCount: 3,
            incorrectCount: 1,
            learned: true,
            reviewStage: 5,
            srsStarted: true,
          ),
        },
      );
      final remote = Progress(
        states: const {},
        formStates: {
          'verb_tener::present_1sg': MemoryState(
            itemId: 'verb_tener::present_1sg',
            level: 1,
            lastAnsweredAt: t,
            nextReviewAt: t.add(const Duration(minutes: 1)),
            correctCount: 2,
            incorrectCount: 2,
            learned: true,
            reviewStage: 2,
            srsStarted: true,
          ),
        },
      );

      final res = SyncMerger.analyzeAndMerge(
        local: local,
        remote: remote,
        now: now,
      );
      expect(res.hasConflicts, isTrue);
      expect(res.conflicts.first.entityKind, SyncConflictEntityKind.formState);
      expect(res.conflicts.first.entityId, 'verb_tener::present_1sg');
    });

    test('異なる学習途中セッションは無条件に統合せず両方を退避する', () {
      final local = Progress(
        states: const {},
        activeLearnSession: LearnSessionProgress(
          sessionId: 'sess_android',
          itemIds: const ['noun_perro', 'noun_casa'],
          updatedAt: now.subtract(const Duration(minutes: 5)),
        ),
      );
      final remote = Progress(
        states: const {},
        activeLearnSession: LearnSessionProgress(
          sessionId: 'sess_pc',
          itemIds: const ['verb_tener', 'verb_comer'],
          updatedAt: now.subtract(const Duration(minutes: 2)),
        ),
      );
      final res = SyncMerger.analyzeAndMerge(
        local: local,
        remote: remote,
        now: now,
        localLabel: 'android',
        remoteLabel: 'pc',
      );
      expect(res.summary.hasDifferentSessions, isTrue);
      expect(res.shelvedLearnSessions.length, 2);
      expect(res.hasConflicts, isTrue);
    });

    test('未来の時計ずれタイムスタンプが安全クランプされ、旧JSONバックアップ復元も互換', () async {
      final skewed = Progress(
        states: const {},
        formStates: {
          'noun_agua::singular': MemoryState(
            itemId: 'noun_agua::singular',
            level: 2,
            lastAnsweredAt: now.add(const Duration(days: 365)),
            nextReviewAt: now.add(const Duration(days: 1)),
            correctCount: 2,
            incorrectCount: 0,
            learned: true,
            reviewStage: 5,
            srsStarted: true,
          ),
        },
      );
      final merged = SyncMerger.analyzeAndMerge(
        local: skewed,
        remote: Progress.empty,
        now: now,
      ).mergedProgress;
      expect(
        merged.formStateFor('noun_agua::singular').lastAnsweredAt,
        now,
      );

      // バックアップ＆復元互換
      final backupJson =
          ProgressBackup.create(merged, exportedAt: now).toJsonString();
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );
      expect(await service.importJson(backupJson), ImportStatus.saved);
      expect(
        service.formStateFor('noun_agua::singular').reviewStage,
        5,
      );
    });
  });
}
