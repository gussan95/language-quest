import 'dart:math';

import '../data/content_repository.dart';
import '../models/learning_item.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'morphology_engine.dart';
import 'srs_rules.dart';

/// 動詞の活用形（人称・原形）の分類。
enum VerbFormKind {
  infinitive,
  yo,
  tu,
  elEllaUd,
  nosotros,
  ellosUds,
}

/// 名詞・形容詞・指示詞の性・数の分類。
enum GenderNumberKind {
  mascSg,
  femSg,
  mascPl,
  femPl,
  invarSg,
  invarPl,
}

/// 既存の SRS 定着段階・品詞・語形（forms）を使って不正解候補を生成する。
///
/// 候補の優先順位：
/// 1. 同品詞・低定着段階（未学習・学習途中・初回復習待ち・段階1〜4・即復習）
/// 2. 同品詞のその他（段階5〜14 → 段階15）
/// 3. 異品詞・低定着段階
/// 4. その他有効な単語
class DistractorGenerator {
  DistractorGenerator._();

  static const int defaultOptionCount = 4;

  static const Set<String> _subjectPronouns = {
    'yo',
    'tú',
    'él',
    'ella',
    'usted',
    'nosotros',
    'ustedes',
    'ellos',
    'ellas',
  };

  static const Set<String> _objectPronouns = {
    'me',
    'te',
    'se',
    'lo',
    'la',
    'le',
    'nos',
    'les',
  };

  static const Set<String> _possessiveDeterminers = {
    'mi',
    'tu',
    'su',
    'nuestro',
  };

  static const Set<String> _demonstrativeDeterminers = {
    'este',
    'ese',
    'aquel',
  };

  /// 同義・類義語（単語問題および単一表現置換時の誤答排除に使う）
  static const List<Set<String>> _synonymWordGroups = [
    {'responder', 'contestar'},
    {'conversar', 'charlar'},
    {'carro', 'coche', 'auto'},
    {'manejar', 'conducir'},
    {'plátano', 'banana'},
    {'celular', 'teléfono'},
    {'empezar', 'comenzar'},
    {'cuarto', 'habitación'},
    {'forma', 'manera'},
    {'tipo', 'clase'},
    {'saber', 'conocer'},
    {'beber', 'tomar'},
    {'mirar', 'ver'},
    {'pensar', 'creer'},
    {'después', 'luego'},
    {'todavía', 'aún'},
    {'feliz', 'contento'},
    {'bonito', 'limpio'},
    {'hola', 'buenas tardes'},
    {'perdón', 'lo siento'},
    {'ser', 'estar'},
    {'tú', 'usted'},
  ];

  static const Set<String> _gustarTypeVerbs = {
    'gustar',
    'encantar',
    'importar',
    'interesar',
    'molestar',
    'costar',
    'ocurrir',
    'resultar',
  };

  static const Map<String, VerbFormKind> _irregularVerbForms = {
    'soy': VerbFormKind.yo,
    'estoy': VerbFormKind.yo,
    'voy': VerbFormKind.yo,
    'doy': VerbFormKind.yo,
    'sé': VerbFormKind.yo,
    'veo': VerbFormKind.yo,
    'oigo': VerbFormKind.yo,
    'eres': VerbFormKind.tu,
    'estás': VerbFormKind.tu,
    'vas': VerbFormKind.tu,
    'das': VerbFormKind.tu,
    'ves': VerbFormKind.tu,
    'oyes': VerbFormKind.tu,
    'es': VerbFormKind.elEllaUd,
    'está': VerbFormKind.elEllaUd,
    'va': VerbFormKind.elEllaUd,
    'da': VerbFormKind.elEllaUd,
    've': VerbFormKind.elEllaUd,
    'oye': VerbFormKind.elEllaUd,
    'hay': VerbFormKind.elEllaUd,
    'somos': VerbFormKind.nosotros,
    'estamos': VerbFormKind.nosotros,
    'vamos': VerbFormKind.nosotros,
    'damos': VerbFormKind.nosotros,
    'vemos': VerbFormKind.nosotros,
    'oímos': VerbFormKind.nosotros,
    'son': VerbFormKind.ellosUds,
    'están': VerbFormKind.ellosUds,
    'van': VerbFormKind.ellosUds,
    'dan': VerbFormKind.ellosUds,
    'ven': VerbFormKind.ellosUds,
    'oyen': VerbFormKind.ellosUds,
  };

