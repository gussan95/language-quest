import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/distractor_generator.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/study_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

class _FailingSettingsStore implements StudySettingsStore {
  @override
  Future<StudySettings> load() async => const StudySettings();

  @override
  Future<bool> save(StudySettings settings) async => false;
}

void main() {
  final now = DateTime.utc(2026, 2, 1, 12);

  LearningItem verbItem(
    String id,
    String word,
    String meaningJa, {
    int level = 1,
    List<String>? forms,
  }) {
    return LearningItem(
      itemId: id,
      type: 'verb',
      word: word,
      meaningJa: meaningJa,
      difficultyLevel: level,
      forms: forms ?? [word],
    );
  }

  LearningItem nounItem(
    String id,
    String word,
    String meaningJa, {
    NounGender gender = NounGender.masculine,
    String article = 'el',
    int level = 1,
    List<String>? forms,
  }) {
    return LearningItem(
      itemId: id,
      type: 'noun',
      word: word,
      meaningJa: meaningJa,
      difficultyLevel: level,
      forms: forms ?? [word],
      gender: gender,
      article: article,
    );
  }

  test('[1][4] 低習熟度・未学習の同品詞が習得済み単語より優先して不正解候補に選ばれる', () {
    final target = verbItem('necesitar', 'necesitar', '必要とする');
    const highGreeting = LearningItem(
      itemId: 'hola',
      type: 'greeting',
      word: 'hola',
      meaningJa: 'こんにちは',
      forms: ['hola'],
    );
    final highVerb = verbItem('comer', 'comer', '食べる');
    final knownVerb = verbItem('beber', 'beber', '飲む');
    final lowVerb1 = verbItem('intentar', 'intentar', '試みる');
    final lowVerb2 = verbItem('conseguir', 'conseguir', '手に入れる');
    final unlearnedVerb = verbItem('permitir', 'permitir', '許す');

    final content = ContentRepository(
      items: [
        target,
        highGreeting,
        highVerb,
        knownVerb,
        lowVerb1,
        lowVerb2,
        unlearnedVerb,
      ],
      questions: [WordQuestionGenerator.generate(target)],
    );

    final progress = Progress(
      unlockedLevel: 1,
      states: {
        'hola': learnedState('hola',
            level: 8,
            stage: 14,
            nextReviewAt: now.add(const Duration(days: 90))),
        'comer': learnedState('comer',
            level: 7,
            stage: 10,
            nextReviewAt: now.add(const Duration(days: 3))),
        'beber': learnedState('beber',
            level: 8,
            stage: 14,
            nextReviewAt: now.add(const Duration(days: 90))),
        'intentar': learnedState('intentar',
            level: 1,
            stage: 0,
            nextReviewAt: now.add(const Duration(seconds: 15))),
        'conseguir': learnedState('conseguir',
            level: 2,
            stage: 1,
            nextReviewAt: now.add(const Duration(seconds: 30))),
      },
    );

    final options = DistractorGenerator.generateWordOptions(
      target: target,
      correctText: 'Necesitar',
      esToJa: false,
      content: content,
      progress: progress,
      random: Random(7),
    );

    expect(options.length, 4);
    expect(options, contains('Necesitar'));
    // 習得済み挨拶や高習熟動詞ではなく、低習熟＋未学習動詞が選ばれる
    expect(
      options.map((e) => e.toLowerCase()).toSet(),
      equals({'necesitar', 'intentar', 'conseguir', 'permitir'}),
    );
    expect(options.map((e) => e.toLowerCase()), isNot(contains('hola')));
    expect(options.map((e) => e.toLowerCase()), isNot(contains('comer')));
    expect(options.map((e) => e.toLowerCase()), isNot(contains('beber')));
  });

  test('[2][3] 未解放レベルと「出題しない」設定の単語は候補から除外される', () {
    final target = verbItem('querer', 'querer', '欲しい');
    final excludedVerb = verbItem('hablar', 'hablar', '話す');
    final lockedVerb = verbItem('vivir', 'vivir', '住む', level: 2);
    final allowed1 = verbItem('comer', 'comer', '食べる');
    final allowed2 = verbItem('beber', 'beber', '飲む');
    final allowed3 = verbItem('tener', 'tener', '持つ');

    final content = ContentRepository(
      items: [target, excludedVerb, lockedVerb, allowed1, allowed2, allowed3],
      questions: const [],
    );

    const progress = Progress(
      states: {},
      unlockedLevel: 1,
      excludedItemIds: {'hablar'},
    );

    for (var seed = 0; seed < 10; seed++) {
      final options = DistractorGenerator.generateWordOptions(
        target: target,
        correctText: 'Querer',
        esToJa: false,
        content: content,
        progress: progress,
        random: Random(seed),
      );
      final lowered = options.map((e) => e.toLowerCase()).toSet();
      expect(lowered, isNot(contains('hablar')));
      expect(lowered, isNot(contains('vivir')));
      expect(options.length, 4);
    }
  });

  test('[4] 低習熟候補が不足する場合のみ高習熟や異品詞へフォールバックし、最小候補数でも重複なし', () {
    final target = verbItem('querer', 'querer', '欲しい');
    final highVerb = verbItem('comer', 'comer', '食べる');
    final highNoun = nounItem('agua', 'agua', '水', article: 'el');

    final content = ContentRepository(
      items: [target, highVerb, highNoun],
      questions: const [],
    );
    final progress = Progress(
      unlockedLevel: 1,
      states: {
        'comer': learnedState('comer',
            level: 8,
            stage: 14,
            nextReviewAt: now.add(const Duration(days: 90))),
        'agua': learnedState('agua',
            level: 8,
            stage: 14,
            nextReviewAt: now.add(const Duration(days: 90))),
      },
    );

    final options = DistractorGenerator.generateWordOptions(
      target: target,
      correctText: 'Querer',
      esToJa: false,
      content: content,
      progress: progress,
      random: Random(1),
    );
    expect(options.map((e) => e.toLowerCase()).toSet(),
        equals({'querer', 'comer', 'agua'}));
  });

  test('[5] 同義語・許容別解・意味重なり・アクセント有無のみの重複候補を除外する', () {
    final target = verbItem('responder', 'responder', '返事をする、答える');
    final synonym = verbItem('contestar', 'contestar', '返事をする');
    const semanticOverlap = LearningItem(
      itemId: 'respuesta',
      type: 'noun',
      word: 'respuesta',
      meaningJa: '返事',
      forms: ['respuesta'],
    );
    final accentDuplicate = verbItem('respondér_dup', 'respondér', 'テスト');
    final other1 = verbItem('caminar', 'caminar', '歩く');
    final other2 = verbItem('correr', 'correr', '走る');
    final other3 = verbItem('dormir', 'dormir', '眠る');

    final content = ContentRepository(
      items: [
        target,
        synonym,
        semanticOverlap,
        accentDuplicate,
        other1,
        other2,
        other3,
      ],
      questions: const [],
    );

    final jaToEs = DistractorGenerator.generateWordOptions(
      target: target,
      correctText: 'Responder',
      esToJa: false,
      content: content,
      progress: Progress.empty,
      random: Random(2),
      forbiddenTexts: const {'Contestar', 'La respuesta'},
    );
    final normSet = jaToEs
        .map((s) => AnswerChecker.tokenize(s, foldAccents: true).join(' '))
        .toSet();
    expect(normSet, isNot(contains('contestar')));
    expect(normSet, isNot(contains('respuesta')));
    expect(normSet.length, jaToEs.length);
    expect(jaToEs.length, 4);

    // esToJa でも同義語と意味トークン重複が除外される
    final esToJa = DistractorGenerator.generateWordOptions(
      target: target,
      correctText: target.meaningJa,
      esToJa: true,
      content: content,
      progress: Progress.empty,
      random: Random(3),
    );
    expect(esToJa, isNot(contains('返事をする')));
    expect(esToJa, isNot(contains('返事')));
    expect(esToJa, contains('返事をする、答える'));
    expect(esToJa.length, 4);
  });

  test('[6][7] 文章内の動詞活用形と名詞性・数の整合を取った誤答候補を生成し、ランダム配置になる', () {
    final target = verbItem(
      'comer',
      'comer',
      '食べる',
      forms: ['comer', 'como', 'comes', 'come', 'comemos', 'comen'],
    );
    final verbA = verbItem(
      'beber',
      'beber',
      '飲む',
      forms: ['beber', 'bebo', 'bebes', 'bebe', 'bebemos', 'beben'],
    );
    final verbB = verbItem(
      'vivir',
      'vivir',
      '住む',
      forms: ['vivir', 'vivo', 'vives', 'vive', 'vivimos', 'viven'],
    );
    final verbC = verbItem(
      'tener',
      'tener',
      '持つ',
      forms: ['tener', 'tengo', 'tienes', 'tiene', 'tenemos', 'tienen'],
    );
    final content = ContentRepository(
      items: [target, verbA, verbB, verbC],
      questions: const [],
    );
    const q = Question(
      questionId: 'q_yo',
      promptJa: '私はパンを食べます。',
      answerEs: 'Yo como pan.',
      explanationJa: '',
      targetItemIds: ['comer'],
      targetWordForms: {
        'comer': ['como'],
      },
      sentenceLevel: 1,
    );

    final options = DistractorGenerator.generateTargetSlotOptions(
      question: q,
      target: target,
      correctForm: 'como',
      sentenceTokens: const ['Yo', 'como', 'pan'],
      content: content,
      progress: Progress.empty,
      random: Random(4),
    );
    expect(options.length, 4);
    expect(options, contains('como'));
    // 主語 Yo が明示されているため、同一動詞の別活用形（comes 等）も含め活用練習できる
    expect(
      options.where((o) => {'comes', 'come', 'comemos', 'comen'}.contains(o)),
      isNotEmpty,
    );

    // 配置位置のランダム性（複数シードで正解位置が変わる）
    final firstIndices = <int>{};
    for (var seed = 0; seed < 20; seed++) {
      final opts = DistractorGenerator.generateWordOptions(
        target: target,
        correctText: 'Comer',
        esToJa: false,
        content: content,
        progress: Progress.empty,
        random: Random(seed),
      );
      firstIndices.add(opts.indexOf('Comer'));
    }
    expect(firstIndices.length, greaterThan(1));
  });

  test('[7] 名詞の単数/複数と修飾語(形容詞)の性数が揃った誤答候補を優先する', () {
    const target = LearningItem(
      itemId: 'rojo',
      type: 'adjective',
      word: 'rojo',
      meaningJa: '赤い',
      forms: ['rojo', 'roja', 'rojos', 'rojas'],
    );
    const adjA = LearningItem(
      itemId: 'nuevo',
      type: 'adjective',
      word: 'nuevo',
      meaningJa: '新しい',
      forms: ['nuevo', 'nueva', 'nuevos', 'nuevas'],
    );
    const adjB = LearningItem(
      itemId: 'bueno',
      type: 'adjective',
      word: 'bueno',
      meaningJa: '良い',
      forms: ['bueno', 'buena', 'buenos', 'buenas'],
    );
    const adjC = LearningItem(
      itemId: 'blanco',
      type: 'adjective',
      word: 'blanco',
      meaningJa: '白い',
      forms: ['blanco', 'blanca', 'blancos', 'blancas'],
    );
    final content = ContentRepository(
      items: [target, adjA, adjB, adjC],
      questions: const [],
    );
    const q = Question(
      questionId: 'q_adj',
      promptJa: '赤いりんご。',
      answerEs: 'Manzana roja.',
      explanationJa: '',
      targetItemIds: ['rojo'],
      targetWordForms: {
        'rojo': ['roja'],
      },
      sentenceLevel: 1,
    );

    final options = DistractorGenerator.generateTargetSlotOptions(
      question: q,
      target: target,
      correctForm: 'roja',
      sentenceTokens: const ['Manzana', 'roja'],
      content: content,
      progress: Progress.empty,
      random: Random(1),
    );
    expect(options, containsAll(['roja', 'nueva', 'buena', 'blanca']));
  });

  test('[10] 学習モード設定の環境別初期値・永続化・学習データとの分離保存', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPreferencesStudySettingsStore();

    // モバイル端末の初期値は選択式
    final mobileService =
        await StudySettingsService.load(store, isMobile: true);
    expect(mobileService.mode, StudyMode.choice);
    expect(mobileService.autoAdvanceOnCorrect, isFalse);

    // PC・テスト環境の初期値は入力式
    final desktopService =
        await StudySettingsService.load(store, isMobile: false);
    expect(desktopService.mode, StudyMode.typing);

    // 設定を変更・保存し再ロードしても維持される
    expect(await mobileService.setMode(StudyMode.typing), isTrue);
    expect(await mobileService.setAutoAdvanceOnCorrect(true), isTrue);

    final reloaded = await StudySettingsService.load(store, isMobile: true);
    expect(reloaded.mode, StudyMode.typing);
    expect(reloaded.autoAdvanceOnCorrect, isTrue);

    // 保存先キーは Progress v1 と分離されている
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.containsKey(SharedPreferencesStudySettingsStore.storageKey),
      isTrue,
    );
    expect(prefs.containsKey('language_quest.progress.v1'), isFalse);

    // 保存失敗時にはメモリ状態を変更しない
    final failing = await StudySettingsService.load(
      _FailingSettingsStore(),
      isMobile: true,
    );
    expect(await failing.setMode(StudyMode.typing), isFalse);
    expect(failing.mode, StudyMode.choice);
  });
}
