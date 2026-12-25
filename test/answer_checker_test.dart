import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/models/question.dart';

void main() {
  const quieroBeberAgua = Question(
    questionId: 'q',
    promptJa: '水を飲みたいです。',
    answerEs: 'Quiero beber agua.',
    acceptedAnswers: ['Yo quiero beber agua.'],
    explanationJa: '',
    targetItemIds: ['verb_querer', 'verb_beber', 'noun_agua'],
    targetWordForms: {
      'verb_querer': ['quiero'],
      'verb_beber': ['beber'],
      'noun_agua': ['agua'],
    },
  );

  AnswerCheckResult check(Question q, String input) =>
      AnswerChecker.check(q, input);

  test('[3] 正しい文は全単語が正解', () {
    final r = check(quieroBeberAgua, 'Quiero beber agua.');
    expect(r.verdict, SentenceVerdict.correct);
    expect(r.itemResults.values, everyElement(isTrue));
  });

  test('[4] 大文字・小文字や句読点の違いは問わない', () {
    final r = check(quieroBeberAgua, '  quiero BEBER agua ');
    expect(r.verdict, SentenceVerdict.correct);
    const q = Question(
      questionId: 'q2',
      promptJa: '元気？',
      answerEs: '¿Cómo estás?',
      explanationJa: '',
      targetItemIds: ['ask_como', 'verb_estar'],
      targetWordForms: {
        'ask_como': ['cómo'],
        'verb_estar': ['estás'],
      },
    );
    expect(check(q, 'Cómo estás').verdict, SentenceVerdict.correct);
  });

  test('アクセント記号の抜けは正解扱いにして注意を表示する', () {
    const q = Question(
      questionId: 'q2',
      promptJa: '元気？',
      answerEs: '¿Cómo estás?',
      explanationJa: '',
      targetItemIds: ['ask_como'],
      targetWordForms: {
        'ask_como': ['cómo'],
      },
    );
    final r = check(q, 'como estas?');
    expect(r.verdict, SentenceVerdict.correct);
    expect(r.accentDiffers, isTrue);
    expect(check(q, '¿Cómo estás?').accentDiffers, isFalse);
  });

  test('[5] 登録済みの別解は正解', () {
    final r = check(quieroBeberAgua, 'Yo quiero beber agua');
    expect(r.verdict, SentenceVerdict.correct);
  });

  test('[3][6] 単語ごとに評価する（agua の代わりに leche）', () {
    final r = check(quieroBeberAgua, 'Quiero beber leche.');
    expect(r.verdict, SentenceVerdict.incorrect);
    expect(r.itemResults['verb_querer'], isTrue);
    expect(r.itemResults['verb_beber'], isTrue);
    expect(r.itemResults['noun_agua'], isFalse);
  });

  test('動詞の活用が違えばその単語は不正解', () {
    final r = check(quieroBeberAgua, 'Querer beber agua.');
    expect(r.itemResults['verb_querer'], isFalse);
    expect(r.itemResults['verb_beber'], isTrue);
  });

  test('単語は合っていても語順などが違えば文全体は正解にしない', () {
    final r = check(quieroBeberAgua, 'Agua quiero beber.');
    expect(r.allItemsCorrect, isTrue);
    expect(r.exactMatch, isFalse);
    expect(r.verdict, SentenceVerdict.wordsCorrectSentenceDiffers);
  });

  test('冠詞が違う場合も文全体は正解にしない', () {
    const q = Question(
      questionId: 'q3',
      promptJa: 'コーヒーが1杯欲しいです。',
      answerEs: 'Quiero un café.',
      explanationJa: '',
      targetItemIds: ['verb_querer', 'noun_cafe'],
      targetWordForms: {
        'verb_querer': ['quiero'],
        'noun_cafe': ['café'],
      },
    );
    final r = check(q, 'Quiero el café');
    expect(r.verdict, SentenceVerdict.wordsCorrectSentenceDiffers);
  });

  test('複数語の語形（buenos días）も判定できる', () {
    const q = Question(
      questionId: 'q4',
      promptJa: 'おはよう、マリア。',
      answerEs: 'Buenos días, María.',
      explanationJa: '',
      targetItemIds: ['greet_buenos_dias'],
      targetWordForms: {
        'greet_buenos_dias': ['buenos días'],
      },
    );
    expect(check(q, 'buenos dias maria').verdict, SentenceVerdict.correct);
    expect(check(q, 'buenas dias maria').itemResults['greet_buenos_dias'],
        isFalse);
  });

  test('空の入力はすべて不正解', () {
    final r = check(quieroBeberAgua, '');
    expect(r.itemResults.values, everyElement(isFalse));
  });

  group('ñ と n の扱い（仕様8・9：キーボード入力は省略許容・文字選択式は厳密判定）', () {
    const tengoAnos = Question(
      questionId: 'q_anos',
      promptJa: '私は30歳です。',
      answerEs: 'Tengo treinta años.',
      acceptedAnswers: ['Yo tengo treinta años.'],
      explanationJa: '',
      targetItemIds: ['verb_tener', 'intro_tener_anos'],
      targetWordForms: {
        'verb_tener': ['tengo'],
        'intro_tener_anos': ['años'],
      },
    );

    test('「años」は正解', () {
      final r = check(tengoAnos, 'tengo treinta años');
      expect(r.verdict, SentenceVerdict.correct);
      expect(r.accentDiffers, isFalse);
      expect(r.itemResults['intro_tener_anos'], isTrue);
    });

    test('キーボード入力の「anos」は省略許容で正解（正式スペル案内あり）、厳密判定では不正解', () {
      final r = check(tengoAnos, 'Tengo treinta anos.');
      expect(r.exactMatch, isTrue);
      expect(r.specialCharOmitted, isTrue);
      expect(r.omittedSpecialChars, contains('ñ'));

      final strict = AnswerChecker.check(
        tengoAnos,
        'Tengo treinta anos.',
        allowSpecialCharOmission: false,
      );
      expect(strict.exactMatch, isFalse);
      expect(strict.verdict, SentenceVerdict.incorrect);
      expect(strict.itemResults['intro_tener_anos'], isFalse);
      expect(strict.itemResults['verb_tener'], isTrue);
    });

    test('mañana / español：キーボード入力は省略許容、厳密判定では ñ と n を区別', () {
      const q = Question(
        questionId: 'q_manana',
        promptJa: '明日。',
        answerEs: 'Mañana.',
        explanationJa: '',
        targetItemIds: ['adv_manana'],
        targetWordForms: {
          'adv_manana': ['mañana'],
        },
      );
      expect(check(q, 'mañana').verdict, SentenceVerdict.correct);
      final looseManana = check(q, 'manana');
      expect(looseManana.verdict, SentenceVerdict.correct);
      expect(looseManana.specialCharOmitted, isTrue);
      expect(
        AnswerChecker.check(q, 'manana', allowSpecialCharOmission: false)
            .itemResults['adv_manana'],
        isFalse,
      );
      const esp = Question(
        questionId: 'q_esp',
        promptJa: 'スペイン語。',
        answerEs: 'Español.',
        explanationJa: '',
        targetItemIds: ['lang_espanol'],
        targetWordForms: {
          'lang_espanol': ['español'],
        },
      );
      final looseEsp = check(esp, 'espanol');
      expect(looseEsp.verdict, SentenceVerdict.correct);
      expect(looseEsp.specialCharOmitted, isTrue);
      expect(
        AnswerChecker.check(esp, 'espanol', allowSpecialCharOmission: false)
            .verdict,
        SentenceVerdict.incorrect,
      );
      expect(check(esp, 'ESPAÑOL').verdict, SentenceVerdict.correct);
    });

    test('アクセント記号の抜けは正解＋注意（正式スペル表示）のまま', () {
      final r = check(tengoAnos, 'Tengo treinta años');
      expect(r.verdict, SentenceVerdict.correct);
      const q = Question(
        questionId: 'q_estacion',
        promptJa: '駅。',
        answerEs: 'La estación.',
        explanationJa: '',
        targetItemIds: ['noun_estacion'],
        targetWordForms: {
          'noun_estacion': ['estación'],
        },
      );
      final loose = check(q, 'la estacion');
      expect(loose.verdict, SentenceVerdict.correct);
      expect(loose.accentDiffers, isTrue);
      expect(loose.specialCharOmitted, isTrue);
    });
  });

  group('Unicode 結合文字（NFD）の正規化', () {
    test('NFD 入力でも単語が分断されず、NFC と同じ正解・アクセント一致として扱う', () {
      const q = Question(
        questionId: 'q_nfd',
        promptJa: 'おはよう、コーヒーはいかが？',
        answerEs: '¿Cómo estás? Café mañana.',
        explanationJa: '',
        targetItemIds: ['ask_como', 'verb_estar', 'noun_cafe', 'adv_manana'],
        targetWordForms: {
          'ask_como': ['cómo'],
          'verb_estar': ['estás'],
          'noun_cafe': ['café'],
          'adv_manana': ['mañana'],
        },
      );
      // すべて NFD 分解形式（基底文字 + \u0301 / \u0303）
      const nfdInput = '¿Co\u0301mo esta\u0301s? Cafe\u0301 man\u0303ana.';
      final r = check(q, nfdInput);
      expect(r.verdict, SentenceVerdict.correct);
      expect(r.accentDiffers, isFalse);
      expect(r.itemResults.values, everyElement(isTrue));
    });

    test('NFD であっても厳密判定では n と ñ（n+U+0303）が区別される', () {
      const q = Question(
        questionId: 'q_manana_nfd',
        promptJa: '明日。',
        answerEs: 'Mañana.',
        explanationJa: '',
        targetItemIds: ['adv_manana'],
        targetWordForms: {
          'adv_manana': ['mañana'],
        },
      );
      expect(
        AnswerChecker.check(q, 'man\u0303ana', allowSpecialCharOmission: false)
            .verdict,
        SentenceVerdict.correct,
      );
      expect(
        AnswerChecker.check(q, 'manana', allowSpecialCharOmission: false)
            .verdict,
        SentenceVerdict.incorrect,
      );
    });
  });
}