  /// 非ターゲット補助語（GLOSSARY 語）の候補テーブル
  static const List<List<String>> _helperGroups = [
    ['el', 'la', 'los', 'las'],
    ['un', 'una', 'unos', 'unas'],
    ['al', 'a la', 'a los', 'a las'],
    ['del', 'de la', 'de los', 'de las'],
    ['mucho', 'poco', 'más', 'tan'],
    ['mucha', 'poca', 'más', 'toda'],
    ['muchos', 'pocos', 'todos', 'varios'],
    ['muchas', 'pocas', 'todas', 'unas'],
    ['dos', 'tres', 'cuatro', 'cinco'],
    ['seis', 'siete', 'ocho', 'nueve'],
    ['diez', 'once', 'doce', 'quince'],
    ['veinte', 'veinticinco', 'treinta', 'cincuenta'],
    ['cien', 'mil', 'diez', 'cincuenta'],
    ['mí', 'ti', 'él', 'ella'],
    ['conmigo', 'contigo', 'solo', 'juntos'],
    ['buen', 'mal', 'gran', 'primer'],
    ['próximo', 'último', 'nuevo', 'mismo'],
    ['próxima', 'última', 'nueva', 'misma'],
    ['juntos', 'juntas', 'solos', 'todos'],
    ['mejor', 'peor', 'mayor', 'menor'],
    ['mejores', 'peores', 'mayores', 'menores'],
    ['primero', 'luego', 'después', 'antes'],
    ['diferente', 'igual', 'nuevo', 'mismo'],
    ['cuando', 'porque', 'aunque', 'mientras'],
    ['adónde', 'dónde', 'cuándo', 'cómo'],
    ['inglés', 'español', 'japonés', 'francés'],
    ['japonés', 'español', 'inglés', 'mexicano'],
    ['fútbol', 'deporte', 'música', 'tenis'],
    ['medicina', 'agua', 'comida', 'leche'],
    ['pelota', 'mesa', 'silla', 'llave'],
    ['plato', 'vaso', 'taza', 'cuchara'],
    ['platos', 'vasos', 'tazas', 'mesas'],
    ['vaso', 'taza', 'plato', 'botella'],
    ['taza', 'vaso', 'plato', 'cuchara'],
    ['pesos', 'dólares', 'euros', 'dinero'],
    ['dólares', 'pesos', 'euros', 'efectivo'],
  ];

  /// 動詞の活用形（原形 / 1sg / 2sg / 3sg / 1pl / 3pl）を既存 forms から判定する。
  static VerbFormKind classifyVerbForm(LearningItem item, String form) {
    final f = form.trim().toLowerCase();
    final w = item.word.trim().toLowerCase();
    if (f == w) {
      return VerbFormKind.infinitive;
    }
    if (!f.contains(' ') &&
        w.endsWith('se') &&
        (f.endsWith('me') ||
            f.endsWith('te') ||
            f.endsWith('se') ||
            f.endsWith('nos'))) {
      return VerbFormKind.infinitive;
    }
    if (f.startsWith('me ')) {
      return VerbFormKind.yo;
    }
    if (f.startsWith('te ')) {
      return VerbFormKind.tu;
    }
    if (f.startsWith('nos ')) {
      return VerbFormKind.nosotros;
    }
    if (f.startsWith('se ')) {
      return f.endsWith('n') ? VerbFormKind.ellosUds : VerbFormKind.elEllaUd;
    }
    final irr = _irregularVerbForms[f];
    if (irr != null) {
      return irr;
    }
    if (f.endsWith('mos')) {
      return VerbFormKind.nosotros;
    }
    if (_gustarTypeVerbs.contains(w)) {
      return f.endsWith('n') ? VerbFormKind.ellosUds : VerbFormKind.elEllaUd;
    }
    if (f.endsWith('n')) {
      return VerbFormKind.ellosUds;
    }
    final idx = item.forms.indexWhere((e) => e.toLowerCase() == f);
    if (idx == 0) {
      return VerbFormKind.yo;
    }
    if (idx == 1) {
      return VerbFormKind.tu;
    }
    if (idx == 2) {
      return VerbFormKind.elEllaUd;
    }
    if (f.endsWith('s')) {
      return VerbFormKind.tu;
    }
    if (f.endsWith('o') || f.endsWith('oy')) {
      return VerbFormKind.yo;
    }
    return VerbFormKind.elEllaUd;
  }

