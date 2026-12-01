import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/learn_session_progress.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/progress_backup.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/sentence_record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 6, 1, 12);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ContentRepository loadRealContent() => ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );

  /// 既存語彙＋追加語彙のマスターデータを生成する（元の単語の ID は維持）
  ContentRepository expandContent(
    ContentRepository base, {
    required int totalItems,
  }) {
    final items = List<LearningItem>.of(base.items);
    final questions = List<Question>.of(base.questions);
    for (var i = base.items.length + 1; i <= totalItems; i++) {
      final id = 'extra_word_$i';
      final lv = (i % 3) + 1;
      items.add(LearningItem(
        itemId: id,
        type: 'vocabulary',
        word: 'palabra$i',
        meaningJa: '追加単語$i',
        difficultyLevel: lv,
        forms: ['palabra$i'],
      ));
      questions.add(Question(
        questionId: 'extra_q_$i',
        promptJa: '追加問題$i',
        answerEs: 'Palabra$i.',
        explanationJa: 'palabra$i = 追加単語$i',
        targetItemIds: [id],
        targetWordForms: {
          id: ['palabra$i'],
        },
        sentenceLevel: lv,
      ));
    }
    return ContentRepository(items: items, questions: questions);
  }

  /// 実際の学習状態（通常SRS・即復習・覚えてる・出題しない・冠詞ミス・文章履歴・解放レベル）を作成
  Progress buildRichProgress(List<LearningItem> items, List<Question> qs) {
    final states = <String, MemoryState>{};
    final excluded = <String>{};
    final genderCounts = <String, int>{};
    final genderPending = <String>{};

    for (var idx = 0; idx < items.length; idx++) {
      final it = items[idx];
      final id = it.itemId;
      if (idx % 10 == 9) {
        // 未学習のまま「出題しない」に入れた単語
        excluded.add(id);
        continue;
      }
      if (idx % 7 == 0) {
        // 覚えてる（Lv.8・7日間隔）
        states[id] = SrsRules.markKnown(
          learnedState(id, stage: 2, nextReviewAt: now),
          now.subtract(const Duration(hours: 3)),
        ).copyWith(
          correctCount: 4,
          incorrectCount: 1,
          consecutiveCorrect: 2,
        );
      } else if (idx % 5 == 0) {
        // 誤答後に15秒再出題待ちとなった単語
        states[id] = learnedState(
          id,
          level: 3,
          stage: 2,
          nextReviewAt: now.add(const Duration(seconds: 15)),
        ).copyWith(
          correctCount: 3,
          incorrectCount: 2,
          consecutiveCorrect: 0,
        );
      } else if (idx % 11 != 0) {
        // 段階的な学習済み単語（ステージ 0〜7）
        final stage = idx % SrsRules.stageIntervals.length;
        states[id] = learnedState(
          id,
          level: (idx % 7) + 1,
          stage: stage,
          nextReviewAt: now.add(Duration(minutes: (idx + 1) * 5)),
        ).copyWith(
          correctCount: idx + 1,
          incorrectCount: idx % 3,
          consecutiveCorrect: (idx % 4) + 1,
        );
      }
      if (it.noun != null && idx % 2 == 0) {
        genderCounts[id] = (idx % 3) + 1;
        if (idx % 4 == 0) {
          genderPending.add(id);
        }
      }
    }

    // 学習済み＋「出題しない」のケースも1件入れておく
    if (items.isNotEmpty) {
      final firstId = items.first.itemId;
      excluded.add(firstId);
    }

    final records = <String, SentenceRecord>{};
    final seen = <String, DateTime>{};
    for (var i = 0; i < qs.length && i < 40; i++) {
      final q = qs[i];
      final at = now.subtract(Duration(minutes: i + 10));
      seen[q.questionId] = at;
      records[q.questionId] = SentenceRecord.first(correct: i % 3 != 0, at: at);
    }

    return Progress(
      states: states,
      questionLastSeen: seen,
      sentenceRecords: records,
      unlockedLevel: 2,
      genderErrorCounts: genderCounts,
      genderReviewPending: genderPending,
      excludedItemIds: excluded,
    );
  }

  void expectStateMatches(MemoryState actual, MemoryState expected) {
    expect(actual.itemId, expected.itemId);
    expect(actual.level, expected.level);
    expect(actual.lastAnsweredAt, expected.lastAnsweredAt);
    expect(actual.nextReviewAt, expected.nextReviewAt);
    expect(actual.correctCount, expected.correctCount);
    expect(actual.incorrectCount, expected.incorrectCount);
    expect(actual.learned, expected.learned);
    expect(actual.srsStarted, expected.srsStarted);
    expect(actual.reviewStage, expected.reviewStage);
    expect(actual.inImmediateQueue, expected.inImmediateQueue);
    expect(actual.queuedAt, expected.queuedAt);
    expect(actual.consecutiveCorrect, expected.consecutiveCorrect);
  }

  void expectProgressMatches(
    Progress actual,
    Progress expected, {
    required List<String> itemIds,
    bool checkUnlockedAtLeast = false,
  }) {
    for (final id in itemIds) {
      expectStateMatches(actual.stateFor(id), expected.stateFor(id));
      expect(actual.isExcluded(id), expected.isExcluded(id), reason: id);
      expect(
        actual.genderErrorCounts[id],
        expected.genderErrorCounts[id],
        reason: id,
      );
      expect(
        actual.genderReviewPending.contains(id),
        expected.genderReviewPending.contains(id),
        reason: id,
      );
    }
    expect(actual.sentenceRecords.length, expected.sentenceRecords.length);
    for (final entry in expected.sentenceRecords.entries) {
      final rec = actual.sentenceRecords[entry.key]!;
      expect(rec.correctCount, entry.value.correctCount);
      expect(rec.incorrectCount, entry.value.incorrectCount);
      expect(rec.lastCorrect, entry.value.lastCorrect);
      expect(rec.lastAnsweredAt, entry.value.lastAnsweredAt);
    }
    expect(actual.questionLastSeen, expected.questionLastSeen);
    if (checkUnlockedAtLeast) {
      expect(
          actual.unlockedLevel, greaterThanOrEqualTo(expected.unlockedLevel));
    } else {
      expect(actual.unlockedLevel, expected.unlockedLevel);
    }
  }

  group('学習データ永続化・アップデート互換性', () {
    test('[1] 87語から500語に増やしても、既存87語の学習状態が維持される', () async {
      final full = loadRealContent();
      expect(full.items.length, greaterThanOrEqualTo(500));

      final old87Items = full.items.take(87).toList();
      final old398Questions = full.questions.where((q) {
        if (!q.questionId.startsWith('q')) return false;
        final n = int.tryParse(q.questionId.substring(1));
        return n != null && n <= 398;
      }).toList();
      expect(old87Items.length, 87);
      expect(old398Questions.length, 398);

      final initial = buildRichProgress(old87Items, old398Questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial);

      final reloaded = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: full,
      );

      expectProgressMatches(
        reloaded.progress,
        initial,
        itemIds: old87Items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );

      // 新規追加された語彙はすべて未学習として扱われる
      for (final item in full.items.skip(87)) {
        final s = reloaded.stateFor(item.itemId);
        expect(s.learned, isFalse, reason: item.itemId);
        expect(s.correctCount, 0);
        expect(s.incorrectCount, 0);
        expect(s.inImmediateQueue, isFalse);
        expect(reloaded.progress.isExcluded(item.itemId), isFalse);
      }
    });

    test('[2] 500語から2,000語に増やしても、既存の学習状態が維持される', () async {
      final content500 = loadRealContent();
      expect(content500.items.length, greaterThanOrEqualTo(500));
      final initial500 =
          buildRichProgress(content500.items, content500.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial500);

      final content2000 = expandContent(content500, totalItems: 2000);
      expect(content2000.items.length, 2000);

      final reloaded = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: content2000,
      );

      expectProgressMatches(
        reloaded.progress,
        initial500,
        itemIds: content500.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );

      // 新規追加語は未学習、セッション生成も破綻せず動作する
      for (var i = content500.items.length + 1; i <= 2000; i++) {
        expect(reloaded.stateFor('extra_word_$i').learned, isFalse);
      }
      final entries = SessionBuilder.build(
        content: content2000,
        progress: reloaded.progress,
        now: now,
        random: Random(1),
      );
      expect(entries.length, SessionBuilder.defaultSessionSize);
    });

    test('[3] 単語のレベルを変更してもSRSが維持される', () async {
      final base = loadRealContent();
      final initial = buildRichProgress(base.items, base.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial);

      final releveled = ContentRepository(
        items: [
          for (final it in base.items)
            LearningItem(
              itemId: it.itemId,
              type: it.type,
              word: it.word,
              meaningJa: it.meaningJa,
              difficultyLevel: it.difficultyLevel == 1 ? 3 : 1,
              forms: it.forms,
              gender: it.gender,
              article: it.article,
            ),
        ],
        questions: base.questions,
      );

      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: releveled,
      );
      expectProgressMatches(
        service.progress,
        initial,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );
    });

    test('[4] 単語の登録順序を変更しても履歴が維持される', () async {
      final base = loadRealContent();
      final initial = buildRichProgress(base.items, base.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial);

      final reversed = ContentRepository(
        items: base.items.reversed.toList(),
        questions: base.questions.reversed.toList(),
      );

      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: reversed,
      );
      expectProgressMatches(
        service.progress,
        initial,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );
    });

    test('[5] 日本語訳を修正しても履歴が維持される', () async {
      final base = loadRealContent();
      final initial = buildRichProgress(base.items, base.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial);

      final retranslated = ContentRepository(
        items: [
          for (final it in base.items)
            LearningItem(
              itemId: it.itemId,
              type: it.type,
              word: it.word,
              meaningJa: '${it.meaningJa}（改訂）',
              difficultyLevel: it.difficultyLevel,
              forms: it.forms,
              gender: it.gender,
              article: it.article,
            ),
        ],
        questions: base.questions,
      );

      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: retranslated,
      );
      expectProgressMatches(
        service.progress,
        initial,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );
    });

    test('[6] 例文を追加・修正しても履歴が維持され、消えた単語の履歴も削除されない', () async {
      final base = loadRealContent();
      final initial = buildRichProgress(base.items, base.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(initial);

      final extraQuestions = [
        for (final q in base.questions)
          Question(
            questionId: q.questionId,
            promptJa: '${q.promptJa}（修正）',
            answerEs: q.answerEs,
            acceptedAnswers: q.acceptedAnswers,
            explanationJa: q.explanationJa,
            targetItemIds: q.targetItemIds,
            targetWordForms: q.targetWordForms,
            sentenceLevel: q.sentenceLevel,
            questionType: q.questionType,
          ),
        const Question(
          questionId: 'q_new_999',
          promptJa: '新しい例文です。',
          answerEs: 'Quiero café.',
          explanationJa: '追加例文',
          targetItemIds: ['verb_querer', 'noun_cafe'],
          targetWordForms: {
            'verb_querer': ['quiero'],
            'noun_cafe': ['café'],
          },
          sentenceLevel: 1,
        ),
      ];
      // 先頭1語がマスターから一時的に除かれた想定でも履歴を削除しないこと
      final removedFirstItem = base.items.first.itemId;
      final trimmed = ContentRepository(
        items: base.items.skip(1).toList(),
        questions: extraQuestions
            .where((q) => !q.targetItemIds.contains(removedFirstItem))
            .toList(),
      );

      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: trimmed,
      );
      expectProgressMatches(
        service.progress,
        initial,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );
      expect(
        trimmed.questions.any((q) => q.questionId == 'q_new_999'),
        isTrue,
      );
    });

    test('[7] アプリを再起動してもデータが維持される', () async {
      final base = loadRealContent();
      final initial = buildRichProgress(base.items, base.questions);
      final store1 = SharedPreferencesProgressStore();
      await store1.save(initial);

      // 保存領域（SharedPreferences）の文字列を保持したまま再起動を再現
      final prefs = await SharedPreferences.getInstance();
      final savedRaw =
          prefs.getString(SharedPreferencesProgressStore.storageKey)!;
      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: savedRaw},
      );

      final service2 = await ProgressService.load(
        SharedPreferencesProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      expectProgressMatches(
        service2.progress,
        initial,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );
    });

    test('[8] アプリを更新してもデータが維持される（旧形式移行＋ID対応表移行）', () async {
      final base = loadRealContent();
      // v1形式からのアップデート移行
      final v1Json = {
        'version': 1,
        'totalExp': 120,
        'states': {
          'verb_beber': {
            'itemId': 'verb_beber',
            'level': 5,
            'lastAnsweredAt': now.toIso8601String(),
            'nextReviewAt': now.add(const Duration(days: 1)).toIso8601String(),
            'correctCount': 6,
            'incorrectCount': 1,
            'learned': true,
          },
        },
      };
      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: jsonEncode(v1Json)},
      );
      final upgraded = await ProgressService.load(
        SharedPreferencesProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      final beber = upgraded.stateFor('verb_beber');
      expect(beber.learned, isTrue);
      expect(beber.srsStarted, isTrue);
      expect(beber.reviewStage, 9); // 1日（旧stage 5 → 新15段階の stage 9 = 段階10）へ移行
      expect(beber.nextReviewAt, now.add(const Duration(days: 1)));
      expect(beber.correctCount, 6);
      expect(beber.incorrectCount, 1);

      // 旧ID → 新ID 対応表による履歴移行（連鎖移行・衝突解決・冠詞ミス合算・除外引継ぎ）
      final legacyState = learnedState(
        'old_cafe',
        level: 4,
        stage: 4,
        nextReviewAt: now.add(const Duration(hours: 1)),
      ).copyWith(correctCount: 5, incorrectCount: 1);
      final oldConflict = learnedState(
        'old_agua',
        level: 2,
        stage: 1,
        nextReviewAt: now.add(const Duration(minutes: 3)),
      ).copyWith(lastAnsweredAt: now.subtract(const Duration(hours: 2)));
      final newerTarget = learnedState(
        'noun_agua',
        level: 6,
        stage: 5,
        nextReviewAt: now.add(const Duration(days: 1)),
      ).copyWith(lastAnsweredAt: now);

      final beforeMigration = Progress(
        states: {
          'old_cafe': legacyState,
          'old_agua': oldConflict,
          'noun_agua': newerTarget,
        },
        genderErrorCounts: const {'old_agua': 2, 'noun_agua': 1},
        genderReviewPending: const {'old_agua'},
        excludedItemIds: const {'old_cafe'},
      );
      final migrated = beforeMigration.migrateItemIds(const {
        'old_cafe': 'mid_cafe',
        'mid_cafe': 'noun_cafe',
        'old_agua': 'noun_agua',
      });
      expect(migrated.states.containsKey('old_cafe'), isFalse);
      expect(migrated.stateFor('noun_cafe').itemId, 'noun_cafe');
      expect(migrated.stateFor('noun_cafe').reviewStage, 4);
      expect(migrated.stateFor('noun_cafe').correctCount, 5);
      expect(migrated.stateFor('noun_agua').reviewStage, 5); // 新しい方を維持
      expect(migrated.genderErrorCounts['noun_agua'], 3); // 合算
      expect(migrated.genderReviewPending, {'noun_agua'});
      expect(migrated.isExcluded('noun_cafe'), isTrue);
    });

    test('[9] バックアップから正しく復元でき、復元直前のデータも退避される', () async {
      final base = loadRealContent();
      final sourceProgress = buildRichProgress(base.items, base.questions);
      final exportClock = FakeClock(DateTime.utc(2026, 11, 22, 9, 15));
      final source = await ProgressService.load(
        InMemoryProgressStore(sourceProgress),
        clock: exportClock.call,
        content: base,
      );

      final exportedJson = source.exportJson();
      final rawMap = jsonDecode(exportedJson) as Map<String, dynamic>;
      // バックアップの作成日時・バージョンを含み、マスターデータは複製しない
      expect(rawMap['app'], ProgressBackup.appId);
      expect(rawMap['backupVersion'], ProgressBackup.currentBackupVersion);
      expect(rawMap['dataVersion'], Progress.currentVersion);
      expect(rawMap['exportedAt'], '2026-11-22T09:15:00.000Z');
      expect(rawMap.containsKey('items'), isFalse);
      expect(rawMap.containsKey('questions'), isFalse);

      // 復元先に既存データがある状態を用意する
      final existingOnTarget = Progress(
        unlockedLevel: 1,
        states: {
          'greet_hola': learnedState(
            'greet_hola',
            stage: 2,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        },
      );
      final targetStore = SharedPreferencesProgressStore();
      await targetStore.save(existingOnTarget);
      final target = await ProgressService.load(
        targetStore,
        clock: FakeClock(now).call,
        content: base,
      );

      final parsed = target.validateBackup(exportedJson);
      expect(parsed.isValid, isTrue);
      expect(parsed.backup!.exportedAt, DateTime.utc(2026, 11, 22, 9, 15));
      expect(
        await target.importBackup(parsed.backup!),
        ImportStatus.saved,
      );

      expectProgressMatches(
        target.progress,
        source.progress,
        itemIds: base.items.map((e) => e.itemId).toList(),
      );

      // 復元後の再起動でも維持され、直前データも退避されている
      final prefs = await SharedPreferences.getInstance();
      final preRestoreRaw = prefs.getString(
        SharedPreferencesProgressStore.preRestoreBackupKey,
      );
      expect(preRestoreRaw, isNotNull);
      final preRestore = Progress.fromJson(
        jsonDecode(preRestoreRaw!) as Map<String, dynamic>,
      );
      expect(preRestore.stateFor('greet_hola').reviewStage, 2);
    });

    test('[11] v4全8段階→v5間隔移行・重複移行防止・旧バックアップ復元・学習途中v5保存復元', () async {
      final base = loadRealContent();
      // 旧v4（8段階: 1分, 3分, 10分, 30分, 1時間, 1日, 3日, 7日）のデータを用意
      final v4Items = base.items.take(10).toList();
      final v4States = <String, dynamic>{};
      for (var oldStage = 0; oldStage < 8; oldStage++) {
        final id = v4Items[oldStage].itemId;
        v4States[id] = {
          'itemId': id,
          'level': 3,
          'lastAnsweredAt':
              now.subtract(const Duration(hours: 1)).toIso8601String(),
          'nextReviewAt':
              now.add(Duration(minutes: oldStage + 1)).toIso8601String(),
          'correctCount': oldStage + 2,
          'incorrectCount': 1,
          'learned': true,
          'reviewStage': oldStage,
          'inImmediateQueue': oldStage == 1, // 即復習も維持
          'queuedAt': oldStage == 1 ? now.toIso8601String() : null,
          'consecutiveCorrect': oldStage,
        };
      }
      // 未学習の単語（v4Items[8]）
      final unlearnedId = v4Items[8].itemId;
      v4States[unlearnedId] = {
        'itemId': unlearnedId,
        'level': 1,
        'lastAnsweredAt': null,
        'nextReviewAt': null,
        'correctCount': 0,
        'incorrectCount': 0,
        'learned': false,
        'reviewStage': -1,
        'inImmediateQueue': false,
        'queuedAt': null,
        'consecutiveCorrect': 0,
      };
      final v4Raw = {
        'version': 4,
        'unlockedLevel': 2,
        'states': v4States,
        'questionLastSeen': {'q1': now.toIso8601String()},
        'sentenceRecords': {
          'q1': {
            'questionId': 'q1',
            'correctCount': 2,
            'incorrectCount': 0,
            'lastCorrect': true,
            'lastAnsweredAt': now.toIso8601String(),
          },
        },
        'genderErrorCounts': {v4Items[0].itemId: 3},
        'genderReviewPending': [v4Items[0].itemId],
        'excludedItemIds': [v4Items[9].itemId],
      };

      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: jsonEncode(v4Raw)},
      );
      final store = SharedPreferencesProgressStore();
      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: base,
      );

      // 復習間隔に基づく1対1移行（[2, 3, 4, 5, 6, 9, 10, 11]）
      const expectedStages = [2, 3, 4, 5, 6, 9, 10, 11];
      for (var oldStage = 0; oldStage < 8; oldStage++) {
        final id = v4Items[oldStage].itemId;
        final s = service.stateFor(id);
        expect(s.learned, isTrue);
        expect(s.srsStarted, isTrue);
        expect(s.reviewStage, expectedStages[oldStage],
            reason: 'old=$oldStage');
        expect(s.nextReviewAt, now.add(Duration(minutes: oldStage + 1)));
        expect(s.correctCount, oldStage + 2);
        expect(s.incorrectCount, 1);
      }
      expect(service.stateFor(v4Items[1].itemId).inImmediateQueue, isFalse);
      expect(service.stateFor(v4Items[1].itemId).queuedAt, isNull);
      // 既存の学習済み単語に再学習を強制しない
      expect(service.progress.learningStatusOf(v4Items[0].itemId),
          WordLearningStatus.inSrs);
      expect(service.stateFor(unlearnedId).learned, isFalse);
      expect(service.stateFor(unlearnedId).srsStarted, isFalse);
      expect(service.playerLevel, 2);
      expect(service.progress.isExcluded(v4Items[9].itemId), isTrue);
      expect(service.progress.genderReviewPending, {v4Items[0].itemId});
      expect(service.progress.sentenceRecords['q1']?.mastered, isTrue);

      // v5 として保存・再読み込みしても段階変換が重複適用されないこと
      await store.save(service.progress);
      final rawAfterSave = (await SharedPreferences.getInstance())
          .getString(SharedPreferencesProgressStore.storageKey)!;
      expect((jsonDecode(rawAfterSave) as Map<String, dynamic>)['version'], 5);

      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: rawAfterSave},
      );
      final reloaded = await ProgressService.load(
        SharedPreferencesProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      for (var oldStage = 0; oldStage < 8; oldStage++) {
        final id = v4Items[oldStage].itemId;
        expect(reloaded.stateFor(id).reviewStage, expectedStages[oldStage]);
      }

      // 旧 v4 バックアップJSONからも正常に復元できること
      final oldBackupEnvelope = jsonEncode({
        'app': ProgressBackup.appId,
        'backupVersion': 1,
        'dataVersion': 4,
        'exportedAt': now.toIso8601String(),
        'progress': v4Raw,
      });
      final cleanService = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      expect(
          await cleanService.importJson(oldBackupEnvelope), ImportStatus.saved);
      expect(cleanService.stateFor(v4Items[5].itemId).reviewStage,
          9); // 1日 -> 段階10
      expect(cleanService.stateFor(v4Items[7].itemId).reviewStage,
          11); // 7日 -> 段階12

      // 新 v5 の状態（初回復習待ち + 学習途中セッション + 直前活用形）のバックアップ作成・復元
      final v5Progress = cleanService.progress.copyWith(
        states: {
          ...cleanService.progress.states,
          unlearnedId: readyForReviewState(unlearnedId),
        },
        activeLearnSession: () => LearnSessionProgress(
          itemIds: [v4Items[9].itemId, unlearnedId],
          currentWordIndex: 0,
          currentStepIndex: 3,
          completedItemIds: const [],
        ),
        lastFormByItem: {v4Items[0].itemId: 'conj_tu'},
      );
      final v5Source = await ProgressService.load(
        InMemoryProgressStore(v5Progress),
        clock: FakeClock(now).call,
        content: base,
      );
      final v5Json = v5Source.exportJson();
      final v5Restored = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      expect(await v5Restored.importJson(v5Json), ImportStatus.saved);
      expect(v5Restored.stateFor(unlearnedId).isReadyForFirstReview, isTrue);
      expect(v5Restored.stateFor(unlearnedId).srsStarted, isFalse);
      expect(v5Restored.progress.activeLearnSession?.currentStepIndex, 3);
      expect(v5Restored.progress.lastFormByItem[v4Items[0].itemId], 'conj_tu');

      // 旧仕様で inImmediateQueue: true, nextReviewAt: null だったデータも 15秒後の通常復習（due）へ安全に移行される
      final legacyQueueRaw = {
        'version': 5,
        'unlockedLevel': 1,
        'states': {
          v4Items[0].itemId: {
            'itemId': v4Items[0].itemId,
            'level': 2,
            'lastAnsweredAt':
                now.subtract(const Duration(seconds: 20)).toIso8601String(),
            'nextReviewAt': null,
            'correctCount': 1,
            'incorrectCount': 1,
            'learned': true,
            'srsStarted': true,
            'reviewStage': 3,
            'inImmediateQueue': true,
            'queuedAt':
                now.subtract(const Duration(seconds: 20)).toIso8601String(),
            'consecutiveCorrect': 0,
          },
        },
      };
      SharedPreferences.setMockInitialValues(
        {SharedPreferencesProgressStore.storageKey: jsonEncode(legacyQueueRaw)},
      );
      final normalized = await ProgressService.load(
        SharedPreferencesProgressStore(),
        clock: FakeClock(now).call,
        content: base,
      );
      final normalizedState = normalized.stateFor(v4Items[0].itemId);
      expect(normalizedState.inImmediateQueue, isFalse);
      expect(normalizedState.queuedAt, isNull);
      expect(normalizedState.reviewStage, 3);
      expect(normalizedState.isDue(now), isTrue);
    });

    test('[10] 不正なバックアップを読み込んでも既存データが失われない', () async {
      final base = loadRealContent();
      final original = buildRichProgress(base.items, base.questions);
      final store = SharedPreferencesProgressStore();
      await store.save(original);
      final service = await ProgressService.load(
        store,
        clock: FakeClock(now).call,
        content: base,
      );

      final invalidCases = <String, BackupValidationError>{
        '': BackupValidationError.empty,
        '{broken': BackupValidationError.invalidJson,
        '[1,2,3]': BackupValidationError.invalidJson,
        '{}': BackupValidationError.invalidStructure,
        jsonEncode({
          'app': 'other_app',
          'backupVersion': 1,
          'dataVersion': 4,
          'exportedAt': now.toIso8601String(),
          'progress': Progress.empty.toJson(),
        }): BackupValidationError.unsupportedApp,
        jsonEncode({
          'app': 'language_quest',
          'backupVersion': 999,
          'dataVersion': 4,
          'exportedAt': now.toIso8601String(),
          'progress': Progress.empty.toJson(),
        }): BackupValidationError.unsupportedVersion,
        jsonEncode({
          'app': 'language_quest',
          'backupVersion': 1,
          'dataVersion': 999,
          'exportedAt': now.toIso8601String(),
          'progress': Progress.empty.toJson(),
        }): BackupValidationError.unsupportedVersion,
        jsonEncode({
          'app': 'language_quest',
          'backupVersion': 1,
          'dataVersion': 4,
          'exportedAt': 'not-a-date',
          'progress': Progress.empty.toJson(),
        }): BackupValidationError.invalidStructure,
        jsonEncode({
          'app': 'language_quest',
          'backupVersion': 1,
          'dataVersion': 4,
          'exportedAt': now.toIso8601String(),
          'progress': {'version': 4, 'states': 'invalid'},
        }): BackupValidationError.invalidStructure,
      };

      for (final entry in invalidCases.entries) {
        final result = service.validateBackup(entry.key);
        expect(result.isValid, isFalse, reason: entry.key);
        expect(result.error, entry.value, reason: entry.key);
        expect(await service.importJson(entry.key), ImportStatus.invalidFormat);
      }

      // 保存処理自体が失敗しても既存データがそのまま残る
      final failingService = await ProgressService.load(
        _FailingSaveWithInitialStore(original),
        clock: FakeClock(now).call,
        content: base,
      );
      expect(
        await failingService.importJson(
          ProgressBackup.create(Progress.empty, exportedAt: now).toJsonString(),
        ),
        ImportStatus.saveFailed,
      );
      expectProgressMatches(
        failingService.progress,
        original,
        itemIds: base.items.map((e) => e.itemId).toList(),
        checkUnlockedAtLeast: true,
      );

      // 元の store 側のデータも無傷
      final reloaded = await store.load();
      expectProgressMatches(
        reloaded,
        original,
        itemIds: base.items.map((e) => e.itemId).toList(),
      );
    });
  });
}

class _FailingSaveWithInitialStore implements ProgressStore {
  _FailingSaveWithInitialStore(this.initial);

  final Progress initial;

  @override
  Future<Progress> load() async => initial;

  @override
  Future<void> save(Progress progress) async {
    throw const ProgressSaveException();
  }
}
