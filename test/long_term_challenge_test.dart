import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/word_form.dart';

class _MemStore implements ProgressStore {
  Progress value = Progress.empty;
  @override
  Future<Progress> load() async => value;
  @override
  Future<void> save(Progress progress) async => value = progress;
}

Future<ContentRepository> _loadRealContent() async {
  final itemsRaw = await File('assets/data/items.json').readAsString();
  final questionsRaw = await File('assets/data/questions.json').readAsString();
  return ContentRepository.fromJsonStrings(
    itemsJson: itemsRaw,
    questionsJson: questionsRaw,
  );
}

void main() {
  late ContentRepository content;

  setUpAll(() async {
    content = await _loadRealContent();
  });

  MemoryState dueState(String id, int stage, DateTime now) => MemoryState(
        itemId: id,
        level: 5,
        lastAnsweredAt: now.subtract(const Duration(days: 2)),
        nextReviewAt: now.subtract(const Duration(minutes: 5)),
        correctCount: 10,
        incorrectCount: 0,
        learned: true,
        srsStarted: true,
        reviewStage: stage,
        consecutiveCorrect: 3,
      );

  test('原形全体が長期でなくても、段階9以上の形態だけが長期記憶チャレンジに参加する', () {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final tengoId = WordFormEntry.makeId('verb_tener', 'present_1sg');
    final tienesId = WordFormEntry.makeId('verb_tener', 'present_2sg');
    final yoId = WordFormEntry.makeId('pron_yo', 'base');
    final tuId = WordFormEntry.makeId('pron_tu', 'base');
    final perroId = WordFormEntry.makeId('noun_perro', 'singular');

    final progress = Progress(
      states: const {},
      formStates: {
        tengoId: dueState(tengoId, 4, now), // 段階5（通常定着のみ）
        tienesId: dueState(tienesId, 9, now), // 段階10（チャレンジ対象）
        yoId: dueState(yoId, 9, now),
        tuId: dueState(tuId, 9, now),
        perroId: dueState(perroId, 9, now),
      },
      unlockedLevel: 1,
    );

    final breakdown = SessionBuilder.retentionBreakdown(
      content: content,
      progress: progress,
      now: now,
    );
    expect(breakdown.shortAndMidForms, 1); // tengo
    expect(breakdown.longTermDueForms, 4); // tienes, yo, tu, perro

    // 通常定着スコープからは tienes が選ばれない
    final normalEntry = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: progress,
      now: now,
      random: Random(0),
      userPrefersTyping: false,
      scope: RetentionScope.shortAndMid,
    );
    expect(normalEntry, isNotNull);
    expect(normalEntry!.anchorFormId, tengoId);
    expect(normalEntry.forceTyping, isFalse);

    // チャレンジスコープでは長期形態のみ選ばれ、入力式が強制される
    final challengeEntry = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: progress,
      now: now,
      random: Random(1),
      userPrefersTyping: false,
      scope: RetentionScope.longTermChallenge,
    );
    expect(challengeEntry, isNotNull);
    expect(challengeEntry!.forceTyping, isTrue);
    expect(challengeEntry.answerFormat, AnswerFormat.typing);
    expect(challengeEntry.evaluatedFormIds, isNot(contains(tengoId)));
  });

  test('長期形態が少ない場合は対象形態の単語入力問題へフォールバックする', () {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final tienesId = WordFormEntry.makeId('verb_tener', 'present_2sg');
    final progress = Progress(
      states: const {},
      formStates: {
        tienesId: dueState(tienesId, 8, now), // 段階9、他形態なし
      },
      unlockedLevel: 1,
    );

    final entry = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: progress,
      now: now,
      random: Random(0),
      userPrefersTyping: false,
      scope: RetentionScope.longTermChallenge,
    );
    expect(entry, isNotNull);
    expect(entry!.anchorFormId, tienesId);
    expect(entry.forceTyping, isTrue);
    expect(entry.answerFormat, AnswerFormat.typing);
  });

  test('段階9から不正解で段階8以下へ降格した形態は通常定着モードへ戻る', () async {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final tienesId = WordFormEntry.makeId('verb_tener', 'present_2sg');
    final store = _MemStore()
      ..value = Progress(
        states: const {},
        formStates: {
          tienesId: dueState(tienesId, 8, now), // index 8 = 段階9
        },
        unlockedLevel: 1,
      );
    final service = await ProgressService.load(
      store,
      clock: () => now,
      content: content,
    );
    final entry = SessionBuilder.pickNextRetentionEntry(
      content: content,
      progress: service.progress,
      now: now,
      random: Random(0),
      userPrefersTyping: false,
      scope: RetentionScope.longTermChallenge,
    )!;

    await service.recordAnswer(
      entry,
      itemJudgments: const {'verb_tener': false},
      formJudgments: {tienesId: false},
      evaluatedFormIds: [tienesId],
      questionCorrect: false,
    );

    expect(service.formStateFor(tienesId).reviewStage, 7); // 段階8へ降格
    final later = now.add(const Duration(seconds: 20));
    final bd = SessionBuilder.retentionBreakdown(
      content: content,
      progress: service.progress,
      now: later,
    );
    expect(bd.longTermDueForms, 0);
    expect(bd.shortAndMidForms, 1);
  });
}