  /// 語の性・数を推定する（名詞・形容詞・指示詞用）。
  static GenderNumberKind classifyGenderNumber(
    String form, {
    NounGender? nounGender,
    NounInfo? nounInfo,
  }) {
    final f = form.trim().toLowerCase();
    final isPl = nounInfo != null
        ? nounInfo.isPluralForm(form)
        : (f.endsWith('s') &&
            !const {
              'lunes',
              'martes',
              'miércoles',
              'jueves',
              'viernes',
              'cumpleaños',
              'este',
              'ese',
              'menos',
              'más',
              'país',
              'autobús',
              'mes',
              'vez',
            }.contains(f));
    if (nounGender == NounGender.masculine) {
      return isPl ? GenderNumberKind.mascPl : GenderNumberKind.mascSg;
    }
    if (nounGender == NounGender.feminine) {
      return isPl ? GenderNumberKind.femPl : GenderNumberKind.femSg;
    }
    if (f.endsWith('as')) {
      return GenderNumberKind.femPl;
    }
    if (f.endsWith('os')) {
      return GenderNumberKind.mascPl;
    }
    if (f.endsWith('a') && !const {'cada', 'este', 'ese'}.contains(f)) {
      return GenderNumberKind.femSg;
    }
    if (f.endsWith('o') || f == 'este' || f == 'ese' || f == 'aquel') {
      return GenderNumberKind.mascSg;
    }
    return isPl ? GenderNumberKind.invarPl : GenderNumberKind.invarSg;
  }

