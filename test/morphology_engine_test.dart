import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/choice_evaluator.dart';
import 'package:language_quest/logic/choice_question_builder.dart';
import 'package:language_quest/logic/morphology_engine.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/morphology.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

void main() {
  late ContentRepository realContent;

  setUpAll(() {
    realContent = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('動詞の活用規則と不規則・語幹変化・再帰対応', () {
    test('-ar / -er / -ir 規則動詞の直説法現在5活用（vosotros なし）が正しく生成される', () {
      const hablar = LearningItem(
        itemId: 'verb_hablar',
        type: 'verb',
        word: 'hablar',
        meaningJa: '話す',
        forms: ['hablo', 'hablas', 'habla', 'hablamos', 'hablan', 'hablar'],
      );
      const comer = LearningItem(
        itemId: 'verb_comer',
        type: 'verb',
        word: 'comer',
        meaningJa: '食べる',
        forms: ['como', 'comes', 'come', 'comemos', 'comen', 'comer'],
      );
      const vivir = LearningItem(
        itemId: 'verb_vivir',
        type: 'verb',
        word: 'vivir',
        meaningJa: '住む',
        forms: ['vivo', 'vives', 'vive', 'vivimos', 'viven', 'vivir'],
      );
      // 将来追加される規則動詞（forms なし）も規則エンジンで自動対応できる
      const caminarNew = LearningItem(
        itemId: 'verb_future_caminar',
        type: 'verb',
        word: 'caminar',
        meaningJa: '歩く',
      );

      final pHablar = MorphologyEngine.verbParadigmFor(hablar)!;
      expect(pHablar.kind, VerbConjugationKind.regularAr);
      expect(pHablar.rows.map((r) => r.form).toList(),
          ['hablo', 'hablas', 'habla', 'hablamos', 'hablan']);
      expect(pHablar.rows.map((r) => r.stem).toList(),
          ['habl', 'habl', 'habl', 'habl', 'habl']);
      expect(pHablar.rows.map((r) => r.ending).toList(),
          ['o', 'as', 'a', 'amos', 'an']);

      final pComer = MorphologyEngine.verbParadigmFor(comer)!;
      expect(pComer.kind, VerbConjugationKind.regularEr);
      expect(pComer.rows.map((r) => r.form).toList(),
          ['como', 'comes', 'come', 'comemos', 'comen']);

      final pVivir = MorphologyEngine.verbParadigmFor(vivir)!;
      expect(pVivir.kind, VerbConjugationKind.regularIr);
      expect(pVivir.rows.map((r) => r.form).toList(),
          ['vivo', 'vives', 'vive', 'vivimos', 'viven']);

      final pFuture = MorphologyEngine.verbParadigmFor(caminarNew)!;
      expect(pFuture.rows.map((r) => r.form).toList(),
          ['camino', 'caminas', 'camina', 'caminamos', 'caminan']);
    });

    test('未知の不規則動詞に対して推測で誤った規則活用を生成しない', () {
      const unknownIrreg = LearningItem(
        itemId: 'verb_unknown_future',
        type: 'verb',
        word: 'caber',
        meaningJa: '入る・収まる',
        forms: ['quepo', 'cabes', 'cabe', 'caber'],
      );
      expect(MorphologyEngine.verbParadigmFor(unknownIrreg), isNull);
    });

    test('実データ全152動詞（規則88・不規則・語幹変化・再帰55・gustar型/非人称9）の活用が正確', () {
      final verbs = realContent.items.where((i) => i.type == 'verb').toList();
      expect(verbs.length, 152);

      for (final v in verbs) {
        final p = MorphologyEngine.verbParadigmFor(v);
        expect(p, isNotNull, reason: '未対応動詞: ${v.itemId}');
        if (p!.kind.hasFiveSubjects) {
          expect(p.rows.length, 5, reason: v.itemId);
          // 5主語すべて互いに異なる活用形を持ち、vosotros が含まれないこと
          expect(p.rows.map((r) => r.form).toSet().length, 5, reason: v.itemId);
        }
      }

      List<String> formsOf(String id) =>
          MorphologyEngine.verbParadigmFor(realContent.itemById(id)!)!
              .rows
              .map((r) => r.form)
              .toList();

      expect(formsOf('intro_ser'), ['soy', 'eres', 'es', 'somos', 'son']);
      expect(formsOf('verb_ir'), ['voy', 'vas', 'va', 'vamos', 'van']);
      expect(formsOf('verb_tener'),
          ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen']);
      expect(formsOf('verb_querer'),
          ['quiero', 'quieres', 'quiere', 'queremos', 'quieren']);
      expect(formsOf('verb_dormir'),
          ['duermo', 'duermes', 'duerme', 'dormimos', 'duermen']);
      expect(formsOf('verb_sentarse'), [
        'me siento',
        'te sientas',
        'se sienta',
        'nos sentamos',
        'se sientan',
      ]);
      expect(
          formsOf('verb_parar'), ['paro', 'paras', 'para', 'paramos', 'paran']);

      final haberP = MorphologyEngine.verbParadigmFor(
          realContent.itemById('verb_haber')!)!;
      expect(haberP.kind, VerbConjugationKind.impersonal);
      expect(haberP.specialForms.single.formEs, 'hay');
    });

    test('主語に対応しない活用形は入力式・選択式どちらでも不正解になり、同一動詞選択肢が生成される', () {
      final comer = realContent.itemById('verb_comer')!;
      final formQs = MorphologyEngine.retentionFormQuestionsFor(comer);
      final yoQ = formQs.firstWhere((q) => q.formKey == 'conj_yo').question;

      // 入力式：「como」や「Yo como」は正解、「comes」（tú形）や「come」は不正解
      expect(AnswerChecker.check(yoQ, 'como').exactMatch, isTrue);
      expect(AnswerChecker.check(yoQ, 'Yo como.').exactMatch, isTrue);
      final wrongInput = AnswerChecker.check(yoQ, 'comes');
      expect(wrongInput.exactMatch, isFalse);
      expect(wrongInput.itemResults['verb_comer'], isFalse);

      // 選択式：como に加えて同じ comer の他主語活用形が選択肢になる
      final cq = ChoiceQuestionBuilder.build(
        question: yoQ,
        content: realContent,
        progress: Progress.empty,
        random: Random(1),
      );
      expect(cq.slots.length, 1);
      final opts = cq.slots.single.options;
      expect(opts.length, 4);
      expect(opts, contains('como'));
      expect(
        opts.every(
            (o) => {'como', 'comes', 'come', 'comemos', 'comen'}.contains(o)),
        isTrue,
      );
      // 誤った選択肢を選べば不正解
      final wrongChoice = opts.firstWhere((o) => o != 'como');
      final eval = ChoiceEvaluator.evaluate(
        choiceQuestion: cq,
        selections: [wrongChoice],
      );
      expect(eval.checkResult.itemResults['verb_comer'], isFalse);
    });
  });

  group('名詞・形容詞・その他品詞の変化と不変化語の保護', () {
    test('名詞224語の性別・冠詞・複数形（el agua / las vacaciones / 単複同形 / 不可算）が正確', () {
      final nouns = realContent.items.where((i) => i.type == 'noun').toList();
      expect(nouns.length, 224);
      for (final n in nouns) {
        expect(MorphologyEngine.nounInflectionFor(n), isNotNull,
            reason: n.itemId);
      }

      final agua = MorphologyEngine.nounInflectionFor(
          realContent.itemById('noun_agua')!)!;
      expect(agua.gender, NounGender.feminine);
      expect(agua.defArticleSg, 'el');
      expect(agua.indefArticleSg, 'un');
      expect(agua.plural, isNull); // 不自然な aguas を作らない

      final vacaciones = MorphologyEngine.nounInflectionFor(
          realContent.itemById('noun_vacaciones')!)!;
      expect(vacaciones.isAlwaysPlural, isTrue);
      expect(vacaciones.defArticlePl, 'las');

      final lunes = MorphologyEngine.nounInflectionFor(
          realContent.itemById('noun_lunes')!)!;
      expect(lunes.isInvariablePlural, isTrue);
      expect(lunes.defArticleSg, 'el');
      expect(lunes.defArticlePl, 'los');
      expect(lunes.plural, 'lunes');

      // 定冠詞つき単複問題の選択式2タップと入力式チェック
      final casa = realContent.itemById('daily_casa')!;
      final casaQs = MorphologyEngine.retentionFormQuestionsFor(casa);
      final plQ = casaQs.firstWhere((q) => q.formKey == 'noun_def_pl').question;
      expect(
          AnswerChecker.check(plQ, 'las casas', nouns: realContent.nouns)
              .exactMatch,
          isTrue);
      // 冠詞落とし「casas」だけでは複数冠詞問題としては不完全
      expect(
        AnswerChecker.check(plQ, 'casas', nouns: realContent.nouns)
            .itemResults['daily_casa'],
        isFalse,
      );
    });

    test('形容詞50語の4形・2形変化が正確で、性不変化形容詞に存在しない語形を生成しない', () {
      final adjs =
          realContent.items.where((i) => i.type == 'adjective').toList();
      expect(adjs.length, 50);

      final bonito = MorphologyEngine.adjectiveInflectionFor(
          realContent.itemById('adj_bonito')!)!;
      expect(bonito.isGenderInvariable, isFalse);
      expect([bonito.mascSg, bonito.femSg, bonito.mascPl, bonito.femPl],
          ['bonito', 'bonita', 'bonitos', 'bonitas']);

      final grande = MorphologyEngine.adjectiveInflectionFor(
          realContent.itemById('adj_grande')!)!;
      expect(grande.isGenderInvariable, isTrue);
      expect(grande.femSg, isNull);
      expect(grande.femPl, isNull);
      expect(grande.mascPl, 'grandes');

      final grandeQs = MorphologyEngine.retentionFormQuestionsFor(
          realContent.itemById('adj_grande')!);
      expect(grandeQs.length, 1);
      expect(grandeQs.single.question.answerEs, 'grandes');
    });

    test('不変化語（副詞・前置詞・接続詞・挨拶・cada）に不要な変化形が生成されない', () {
      const invariableIds = [
        'adv_siempre',
        'prep_para',
        'conj_pero',
        'greet_hola',
        'det_cada',
      ];
      for (final id in invariableIds) {
        final item = realContent.itemById(id)!;
        expect(MorphologyEngine.verbParadigmFor(item), isNull, reason: id);
        expect(MorphologyEngine.nounInflectionFor(item), isNull, reason: id);
        expect(MorphologyEngine.adjectiveInflectionFor(item), isNull,
            reason: id);
        expect(MorphologyEngine.simpleInflectionFor(item), isNull, reason: id);
        expect(MorphologyEngine.retentionFormQuestionsFor(item), isEmpty,
            reason: id);
      }
    });
  });

  group('SRS共有・ローテーション・ID非衝突・ネタバレ防止', () {
    test('活用形の回答結果は元単語の既存 itemId の SRS に反映され、新規単語は増えない', () async {
      final now = DateTime.utc(2026, 1, 1, 12);
      final clock = FakeClock(now);
      final comer = realContent.itemById('verb_comer')!;
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'verb_comer': learnedState('verb_comer', stage: 2, nextReviewAt: now),
        })),
        clock: clock.call,
        content: realContent,
      );

      final comemosQ = MorphologyEngine.retentionFormQuestionsFor(comer)
          .firstWhere((q) => q.formKey == 'conj_nos');
      final session = StudySession(
        entries: [
          SessionEntry(
            question: comemosQ.question,
            reason: EntryReason.due,
            anchorItemId: 'verb_comer',
            evaluatedItemIds: const ['verb_comer'],
            formKey: comemosQ.formKey,
          ),
        ],
        progressService: service,
      );
      session.check('wrong');
      await session.confirm();

      expect(service.progress.states.keys.toList(), ['verb_comer']);
      expect(service.stateFor('verb_comer').reviewStage, 1);
      expect(service.stateFor('verb_comer').inImmediateQueue, isFalse);
      expect(service.stateFor('verb_comer').nextReviewAt,
          now.add(const Duration(seconds: 15)));
      expect(service.progress.lastFormByItem['verb_comer'], 'conj_nos');
    });

    test('同じ活用形ばかり連続しない（直前と異なる活用形が選ばれる）', () {
      final now = DateTime.utc(2026, 1, 1, 12);
      final content = ContentRepository(
        items: [realContent.itemById('verb_comer')!],
        questions: const [],
      );
      for (final lastForm in ['conj_yo', 'conj_tu', 'conj_nos', 'base']) {
        final progress = Progress(
          states: {
            'verb_comer':
                learnedState('verb_comer', stage: 1, nextReviewAt: now),
          },
          lastFormByItem: {'verb_comer': lastForm},
        );
        final entry = SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: progress,
          now: now,
          random: Random(1),
          userPrefersTyping: false,
        )!;
        expect(entry.formKey, isNot(lastForm), reason: 'last=$lastForm');
      }
    });

    test('全550語でエラーなく変化問題生成・既存2,061問とID非衝突・プロンプトネタバレなし', () {
      final existingIds =
          realContent.questions.map((q) => q.questionId).toSet();
      expect(realContent.items.length, 550);
      expect(realContent.questions.length, 2061);

      var formItemCount = 0;
      var generatedQuestionCount = 0;
      for (final item in realContent.items) {
        final fqs = MorphologyEngine.retentionFormQuestionsFor(item);
        if (fqs.isNotEmpty) {
          formItemCount++;
          generatedQuestionCount += fqs.length;
        }
        for (final fq in fqs) {
          expect(WordQuestionGenerator.isGeneratedId(fq.question.questionId),
              isTrue);
          expect(existingIds.contains(fq.question.questionId), isFalse);
          if (!fq.isReverseEsToJa) {
            // 日→西プロンプトの中に正解の活用・変化語そのものが露出しない
            final promptTokens = AnswerChecker.tokenize(
              fq.question.promptJa,
              foldAccents: true,
            ).toSet();
            final answerTokens = AnswerChecker.tokenize(
              fq.question.answerEs,
              foldAccents: true,
            );
            // 冠詞問題などを含め、主語名詞や主要ターゲット語が答えに含まれないこと
            if (item.type == 'verb' ||
                item.type == 'adjective' ||
                item.type == 'determiner') {
              for (final ansTok in answerTokens) {
                expect(promptTokens, isNot(contains(ansTok)),
                    reason: '${fq.question.questionId} leaked $ansTok');
              }
            }
          }
        }
      }
      // 動詞152 + 名詞224 + 形容詞50 + 特殊変化14 = 440語
      expect(formItemCount, 440);
      expect(generatedQuestionCount, greaterThan(1000));
    });
  });
}
