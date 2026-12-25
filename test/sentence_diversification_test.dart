import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/form_catalog.dart';
import 'package:language_quest/logic/sentence_selector.dart';
import 'package:language_quest/logic/sentence_template_generator.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/word_form.dart';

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

  test('SentenceTemplateGenerator は人称・性・数が一致した自然な文章と正確な formOccurrences を生成する',
      () {
    final anchorFormId = WordFormEntry.makeId('verb_tener', 'present_1sg');
    final candidates = SentenceTemplateGenerator.candidatesForForm(
      anchorFormId: anchorFormId,
      content: content,
      isFormEligible: (_) => true,
      targetDifficulty: 2,
    );
    expect(candidates, isNotEmpty);

    for (final c in candidates) {
      expect(c.question.questionId, startsWith('tpl_'));
      expect(c.question.promptJa, isNotEmpty);
      expect(c.question.answerEs, isNotEmpty);
      expect(c.formOccurrences.any((o) => o.formId == anchorFormId), isTrue);
      for (final occ in c.formOccurrences) {
        expect(content.itemById(occ.itemId), isNotNull);
        expect(catalog.formById(occ.formId), isNotNull);
      }
    }

    // 女性名詞 casa には una / 形容詞女性形が使われる
    final casaAdj = candidates.where((c) =>
        c.patternTag == 'possession_adj' &&
        c.question.answerEs.contains('casa') &&
        c.question.answerEs.contains('bonit'));
    for (final c in casaAdj) {
      expect(c.question.answerEs, contains('una casa bonita'));
    }
  });

  test('未学習形態が含まれるテンプレート文章は生成されない', () {
    final anchorFormId = WordFormEntry.makeId('verb_tener', 'present_1sg');
    final allowed = <String>{anchorFormId}; // 他はすべて未学習
    final candidates = SentenceTemplateGenerator.candidatesForForm(
      anchorFormId: anchorFormId,
      content: content,
      isFormEligible: allowed.contains,
      targetDifficulty: 1,
    );
    expect(candidates, isEmpty);
  });

  test('pickDiverseSentence は直近問題と出題回数が多い問題を避け、未出題を優先する', () {
    const q1 = Question(
      questionId: 'tpl_a',
      promptJa: '私は犬を持っています。',
      answerEs: 'Yo tengo un perro.',
      explanationJa: '',
      targetItemIds: ['pron_yo', 'verb_tener', 'noun_perro'],
      targetWordForms: {
        'pron_yo': ['yo'],
        'verb_tener': ['tengo'],
        'noun_perro': ['perro'],
      },
      questionType: QuestionType.sentence,
    );
    const q2 = Question(
      questionId: 'tpl_b',
      promptJa: '私は本を持っています。',
      answerEs: 'Yo tengo un libro.',
      explanationJa: '',
      targetItemIds: ['pron_yo', 'verb_tener', 'noun_libro'],
      targetWordForms: {
        'pron_yo': ['yo'],
        'verb_tener': ['tengo'],
        'noun_libro': ['libro'],
      },
      questionType: QuestionType.sentence,
    );
    const q3 = Question(
      questionId: 'tpl_c',
      promptJa: '私は犬を持っていません。',
      answerEs: 'Yo no tengo un perro.',
      explanationJa: '',
      targetItemIds: ['pron_yo', 'adv_no', 'verb_tener', 'noun_perro'],
      targetWordForms: {
        'pron_yo': ['yo'],
        'adv_no': ['no'],
        'verb_tener': ['tengo'],
        'noun_perro': ['perro'],
      },
      questionType: QuestionType.sentence,
    );

    const progress = Progress(
      states: {},
      formStates: {
        'verb_tener::present_1sg': MemoryState(
          itemId: 'verb_tener::present_1sg',
          level: 4,
          lastAnsweredAt: null,
          nextReviewAt: null,
          correctCount: 0,
          incorrectCount: 0,
          learned: true,
          srsStarted: true,
          reviewStage: 5,
        ),
      },
      questionSeenCounts: {'tpl_a': 5, 'tpl_b': 2},
      recentQuestionIds: ['tpl_a'],
      recentPatterns: ['possession_affirm'],
    );

    final candidates = [
      (q: q1, patternTag: 'possession_affirm', formOccurrences: null),
      (q: q2, patternTag: 'possession_affirm', formOccurrences: null),
      (q: q3, patternTag: 'possession_neg', formOccurrences: null),
    ];

    final picked = SentenceSelector.pickDiverseSentence(
      candidates,
      reviewableFormIds: {'verb_tener::present_1sg'},
      catalog: catalog,
      progress: progress,
      lastQuestionId: 'tpl_a',
      random: Random(0),
    );
    expect(picked.q.questionId, 'tpl_c');
  });

  test('適切な別問題が1問しかない場合は再出題を許容して復習を放置しない', () {
    const only = Question(
      questionId: 'tpl_only',
      promptJa: '私は犬を持っています。',
      answerEs: 'Yo tengo un perro.',
      explanationJa: '',
      targetItemIds: ['pron_yo', 'verb_tener', 'noun_perro'],
      targetWordForms: {
        'pron_yo': ['yo'],
        'verb_tener': ['tengo'],
        'noun_perro': ['perro'],
      },
      questionType: QuestionType.sentence,
    );
    final picked = SentenceSelector.pickDiverseSentence(
      [(q: only, patternTag: 'possession_affirm', formOccurrences: null)],
      reviewableFormIds: {'verb_tener::present_1sg'},
      catalog: catalog,
      progress: const Progress(states: {}, recentQuestionIds: ['tpl_only']),
      lastQuestionId: 'tpl_only',
      random: Random(0),
    );
    expect(picked.q.questionId, 'tpl_only');
  });
}