  /// 日本語訳から括弧内の注釈を除いた中核の意味トークン集合を取り出す。
  static Set<String> meaningTokens(String meaningJa) {
    final stripped = meaningJa
        .replaceAll(RegExp(r'（[^）]*）'), '')
        .replaceAll(RegExp(r'\([^)]*\)'), '');
    return stripped
        .split(RegExp(r'[／・,、]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  /// 2つの学習アイテムが意味的に重複・同義（単語単体問題の別解になり得る）か。
  static bool areSemanticallyOverlapping(LearningItem a, LearningItem b) {
    if (a.itemId == b.itemId) {
      return true;
    }
    final wa = a.word.trim().toLowerCase();
    final wb = b.word.trim().toLowerCase();
    for (final group in _synonymWordGroups) {
      if (group.contains(wa) && group.contains(wb)) {
        return true;
      }
    }
    final ma = meaningTokens(a.meaningJa);
    final mb = meaningTokens(b.meaningJa);
    return ma.intersection(mb).isNotEmpty;
  }

  /// 単語単体問題用の選択肢を生成する（双方向：jaToEs / esToJa）。
  static List<String> generateWordOptions({
    required LearningItem target,
    required String correctText,
    required bool esToJa,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    Set<String> forbiddenTexts = const {},
    bool includeDefiniteArticleForNouns = false,
    int maxOptions = defaultOptionCount,
  }) {
    final playerLevel = progress.unlockedLevel;
    final normCorrect = _normalizeOption(correctText);
    final normForbidden = {
      normCorrect,
      for (final f in forbiddenTexts) _normalizeOption(f),
    };
    final usedNorm = <String>{...normForbidden};
    final distractors = <String>[];

    final candidates = content.items.where((cand) {
      if (cand.itemId == target.itemId) {
        return false;
      }
      if (progress.isExcluded(cand.itemId)) {
        return false;
      }
      if (cand.difficultyLevel > playerLevel) {
        return false;
      }
      if (areSemanticallyOverlapping(target, cand)) {
        return false;
      }
      return true;
    }).toList();

    String textFor(LearningItem item) {
      if (esToJa) {
        return item.quizMeaningJa;
      }
      final w = includeDefiniteArticleForNouns &&
              MorphologyEngine.requiresDefiniteArticle(item)
          ? MorphologyEngine.definiteNounDisplay(item)
          : item.word.trim();
      return _matchInitialCase(correctText, w);
    }

    final sameType = candidates.where((c) => _sameSubType(target, c)).toList();
    final sameBroadType = candidates
        .where((c) => c.type == target.type && !_sameSubType(target, c))
        .toList();
    final otherType = candidates.where((c) => c.type != target.type).toList();

    final orderedGroups = [
      // 1. 同品詞・低定着段階
      _selectByRetentionStage(sameType, progress, random, onlyLow: true),
      // 1b. 同じ広い品詞・低定着段階（サブタイプ内で足りないとき）
      _selectByRetentionStage(sameBroadType, progress, random, onlyLow: true),
      // 2. 同品詞のその他（中期〜長期）
      _selectByRetentionStage(sameType, progress, random, onlyLow: false),
      _selectByRetentionStage(sameBroadType, progress, random, onlyLow: false),
      // 3. 異品詞・低定着段階
      _selectByRetentionStage(otherType, progress, random, onlyLow: true),
      // 4. その他有効な単語
      _selectByRetentionStage(otherType, progress, random, onlyLow: false),
    ];

    for (final group in orderedGroups) {
      for (final cand in group) {
        if (distractors.length >= maxOptions - 1) {
          break;
        }
        final optionText = textFor(cand);
        final norm = _normalizeOption(optionText);
        if (norm.isEmpty || usedNorm.contains(norm)) {
          continue;
        }
        usedNorm.add(norm);
        distractors.add(optionText);
      }
      if (distractors.length >= maxOptions - 1) {
        break;
      }
    }

    final result = [correctText, ...distractors]..shuffle(random);
    return List.unmodifiable(result);
  }

  /// 文章中の「学習対象スロット」の選択肢を生成する。
  static List<String> generateTargetSlotOptions({
    required Question question,
    required LearningItem target,
    required String correctForm,
    required List<String> sentenceTokens,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    Set<String> forbiddenTexts = const {},
    int? precedingNounArticleIsMasc,
    bool? precedingNounIsPlural,
    bool Function(String candidateText)? makesExactAnswer,
    int maxOptions = defaultOptionCount,
  }) {
    final playerLevel = progress.unlockedLevel;
    final usedNorm = <String>{
      _normalizeOption(correctForm),
      for (final f in forbiddenTexts) _normalizeOption(f),
    };
    final distractors = <String>[];

    bool tryAdd(String rawText) {
      if (distractors.length >= maxOptions - 1) {
        return true;
      }
      final candidate = _matchInitialCase(correctForm, rawText);
      final norm = _normalizeOption(candidate);
      if (norm.isEmpty || usedNorm.contains(norm)) {
        return false;
      }
      if (makesExactAnswer != null && makesExactAnswer(candidate)) {
        return false;
      }
      usedNorm.add(norm);
      distractors.add(candidate);
      return distractors.length >= maxOptions - 1;
    }

    // 動詞の活用を問う出題判定（主語代名詞があり、他活用形が2つ以上取れる場合）
    final isVerb = target.type == 'verb';
    final targetVerbKind =
        isVerb ? classifyVerbForm(target, correctForm) : null;
    final hasExplicitSubject = sentenceTokens.any(
      (t) => _subjectPronouns.contains(t.toLowerCase()),
    );
    final sameVerbAlts = isVerb && targetVerbKind != VerbFormKind.infinitive
        ? _otherConjugationsOfSameVerb(target, correctForm)
        : const <String>[];

    final preferConjugationQuiz = isVerb &&
        targetVerbKind != VerbFormKind.infinitive &&
        hasExplicitSubject &&
        sameVerbAlts.length >= 2;

    if (preferConjugationQuiz) {
      final shuffled = List<String>.of(sameVerbAlts)..shuffle(random);
      for (final form in shuffled) {
        if (tryAdd(form)) {
          break;
        }
      }
    }

    // 他アイテム候補を集める（除外条件チェック）
    final isMultiWordTarget = correctForm.trim().contains(' ');
    final candidates = content.items.where((cand) {
      if (cand.itemId == target.itemId) {
        return false;
      }
      if (progress.isExcluded(cand.itemId)) {
        return false;
      }
      if (cand.difficultyLevel > playerLevel) {
        return false;
      }
      if (_isStrictSentenceSynonym(target, cand)) {
        return false;
      }
      return true;
    }).toList();

    final sameSub = candidates.where((c) => _sameSubType(target, c)).toList();
    final sameTypeOtherSub = candidates
        .where((c) => c.type == target.type && !_sameSubType(target, c))
        .toList();
    final otherTypes = candidates.where((c) => c.type != target.type).toList();

    // 各候補アイテムから、現在のスロットに最も自然にはまる語形を選ぶ
    String? pickFormForCandidate(
      LearningItem cand, {
      required bool strictGrammarMatch,
    }) {
      if (isVerb && targetVerbKind != null) {
        return _matchingVerbForm(
          cand,
          targetVerbKind,
          isReflexiveTarget: target.word.endsWith('se') ||
              correctForm.toLowerCase().contains(' '),
          strict: strictGrammarMatch,
        );
      }
      if (target.type == 'adjective' || target.type == 'determiner') {
        return _matchingAdjectiveOrDetForm(
          cand,
          correctForm,
          strict: strictGrammarMatch,
        );
      }
      if (target.type == 'noun') {
        return _matchingNounForm(
          cand,
          correctForm,
          targetNoun: target.noun,
          strict: strictGrammarMatch,
        );
      }
      if (isMultiWordTarget && cand.type == target.type) {
        return cand.forms.isNotEmpty ? cand.forms.first : cand.word;
      }
      return cand.word;
    }

    void fillFrom(List<LearningItem> list,
        {required bool onlyLow, required bool strictGrammar}) {
      if (distractors.length >= maxOptions - 1) {
        return;
      }
      final ordered =
          _selectByRetentionStage(list, progress, random, onlyLow: onlyLow);
      for (final cand in ordered) {
        final form =
            pickFormForCandidate(cand, strictGrammarMatch: strictGrammar);
        if (form == null) {
          continue;
        }
        // 名詞の性・数（直前冠詞がある場合）になるべく揃える
        if (strictGrammar &&
            target.type == 'noun' &&
            precedingNounArticleIsMasc != null &&
            cand.noun != null) {
          final candMasc = cand.noun!.gender == NounGender.masculine;
          if (candMasc != (precedingNounArticleIsMasc == 1)) {
            continue;
          }
        }
        if (tryAdd(form)) {
          return;
        }
      }
    }

    // 1. 同サブ品詞・低習熟（文法一致）
    fillFrom(sameSub, onlyLow: true, strictGrammar: true);
    // 2. 同品詞・低習熟（活用・性数の厳密一致をやや緩める）
    fillFrom(sameSub, onlyLow: true, strictGrammar: false);
    fillFrom(sameTypeOtherSub, onlyLow: true, strictGrammar: false);
    // 3. まだ足りなければ、同動詞の別活用形（6.2 のフォールバックとしても優秀）
    if (isVerb && !preferConjugationQuiz && sameVerbAlts.isNotEmpty) {
      final shuffled = List<String>.of(sameVerbAlts)..shuffle(random);
      for (final form in shuffled) {
        if (tryAdd(form)) {
          break;
        }
      }
    }
    // 4. 同品詞のその他（中・高習熟）
    fillFrom(sameSub, onlyLow: false, strictGrammar: true);
    fillFrom(sameSub, onlyLow: false, strictGrammar: false);
    fillFrom(sameTypeOtherSub, onlyLow: false, strictGrammar: false);
    // 5. 異品詞・低習熟
    fillFrom(otherTypes, onlyLow: true, strictGrammar: false);
    // 6. その他すべて
    fillFrom(otherTypes, onlyLow: false, strictGrammar: false);

    final options = [correctForm, ...distractors]..shuffle(random);
    return List.unmodifiable(options);
  }

  /// 冠詞または補助語スロット（GLOSSARY 等）の選択肢を生成する。
  static List<String> generateHelperSlotOptions({
    required String correctToken,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    Set<String> forbiddenTexts = const {},
    bool Function(String candidateText)? makesExactAnswer,
    int maxOptions = defaultOptionCount,
  }) {
    final normCorrect = _normalizeOption(correctToken);
    final usedNorm = <String>{
      normCorrect,
      for (final f in forbiddenTexts) _normalizeOption(f),
    };
    final distractors = <String>[];

    bool tryAdd(String raw) {
      if (distractors.length >= maxOptions - 1) {
        return true;
      }
      final styled = _matchInitialCase(correctToken, raw);
      final norm = _normalizeOption(styled);
      if (norm.isEmpty || usedNorm.contains(norm)) {
        return false;
      }
      if (makesExactAnswer != null && makesExactAnswer(styled)) {
        return false;
      }
      usedNorm.add(norm);
      distractors.add(styled);
      return distractors.length >= maxOptions - 1;
    }

    for (final group in _helperGroups) {
      if (group.any((g) => _normalizeOption(g) == normCorrect)) {
        final shuffled = group
            .where((g) => _normalizeOption(g) != normCorrect)
            .toList()
          ..shuffle(random);
        for (final g in shuffled) {
          if (tryAdd(g)) {
            break;
          }
        }
        break;
      }
    }

    // グループ外や足りない場合は、解放済みかつ低習熟の一般単語から補う
    if (distractors.length < maxOptions - 1) {
      final fallbackPool = content.items
          .where((item) =>
              !progress.isExcluded(item.itemId) &&
              item.difficultyLevel <= progress.unlockedLevel &&
              !item.word.contains(' '))
          .toList();
      final low = _selectByRetentionStage(fallbackPool, progress, random,
          onlyLow: true);
      final rest = _selectByRetentionStage(fallbackPool, progress, random,
          onlyLow: false);
      for (final cand in [...low, ...rest]) {
        if (tryAdd(cand.word)) {
          break;
        }
      }
    }

    final options = [correctToken, ...distractors]..shuffle(random);
    return List.unmodifiable(options);
  }

  /// 活用形・品詞変化問題用の選択肢を生成する（同一単語の他活用・他変化形を最優先する）。
  static List<String> generateFormOptions({
    required LearningItem target,
    required String correctText,
    required List<String> preferredSameWordForms,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    bool reverseEsToJa = false,
    Set<String> forbiddenTexts = const {},
    int maxOptions = defaultOptionCount,
  }) {
    String normKey(String s) =>
        reverseEsToJa ? s.trim().toLowerCase() : _normalizeOption(s);

    final used = <String>{
      normKey(correctText),
      for (final f in forbiddenTexts) normKey(f),
    };
    final distractors = <String>[];

    bool tryAdd(String raw) {
      if (distractors.length >= maxOptions - 1) {
        return true;
      }
      final k = normKey(raw);
      if (k.isEmpty || used.contains(k)) {
        return false;
      }
      used.add(k);
      distractors.add(raw);
      return distractors.length >= maxOptions - 1;
    }

    final preferred = List<String>.of(preferredSameWordForms)..shuffle(random);
    for (final form in preferred) {
      if (tryAdd(form)) {
        break;
      }
    }

    // 同単語の変化形が3個に満たない場合（不変形容詞・gustar型・haber など）は
    // 同じ品詞の低定着段階単語から補完する（不自然な造語は作らない）。
    if (distractors.length < maxOptions - 1) {
      final fallback = generateWordOptions(
        target: target,
        correctText: correctText,
        esToJa: reverseEsToJa,
        content: content,
        progress: progress,
        random: random,
        forbiddenTexts: forbiddenTexts,
        maxOptions: maxOptions,
      );
      for (final opt in fallback) {
        if (tryAdd(opt)) {
          break;
        }
      }
    }

    final result = [correctText, ...distractors]..shuffle(random);
    return List.unmodifiable(result);
  }

  /// 低定着段階群（未学習・学習途中・初回復習待ち・短期定着・即復習）
  /// または中・高定着段階群（段階5〜15）を返す。
  static List<LearningItem> _selectByRetentionStage(
    List<LearningItem> pool,
    Progress progress,
    Random random, {
    required bool onlyLow,
  }) {
    if (onlyLow) {
      final learningLow = <LearningItem>[];
      final unlearned = <LearningItem>[];
      for (final item in pool) {
        final s = progress.stateFor(item.itemId);
        if (!s.learned) {
          unlearned.add(item);
        } else if (s.inImmediateQueue ||
            !s.isSrsStarted ||
            s.reviewStage < SrsRules.sentenceMinStage) {
          learningLow.add(item);
        }
      }
      learningLow.shuffle(random);
      learningLow.sort((a, b) => progress
          .stateFor(a.itemId)
          .reviewStage
          .compareTo(progress.stateFor(b.itemId).reviewStage));
      unlearned.shuffle(random);

      // 未学習だけに偏らないよう、学習中低定着段階を優先的に混ぜつつ両方から選ぶ
      if (learningLow.isEmpty) {
        return unlearned;
      }
      if (unlearned.isEmpty) {
        return learningLow;
      }
      final mixed = <LearningItem>[];
      var li = 0;
      var ui = 0;
      while (li < learningLow.length || ui < unlearned.length) {
        for (var k = 0; k < 2 && li < learningLow.length; k++) {
          mixed.add(learningLow[li++]);
        }
        if (ui < unlearned.length) {
          mixed.add(unlearned[ui++]);
        }
      }
      return mixed;
    }

    final mid = <LearningItem>[];
    final high = <LearningItem>[];
    for (final item in pool) {
      final s = progress.stateFor(item.itemId);
      if (!s.isSrsStarted) {
        continue;
      }
      if (SrsRules.isMaxed(s)) {
        high.add(item);
      } else if (!s.inImmediateQueue &&
          s.reviewStage >= SrsRules.sentenceMinStage) {
        mid.add(item);
      }
    }
    mid.shuffle(random);
    mid.sort((a, b) => progress
        .stateFor(a.itemId)
        .reviewStage
        .compareTo(progress.stateFor(b.itemId).reviewStage));
    high.shuffle(random);
    return [...mid, ...high];
  }

  static bool _sameSubType(LearningItem a, LearningItem b) {
    if (a.type != b.type) {
      return false;
    }
    if (a.type == 'pronoun') {
      return _pronounGroup(a.word) == _pronounGroup(b.word);
    }
    if (a.type == 'determiner') {
      return _determinerGroup(a.word) == _determinerGroup(b.word);
    }
    return true;
  }

  static int _pronounGroup(String word) {
    final w = word.toLowerCase();
    if (_subjectPronouns.contains(w)) return 0;
    if (_objectPronouns.contains(w)) return 1;
    return 2;
  }

  static int _determinerGroup(String word) {
    final w = word.toLowerCase();
    if (_possessiveDeterminers.contains(w)) return 0;
    if (_demonstrativeDeterminers.contains(w)) return 1;
    return 2;
  }

  static bool _isStrictSentenceSynonym(LearningItem a, LearningItem b) {
    final wa = a.word.trim().toLowerCase();
    final wb = b.word.trim().toLowerCase();
    const strictPairs = [
      {'carro', 'coche', 'auto'},
      {'manejar', 'conducir'},
      {'plátano', 'banana'},
      {'celular', 'teléfono'},
      {'empezar', 'comenzar'},
      {'cuarto', 'habitación'},
      {'responder', 'contestar'},
      {'conversar', 'charlar'},
      {'forma', 'manera'},
      {'tipo', 'clase'},
      {'feliz', 'contento'},
      {'dinero', 'efectivo'},
    ];
    return strictPairs.any((g) => g.contains(wa) && g.contains(wb));
  }

  static List<String> _otherConjugationsOfSameVerb(
    LearningItem verb,
    String correctForm,
  ) {
    final normCorrect = _normalizeOption(correctForm);
    final result = <String>[];
    final seen = <String>{normCorrect};
    for (final form in verb.forms) {
      final norm = _normalizeOption(form);
      if (seen.contains(norm)) {
        continue;
      }
      if (classifyVerbForm(verb, form) == VerbFormKind.infinitive) {
        continue;
      }
      seen.add(norm);
      result.add(form);
    }
    return result;
  }

  static String? _matchingVerbForm(
    LearningItem cand,
    VerbFormKind targetKind, {
    required bool isReflexiveTarget,
    required bool strict,
  }) {
    final forms = cand.forms.isEmpty ? [cand.word] : cand.forms;
    if (isReflexiveTarget) {
      for (final f in forms) {
        if (f.contains(' ') && classifyVerbForm(cand, f) == targetKind) {
          return f;
        }
      }
      if (strict) {
        return null;
      }
    }
    for (final f in forms) {
      if (classifyVerbForm(cand, f) == targetKind) {
        return f;
      }
    }
    if (!strict) {
      return forms.first;
    }
    return null;
  }

  static String? _matchingAdjectiveOrDetForm(
    LearningItem cand,
    String correctForm, {
    required bool strict,
  }) {
    final targetKind = classifyGenderNumber(correctForm);
    final forms = cand.forms.isEmpty ? [cand.word] : cand.forms;
    for (final f in forms) {
      if (classifyGenderNumber(f) == targetKind) {
        return f;
      }
    }
    // 性に関係なく数が一致する不変形容詞（grande, feliz 等）
    final targetPlural = targetKind == GenderNumberKind.mascPl ||
        targetKind == GenderNumberKind.femPl ||
        targetKind == GenderNumberKind.invarPl;
    for (final f in forms) {
      final fk = classifyGenderNumber(f);
      final isPl = fk == GenderNumberKind.invarPl ||
          fk == GenderNumberKind.mascPl ||
          fk == GenderNumberKind.femPl;
      if (fk == GenderNumberKind.invarSg && !targetPlural) {
        return f;
      }
      if (fk == GenderNumberKind.invarPl && targetPlural) {
        return f;
      }
      if (!strict && isPl == targetPlural) {
        return f;
      }
    }
    return strict ? null : forms.first;
  }

  static String? _matchingNounForm(
    LearningItem cand,
    String correctForm, {
    required NounInfo? targetNoun,
    required bool strict,
  }) {
    final forms = cand.forms.isEmpty ? [cand.word] : cand.forms;
    final targetPlural = targetNoun != null
        ? targetNoun.isPluralForm(correctForm)
        : (correctForm.toLowerCase() != cand.word.toLowerCase() &&
            correctForm.toLowerCase().endsWith('s'));
    for (final f in forms) {
      final isPl = cand.noun?.isPluralForm(f) ??
          (f.toLowerCase() != cand.word.toLowerCase() &&
              f.toLowerCase().endsWith('s'));
      if (isPl == targetPlural) {
        return f;
      }
    }
    return strict ? null : forms.first;
  }

  static String _matchInitialCase(String template, String text) {
    if (template.isEmpty || text.isEmpty) {
      return text;
    }
    final first = template[0];
    final isUpper =
        first == first.toUpperCase() && first != first.toLowerCase();
    if (isUpper) {
      return text[0].toUpperCase() + text.substring(1);
    }
    return text[0].toLowerCase() + text.substring(1);
  }

  static String _normalizeOption(String text) =>
      AnswerChecker.tokenize(text, foldAccents: true).join(' ');
}
