import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/form_catalog.dart';
import 'package:language_quest/logic/level_rules.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/progress_backup.dart';
import 'package:language_quest/models/question.dart';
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
  late FormCatalog catalog;

  setUpAll(() async {
    content = await _loadRealContent();
    catalog = FormCatalog.of(content);
  });

  test('FormCatalog は 550 親単語を維持し、vosotros・不要な不変化形態を作らない', () {
    expect(catalog.parentItemCount, 550);
    expect(catalog.totalFormCount, greaterThan(550));

    // tener: 原形 + 5主語（vosotros なし）
    final tenerForms = catalog.formsFor('verb_tener');
    expect(
      tenerForms.map((f) => f.formTag).toList(),
      [
        'infinitive',
        'present_1sg',
        'present_2sg',
        'present_3sg',
        'present_1pl',
        'present_3pl',
      ],
    );

    // 不変化副詞 siempre は base 1形態のみ
    final siempreForms = catalog.formsFor('adv_siempre');
    expect(siempreForms.length, 1);
    expect(siempreForms.first.formTag, 'base');

    // haber は原形 + 非人称現在形 hay
    final haberForms = catalog.formsFor('verb_haber');
    expect(haberForms.map((f) => f.formTag).toList(),
        ['infinitive', 'present_impersonal']);

    // gustar は原形 + 3sg + 3pl
    final gustarForms = catalog.formsFor('daily_gustar');
    expect(gustarForms.map((f) => f.formTag).toList(),
        ['infinitive', 'present_3sg', 'present_3pl']);

    // 形態IDは重複しない
    final allIds = catalog.allForms.map((f) => f.formId).toList();
    expect(allIds.toSet().length, allIds.length);
  });

  test('tengo を間違えても tienes の状態が変わらず、tienes に正解しても tengo が昇格しない', () async {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final store = _MemStore();
    final tengoId = WordFormEntry.makeId('verb_tener', 'present_1sg');
    final tienesId = WordFormEntry.makeId('verb_tener', 'present_2sg');
    final tieneId = WordFormEntry.makeId('verb_tener', 'present_3sg');

    store.value = Progress(
      states: {
        'verb_tener': MemoryState(
          itemId: 'verb_tener',
          level: 3,
          lastAnsweredAt: now.subtract(const Duration(hours: 1)),
          nextReviewAt: now.subtract(const Duration(minutes: 1)),
          correctCount: 5,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 4,
          consecutiveCorrect: 2,
        ),
      },
      formStates: {
        tengoId: MemoryState(
          itemId: tengoId,
          level: 3,
          lastAnsweredAt: now.subtract(const Duration(hours: 1)),
          nextReviewAt: now.subtract(const Duration(minutes: 1)),
          correctCount: 5,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 4, // 段階5
          consecutiveCorrect: 2,
        ),
        tienesId: MemoryState(
          itemId: tienesId,
          level: 5,
          lastAnsweredAt: now.subtract(const Duration(days: 1)),
          nextReviewAt: now.subtract(const Duration(minutes: 5)),
          correctCount: 9,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 8, // 段階9
          consecutiveCorrect: 4,
        ),
        tieneId: MemoryState(
          itemId: tieneId,
          level: 5,
          lastAnsweredAt: now.subtract(const Duration(hours: 2)),
          nextReviewAt: now.add(const Duration(hours: 6)),
          correctCount: 8,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 8,
          consecutiveCorrect: 3,
        ),
      },
    );

    final service = await ProgressService.load(
      store,
      clock: () => now,
      content: content,
    );

    final dummyEntry = SessionEntry(
      question: const Question(
        questionId: 'test_q1',
        promptJa: '私は持っています',
        answerEs: 'tengo',
        explanationJa: '',
        targetItemIds: ['verb_tener'],
        targetWordForms: {
          'verb_tener': ['tengo'],
        },
        sentenceLevel: 1,
        questionType: QuestionType.word,
      ),
      reason: EntryReason.due,
      anchorItemId: 'verb_tener',
      anchorFormId: tengoId,
      evaluatedItemIds: const ['verb_tener'],
      evaluatedFormIds: [tengoId],
    );

    // tengo を不正解にする
    await service.recordAnswer(
      dummyEntry,
      itemJudgments: const {'verb_tener': false},
      formJudgments: {tengoId: false},
      evaluatedFormIds: [tengoId],
      questionCorrect: false,
    );
    expect(service.formStateFor(tengoId).reviewStage, 3); // 段階4へ降格
    expect(service.formStateFor(tienesId).reviewStage, 8); // 無影響
    expect(service.formStateFor(tieneId).reviewStage, 8); // 無影響

    // tienes に正解する（入力式）
    final tienesEntry = SessionEntry(
      question: const Question(
        questionId: 'test_q2',
        promptJa: '君は持っています',
        answerEs: 'tienes',
        explanationJa: '',
        targetItemIds: ['verb_tener'],
        targetWordForms: {
          'verb_tener': ['tienes'],
        },
        sentenceLevel: 1,
        questionType: QuestionType.word,
      ),
      reason: EntryReason.due,
      anchorItemId: 'verb_tener',
      anchorFormId: tienesId,
      evaluatedItemIds: const ['verb_tener'],
      evaluatedFormIds: [tienesId],
      forceTyping: true,
      answerFormat: AnswerFormat.typing,
    );
    await service.recordAnswer(
      tienesEntry,
      itemJudgments: const {'verb_tener': true},
      formJudgments: {tienesId: true},
      evaluatedFormIds: [tienesId],
      questionCorrect: true,
      answeredByChoice: false,
    );
    expect(service.formStateFor(tienesId).reviewStage, 9); // 段階10へ昇格
    expect(service.formStateFor(tengoId).reviewStage, 3); // 降格維持
    expect(service.formStateFor(tieneId).reviewStage, 8); // 未出題のまま

    // 親単語の集約段階は最低形態（tengo の段階4 = index 3）を反映
    final summary = catalog.summarizeItemState('verb_tener', service.progress);
    expect(summary.reviewStage, 3);
  });

  test('同一形態が文章内に複数回登場しても 1 回だけ更新し、正誤混在時は不正解を優先する', () async {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final tengoId = WordFormEntry.makeId('verb_tener', 'present_1sg');
    final store = _MemStore()
      ..value = Progress(
        states: {},
        formStates: {
          tengoId: MemoryState(
            itemId: tengoId,
            level: 3,
            lastAnsweredAt: now.subtract(const Duration(hours: 1)),
            nextReviewAt: now.subtract(const Duration(minutes: 1)),
            correctCount: 5,
            incorrectCount: 0,
            learned: true,
            srsStarted: true,
            reviewStage: 4,
            consecutiveCorrect: 2,
          ),
        },
      );
    final service = await ProgressService.load(
      store,
      clock: () => now,
      content: content,
    );
    final entry = SessionEntry(
      question: const Question(
        questionId: 'test_dup',
        promptJa: 'テスト',
        answerEs: 'tengo',
        explanationJa: '',
        targetItemIds: ['verb_tener'],
        targetWordForms: {
          'verb_tener': ['tengo'],
        },
        sentenceLevel: 1,
        questionType: QuestionType.sentence,
      ),
      reason: EntryReason.due,
      anchorItemId: 'verb_tener',
      anchorFormId: tengoId,
      evaluatedItemIds: const ['verb_tener'],
      evaluatedFormIds: [tengoId, tengoId],
    );
    await service.recordAnswer(
      entry,
      itemJudgments: const {'verb_tener': false},
      formJudgments: {tengoId: false},
      evaluatedFormIds: [tengoId, tengoId],
      questionCorrect: false,
    );
    final after = service.formStateFor(tengoId);
    expect(after.incorrectCount, 1); // 二重加算されない
    expect(after.reviewStage, 3); // 1段階のみ降格
  });

  test('期限前の正解で昇格せず、段階15では 90 日周期を維持する', () {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final notDue = MemoryState(
      itemId: 'verb_tener::present_1sg',
      level: 4,
      lastAnsweredAt: now.subtract(const Duration(minutes: 1)),
      nextReviewAt: now.add(const Duration(minutes: 20)),
      correctCount: 4,
      incorrectCount: 0,
      learned: true,
      srsStarted: true,
      reviewStage: 5,
      consecutiveCorrect: 2,
    );
    final afterNotDue =
        SrsRules.applyAnswer(notDue, correct: true, answeredAt: now);
    expect(afterNotDue.reviewStage, 5);
    expect(afterNotDue.nextReviewAt, notDue.nextReviewAt);

    final maxed = MemoryState(
      itemId: 'verb_tener::present_1sg',
      level: 7,
      lastAnsweredAt: now.subtract(const Duration(days: 91)),
      nextReviewAt: now.subtract(const Duration(days: 1)),
      correctCount: 20,
      incorrectCount: 0,
      learned: true,
      srsStarted: true,
      reviewStage: 14,
      consecutiveCorrect: 10,
    );
    final afterMax =
        SrsRules.applyAnswer(maxed, correct: true, answeredAt: now);
    expect(afterMax.reviewStage, 14);
    expect(afterMax.nextReviewAt, now.add(const Duration(days: 90)));
  });

  test('v5 からの移行は冪等で、期限変更や解放済みレベルの再ロックを起こさない', () {
    final now = DateTime.utc(2026, 12, 25, 12, 0);
    final dueAt = now.subtract(const Duration(minutes: 5));
    final v5 = Progress(
      states: {
        'verb_tener': MemoryState(
          itemId: 'verb_tener',
          level: 5,
          lastAnsweredAt: now.subtract(const Duration(days: 1)),
          nextReviewAt: dueAt,
          correctCount: 10,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 9,
          consecutiveCorrect: 5,
        ),
        'noun_perro': MemoryState.readyForReview('noun_perro'),
      },
      unlockedLevel: 3,
    );

    final once = v5.migrateToFormStates(content);
    final twice = once.migrateToFormStates(content);
    expect(once.formStates.length, twice.formStates.length);
    expect(once.unlockedLevel, 3);
    expect(
      once.formStateFor(WordFormEntry.makeId('verb_tener', 'present_1sg'))
          .nextReviewAt,
      dueAt,
    );
    expect(
      once.formStateFor(WordFormEntry.makeId('noun_perro', 'singular'))
          .isReadyForFirstReview,
      isTrue,
    );

    // LevelRules の分母は親単語数のまま（形態数で水増しされない）
    final lvl = LevelRules.resolveUnlockedLevel(content, once);
    expect(lvl, greaterThanOrEqualTo(3));

    // v6 バックアップ往復で formStates・出題履歴が保持される
    final withHistory = once.copyWith(
      questionSeenCounts: const {'q1': 3},
      recentQuestionIds: const ['q1'],
      recentPatterns: const ['possession_affirm'],
    );
    final json = ProgressBackup.create(withHistory, exportedAt: now).toJsonString();
    final parsed = ProgressBackup.parse(json);
    expect(parsed.isValid, isTrue);
    expect(parsed.backup!.progress.formStates.length, once.formStates.length);
    expect(parsed.backup!.progress.questionSeenCounts['q1'], 3);
    expect(parsed.backup!.progress.recentQuestionIds, ['q1']);
    expect(parsed.backup!.progress.recentPatterns, ['possession_affirm']);
  });
}
