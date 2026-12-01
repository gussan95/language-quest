import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/logic/answer_checker.dart';

void main() {
  final content = ContentRepository.fromJsonStrings(
    itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
    questionsJson:
        File(ContentRepository.questionsAssetPath).readAsStringSync(),
  );

  test('既存の学習対象30個と問題q001〜q030が引き継がれている', () {
    const oldItemIds = [
      'greet_hola',
      'greet_buenos_dias',
      'greet_buenas_noches',
      'greet_gracias',
      'greet_adios',
      'greet_por_favor',
      'intro_llamarse',
      'intro_ser',
      'intro_ser_de',
      'intro_tener_anos',
      'intro_trabajar',
      'intro_mucho_gusto',
      'verb_beber',
      'verb_comer',
      'verb_hablar',
      'verb_vivir',
      'verb_tener',
      'verb_querer',
      'verb_ir',
      'verb_estudiar',
      'daily_casa',
      'daily_hoy',
      'daily_estar_cansado',
      'daily_gustar',
      'daily_necesitar',
      'ask_como',
      'ask_donde',
      'ask_que',
      'ask_cuanto',
      'ask_cuando',
    ];
    for (final id in oldItemIds) {
      expect(content.itemById(id), isNotNull, reason: id);
    }
    final qids = content.questions.map((q) => q.questionId).toSet();
    for (var i = 1; i <= 30; i++) {
      expect(qids, contains('q${i.toString().padLeft(3, '0')}'));
    }
  });

  test('[22] 各学習対象に5つ以上の例文が紐づいている', () {
    for (final item in content.items) {
      expect(content.questionsFor(item.itemId).length, greaterThanOrEqualTo(5),
          reason: item.itemId);
    }
  });

  test('[23] 単語の難易度と文章レベルが独立して管理されている', () {
    expect(content.items.map((i) => i.difficultyLevel).toSet(),
        containsAll([1, 2, 3]));
    expect(content.questions.map((q) => q.sentenceLevel).toSet(),
        containsAll([1, 2, 3]));
    // 難易度Lv.1の単語が、文章レベル3の例文にも使われている
    final level1 = content.items
        .where((i) => i.difficultyLevel == 1)
        .map((i) => i.itemId)
        .toSet();
    expect(
      content.questions.any(
          (q) => q.sentenceLevel == 3 && q.targetItemIds.any(level1.contains)),
      isTrue,
    );
  });

  test('すべての問題で、正解文・別解を入力すると正解になる', () {
    for (final q in content.questions) {
      for (final answer in [q.answerEs, ...q.acceptedAnswers]) {
        final r = AnswerChecker.check(q, answer);
        expect(r.verdict, SentenceVerdict.correct, reason: answer);
        expect(r.allItemsCorrect, isTrue, reason: answer);
      }
      expect(q.promptJa.trim(), isNotEmpty);
      expect(q.explanationJa.trim(), isNotEmpty);
    }
  });

  test('同じ日本語問題文（promptJa）が重複していない', () {
    final prompts = <String>{};
    for (final q in content.questions) {
      expect(prompts.add(q.promptJa), isTrue,
          reason: '${q.questionId}: ${q.promptJa}');
    }
  });

  test('正解文の語形だけで各学習対象が正解と判定される（単語単位の判定の整合性）', () {
    for (final q in content.questions) {
      for (final id in q.targetItemIds) {
        final form = q.targetWordForms[id]!.first;
        final r = AnswerChecker.check(q, form);
        expect(r.itemResults[id], isTrue, reason: '${q.questionId} $id');
      }
    }
  });

  test('基礎500語以上に拡充されており、既存87語とq001〜q398がすべて維持されている', () {
    expect(content.items.length, greaterThanOrEqualTo(500));

    const original87ItemIds = [
      'greet_hola',
      'greet_buenos_dias',
      'greet_buenas_noches',
      'greet_gracias',
      'greet_adios',
      'greet_por_favor',
      'intro_mucho_gusto',
      'verb_querer',
      'verb_tener',
      'verb_beber',
      'verb_comer',
      'intro_ser',
      'noun_agua',
      'noun_cafe',
      'noun_leche',
      'noun_pan',
      'noun_manzana',
      'noun_te',
      'noun_perro',
      'daily_casa',
      'adj_grande',
      'verb_hablar',
      'verb_vivir',
      'verb_ir',
      'verb_estudiar',
      'intro_trabajar',
      'intro_llamarse',
      'intro_ser_de',
      'verb_estar',
      'daily_estar_cansado',
      'daily_gustar',
      'daily_necesitar',
      'lang_espanol',
      'noun_libro',
      'noun_musica',
      'noun_empresa',
      'noun_estacion',
      'daily_hoy',
      'adv_ahora',
      'adv_manana',
      'verb_comprar',
      'intro_tener_anos',
      'ask_como',
      'ask_donde',
      'ask_que',
      'ask_cuanto',
      'ask_cuando',
      'noun_bano',
      'noun_fiesta',
      'noun_ayuda',
      'greet_buenas_tardes',
      'greet_de_nada',
      'greet_hasta_luego',
      'greet_perdon',
      'adv_si',
      'adv_no',
      'adv_bien',
      'adv_mal',
      'adv_muy',
      'adv_tambien',
      'adv_aqui',
      'pron_yo',
      'pron_tu',
      'pron_el',
      'pron_ella',
      'pron_usted',
      'pron_nosotros',
      'pron_ustedes',
      'verb_hacer',
      'verb_ver',
      'verb_dormir',
      'verb_leer',
      'prep_a',
      'prep_de',
      'prep_en',
      'prep_con',
      'prep_para',
      'conj_y',
      'conj_o',
      'conj_pero',
      'noun_nombre',
      'noun_amigo',
      'noun_amiga',
      'noun_hombre',
      'noun_mujer',
      'noun_dia',
      'adj_bueno',
    ];
    for (final id in original87ItemIds) {
      expect(content.itemById(id), isNotNull, reason: id);
    }

    final qids = content.questions.map((q) => q.questionId).toSet();
    for (var i = 1; i <= 398; i++) {
      expect(qids, contains('q${i.toString().padLeft(3, '0')}'));
    }
  });

  test('すべての登録単語が重複なく登録され、単語単体問題を出題できる', () {
    final wordsLower = <String>{};
    for (final item in content.items) {
      expect(
        wordsLower.add(item.word.toLowerCase()),
        isTrue,
        reason: '${item.itemId}: ${item.word}',
      );
      expect(
        content.wordQuestionsFor(item.itemId),
        isNotEmpty,
        reason: '${item.itemId} (${item.word})',
      );
    }
  });
}
