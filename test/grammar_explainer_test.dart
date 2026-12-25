import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/grammar_explainer.dart';
import 'package:language_quest/models/question.dart';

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

  test('es と son の間違いを人称/単複の解説・活用一覧付きで返す', () {
    const q = Question(
      questionId: 'g_ser_1',
      promptJa: '彼らは学生です。',
      answerEs: 'Ellos son estudiantes.',
      explanationJa: '',
      targetItemIds: ['pron_ellos', 'intro_ser', 'noun_estudiante'],
      targetWordForms: {
        'pron_ellos': ['ellos'],
        'intro_ser': ['son'],
        'noun_estudiante': ['estudiantes'],
      },
      questionType: QuestionType.sentence,
    );
    final result = AnswerChecker.check(q, 'Ellos es estudiantes.');
    final exps = GrammarExplainer.analyze(
      question: q,
      result: result,
      content: content,
      itemJudgments: result.itemResults,
    );

    final serExp = exps.where((e) => e.itemId == 'intro_ser').single;
    expect(serExp.mistakeKind, MistakeKind.number);
    expect(serExp.userForm, 'es');
    expect(serExp.correctForm, 'son');
    expect(serExp.paradigmRows.length, 5);
    expect(serExp.paradigmRows.where((r) => r.isWrong).single.formEs, 'es');
    expect(serExp.paradigmRows.where((r) => r.isCorrect).single.formEs, 'son');
  });

  test('形容詞の性変化ミスを解説・変化表付きで返す', () {
    const q = Question(
      questionId: 'g_adj_1',
      promptJa: 'きれいな家',
      answerEs: 'casa bonita',
      explanationJa: '',
      targetItemIds: ['daily_casa', 'adj_bonito'],
      targetWordForms: {
        'daily_casa': ['casa'],
        'adj_bonito': ['bonita'],
      },
      questionType: QuestionType.sentence,
    );
    final result = AnswerChecker.check(q, 'casa bonito');
    final exps = GrammarExplainer.analyze(
      question: q,
      result: result,
      content: content,
      itemJudgments: result.itemResults,
    );
    final adjExp = exps.where((e) => e.itemId == 'adj_bonito').single;
    expect(adjExp.mistakeKind, MistakeKind.gender);
    expect(adjExp.userForm, 'bonito');
    expect(adjExp.correctForm, 'bonita');
    expect(adjExp.paradigmRows.length, 4);
  });

  test('判別不能な誤答では無理に推測の理由を生成しない', () {
    const q = Question(
      questionId: 'g_unknown',
      promptJa: '私は持っています',
      answerEs: 'tengo',
      explanationJa: '',
      targetItemIds: ['verb_tener'],
      targetWordForms: {
        'verb_tener': ['tengo'],
      },
      questionType: QuestionType.word,
    );
    final result = AnswerChecker.check(q, 'xyzabc');
    final exps = GrammarExplainer.analyze(
      question: q,
      result: result,
      content: content,
      itemJudgments: result.itemResults,
    );
    final exp = exps.single;
    expect(exp.mistakeKind, MistakeKind.unknown);
    expect(exp.reasonJa, isNull);
  });

  test('特殊文字省略で正解したときは正式スペルの補足解説を返す', () {
    const q = Question(
      questionId: 'g_special',
      promptJa: '〜も',
      answerEs: 'también',
      explanationJa: '',
      targetItemIds: ['adv_tambien'],
      targetWordForms: {
        'adv_tambien': ['también'],
      },
      questionType: QuestionType.word,
    );
    final result = AnswerChecker.check(q, 'tambien');
    expect(result.specialCharOmitted, isTrue);
    final exps = GrammarExplainer.analyze(
      question: q,
      result: result,
      content: content,
      itemJudgments: result.itemResults,
    );
    expect(exps.single.isSpecialCharOmissionNote, isTrue);
    expect(exps.single.correctForm, 'también');
    expect(exps.single.reasonJa, contains('é'));
  });
}
