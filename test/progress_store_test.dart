import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> restartWith(String raw) async {
    SharedPreferences.setMockInitialValues(
      {SharedPreferencesProgressStore.storageKey: raw},
    );
  }

  test('保存データがない場合は初期状態', () async {
    final progress = await SharedPreferencesProgressStore().load();
    expect(progress.states, isEmpty);
    expect(progress.unlockedLevel, 1);
  });

  test('[20] 記憶状態・誤答15秒再出題・出題履歴・冠詞の誤りを保存して再読み込みできる', () async {
    final t = DateTime.utc(2026, 1, 1, 12);
    final ok = SrsRules.applyAnswer(
      MemoryState.initial('verb_beber'),
      correct: true,
      answeredAt: t,
    );
    final ng = SrsRules.applyAnswer(
      learnedState('noun_agua', stage: 1, nextReviewAt: t),
      correct: false,
      answeredAt: t,
    );
    await SharedPreferencesProgressStore().save(Progress(
      states: {'verb_beber': ok, 'noun_agua': ng},
      questionLastSeen: {'q001': t},
      genderErrorCounts: {'noun_agua': 2},
      genderReviewPending: {'noun_agua'},
    ));

    final raw = (await SharedPreferences.getInstance())
        .getString(SharedPreferencesProgressStore.storageKey)!;
    await restartWith(raw);

    final loaded = await SharedPreferencesProgressStore().load();
    expect(loaded.questionLastSeen['q001'], t);
    expect(loaded.genderErrorCounts['noun_agua'], 2);
    expect(loaded.genderReviewPending, contains('noun_agua'));
    final beber = loaded.stateFor('verb_beber');
    expect(beber.level, 2);
    expect(beber.reviewStage, 0);
    expect(beber.nextReviewAt, t.add(const Duration(seconds: 15)));
    expect(beber.consecutiveCorrect, 1);
    final agua = loaded.stateFor('noun_agua');
    expect(agua.inImmediateQueue, isFalse);
    expect(agua.queuedAt, isNull);
    expect(agua.reviewStage, 0);
    expect(agua.nextReviewAt, t.add(const Duration(seconds: 15)));
  });

  test('v1（Phase 1 初版）の保存データを移行できる', () async {
    final t = DateTime.utc(2026, 1, 1, 12);
    final v1 = {
      'version': 1,
      'totalExp': 40,
      'states': {
        'verb_beber': {
          'itemId': 'verb_beber',
          'level': 4,
          'lastAnsweredAt': t.toIso8601String(),
          'nextReviewAt': t.add(const Duration(hours: 1)).toIso8601String(),
          'correctCount': 3,
          'incorrectCount': 0,
          'learned': true,
        },
      },
    };
    await restartWith(jsonEncode(v1));
    final loaded = await SharedPreferencesProgressStore().load();
    final s = loaded.stateFor('verb_beber');
    expect(s.level, 4);
    expect(s.reviewStage, 6); // v1の段階4（1時間間隔）→ v5の段階7（添字6・1時間間隔）
    expect(s.nextReviewAt, t.add(const Duration(hours: 1)));
    expect(s.inImmediateQueue, isFalse);
    expect(s.correctCount, 3);

    // 移行後は現在の形式で保存される
    await SharedPreferencesProgressStore().save(loaded);
    final raw = (await SharedPreferences.getInstance())
        .getString(SharedPreferencesProgressStore.storageKey)!;
    expect((jsonDecode(raw) as Map<String, dynamic>)['version'],
        Progress.currentVersion);
  });

  group('破損データの安全復旧とバックアップ・復元', () {
    test('破損 JSON を読み込むと元データを退避したうえで初期状態から復旧起動できる', () async {
      const broken = '{broken json';
      await restartWith(broken);

      final store = SharedPreferencesProgressStore();
      await expectLater(store.load(), throwsA(isA<ProgressLoadException>()));

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(SharedPreferencesProgressStore.corruptedBackupKey),
        broken,
      );
      // 元の storageKey はまだ上書きしない
      expect(
        prefs.getString(SharedPreferencesProgressStore.storageKey),
        broken,
      );

      final service = await ProgressService.load(store);
      expect(service.progress.states, isEmpty);
      expect(service.recoveredFromCorruptedData, isTrue);
      service.acknowledgeRecovery();
      expect(service.recoveredFromCorruptedData, isFalse);
    });

    test('exportJson で書き出した内容を別インスタンスへ importJson で復元できる', () async {
      final t = DateTime.utc(2026, 1, 1, 12);
      final source = await ProgressService.load(
        InMemoryProgressStore(Progress(
          unlockedLevel: 2,
          states: {
            'verb_beber': learnedState('verb_beber', stage: 5, nextReviewAt: t),
          },
          excludedItemIds: {'noun_agua'},
        )),
        clock: FakeClock(t).call,
      );
      final exported = source.exportJson();

      final targetStore = SharedPreferencesProgressStore();
      final target = await ProgressService.load(targetStore);
      expect(await target.importJson(exported), ImportStatus.saved);
      expect(target.playerLevel, 2);
      expect(target.stateFor('verb_beber').reviewStage, 5);
      expect(target.progress.isExcluded('noun_agua'), isTrue);

      final reloaded = await targetStore.load();
      expect(reloaded.unlockedLevel, 2);
      expect(reloaded.stateFor('verb_beber').reviewStage, 5);
    });

    test('不正な形式の JSON をインポートしても既存データは壊れない', () async {
      final t = DateTime.utc(2026, 1, 1, 12);
      final store = InMemoryProgressStore(Progress(
        states: {'a': learnedState('a', stage: 3, nextReviewAt: t)},
      ));
      final service =
          await ProgressService.load(store, clock: FakeClock(t).call);

      expect(await service.importJson(''), ImportStatus.invalidFormat);
      expect(await service.importJson('not json'), ImportStatus.invalidFormat);
      expect(await service.importJson('[]'), ImportStatus.invalidFormat);
      expect(await service.importJson('{}'), ImportStatus.invalidFormat);
      expect(
        await service.importJson('{"version": 4, "states": {"a": {}}}'),
        ImportStatus.invalidFormat,
      );
      expect(service.stateFor('a').reviewStage, 3);
      expect(store.saveCount, 0);
    });
  });
}
