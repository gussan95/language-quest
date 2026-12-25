import '../data/content_repository.dart';
import '../models/learning_item.dart';
import '../models/morphology.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'form_catalog.dart';
import 'morphology_engine.dart';

/// 誤答の分類（確実に判別できない場合は [unknown] を返し、無理に推測しない）。
enum MistakeKind {
  person('人称の間違い'),
  number('単数・複数の間違い'),
  gender('男性形・女性形の間違い'),
  article('冠詞の間違い'),
  conjugation('動詞の活用形の間違い'),
  tense('時制・アクセントの違い'),
  spelling('スペルの間違い'),
  specialChar('特殊文字の間違い'),
  missingWord('単語の欠落'),
  wordOrder('語順の間違い'),
  differentWord('別の単語との混同'),
  unknown('要確認');

  const MistakeKind(this.labelJa);

  final String labelJa;
}

class GrammarParadigmRow {
  const GrammarParadigmRow({
    required this.labelJa,
    required this.formEs,
    this.subLabelJa,
    this.isWrong = false,
    this.isCorrect = false,
  });

  final String labelJa;
  final String formEs;
  final String? subLabelJa;
  final bool isWrong;
  final bool isCorrect;
}

class GrammarExplanation {
  const GrammarExplanation({
    required this.itemId,
    required this.lemma,
    required this.meaningJa,
    required this.mistakeKind,
    required this.correctForm,
    this.userForm,
    this.userLabelJa,
    this.correctLabelJa,
    this.reasonJa,
    this.paradigmTitleJa,
    this.paradigmRows = const [],
    this.isSpecialCharOmissionNote = false,
  });

  final String itemId;
  final String lemma;
  final String meaningJa;
  final MistakeKind mistakeKind;
  final String correctForm;
  final String? userForm;
  final String? userLabelJa;
  final String? correctLabelJa;
  final String? reasonJa;
  final String? paradigmTitleJa;
  final List<GrammarParadigmRow> paradigmRows;
  final bool isSpecialCharOmissionNote;
}

/// 回答後の文法解説をオフライン・ルールベースで生成する。
/// AIや外部APIは使わず、判別できない誤答に推測の理由を作らない。
class GrammarExplainer {
  GrammarExplainer._();

  static List<GrammarExplanation> analyze({
    required Question question,
    required AnswerCheckResult result,
    required ContentRepository content,
    required Map<String, bool> itemJudgments,
  }) {
    final explanations = <GrammarExplanation>[];
    final catalog = FormCatalog.of(content);
    final userTokens =
        AnswerChecker.tokenize(result.input, foldAccents: false);
    final answerTokens =
        AnswerChecker.tokenize(question.answerEs, foldAccents: false);

    // 1. 特殊文字省略で正解した場合の正式スペル案内
    if (result.specialCharOmitted) {
      final anchorId =
          question.targetItemIds.isNotEmpty ? question.targetItemIds.first : '';
      final item = content.itemById(anchorId);
      final resolved = catalog.resolveQuestionForms(question);
      final formEntry =
          resolved.isNotEmpty ? catalog.formById(resolved.first.formId) : null;
      final chars = result.omittedSpecialChars.join('・');
      explanations.add(GrammarExplanation(
        itemId: anchorId,
        lemma: item?.word ?? question.answerEs,
        meaningJa: item?.meaningJa ?? '',
        mistakeKind: MistakeKind.specialChar,
        userForm: result.input.trim(),
        correctForm: question.answerEs,
        correctLabelJa: formEntry?.labelJa,
        reasonJa: '正式なスペルでは $chars を使用します。',
        isSpecialCharOmissionNote: true,
      ));
      return explanations;
    }

    // 2. 冠詞（性・数・欠落）の誤り
    for (final entry in result.genderErrors.entries) {
      final itemId = entry.key;
      final gErr = entry.value;
      final item = content.itemById(itemId);
      final reason = gErr.isMissingArticle
          ? '定冠詞が抜けています。${gErr.form} は${gErr.noun.gender.label}のため、定冠詞 ${gErr.correctArticle} を付けて「${gErr.correctArticle} ${gErr.form}」と回答します。'
          : '${gErr.form} は${gErr.noun.gender.label}のため、冠詞は ${gErr.correctArticle} を使用します。';
      explanations.add(GrammarExplanation(
        itemId: itemId,
        lemma: item?.word ?? gErr.form,
        meaningJa: item?.meaningJa ?? '',
        mistakeKind: MistakeKind.article,
        userForm: gErr.isMissingArticle
            ? gErr.form
            : '${gErr.wrongArticle} ${gErr.form}',
        correctForm: '${gErr.correctArticle} ${gErr.form}',
        reasonJa: reason,
      ));
    }

    // 3. 語順の違い（単語集合が同じで並び順のみ異なる）
    if (!result.exactMatch &&
        result.allItemsCorrect &&
        userTokens.isNotEmpty &&
        _sameMultiset(userTokens, answerTokens)) {
      final anchorId =
          question.targetItemIds.isNotEmpty ? question.targetItemIds.first : '';
      final item = content.itemById(anchorId);
      explanations.add(GrammarExplanation(
        itemId: anchorId,
        lemma: item?.word ?? '',
        meaningJa: item?.meaningJa ?? '',
        mistakeKind: MistakeKind.wordOrder,
        userForm: result.input.trim(),
        correctForm: question.answerEs,
        reasonJa: '使用した単語は合っていますが、語順が正解例と異なります。',
      ));
      return explanations;
    }

    // 4. 不正解になった各対象単語を解析
    for (final itemId in question.targetItemIds) {
      if (itemJudgments[itemId] != false) continue;
      if (result.genderErrors.containsKey(itemId)) continue;
      final item = content.itemById(itemId);
      if (item == null) continue;
      final targetForms = question.targetWordForms[itemId] ?? const [];
      if (targetForms.isEmpty) continue;
      final expectedSurface = targetForms.first;

      final exp = _explainWrongItem(
        item: item,
        expectedSurface: expectedSurface,
        userTokens: userTokens,
        allItems: content.items,
      );
      if (exp != null) {
        explanations.add(exp);
      }
    }

    return explanations;
  }

  static GrammarExplanation? _explainWrongItem({
    required LearningItem item,
    required String expectedSurface,
    required List<String> userTokens,
    required List<LearningItem> allItems,
  }) {
    final expLower = expectedSurface.toLowerCase();

    // 動詞の活用パラダイム照合
    final verb = MorphologyEngine.verbParadigmFor(item);
    if (verb != null) {
      if (verb.rows.isNotEmpty) {
        final correctRow = verb.rows
            .where((r) => r.form.toLowerCase() == expLower)
            .firstOrNull;
        final wrongRow = verb.rows
            .where((r) =>
                r.form.toLowerCase() != expLower &&
                _containsPhrase(userTokens, r.form))
            .firstOrNull;
        if (correctRow != null && wrongRow != null) {
          final kind = _verbMistakeKind(wrongRow.subject, correctRow.subject);
          final wrongLabel = _subjectGrammarLabel(wrongRow.subject);
          final correctLabel = _subjectGrammarLabel(correctRow.subject);
          return GrammarExplanation(
            itemId: item.itemId,
            lemma: verb.infinitive,
            meaningJa: item.meaningJa,
            mistakeKind: kind,
            userForm: wrongRow.form,
            userLabelJa: wrongLabel,
            correctForm: correctRow.form,
            correctLabelJa: correctLabel,
            reasonJa:
                '${wrongRow.form} は$wrongLabel、正解の ${correctRow.form} は$correctLabelです。',
            paradigmTitleJa: '${verb.infinitive}（${verb.tense.labelJa}）の活用一覧',
            paradigmRows: [
              for (final r in verb.rows)
                GrammarParadigmRow(
                  labelJa: r.subject.labelEs,
                  subLabelJa: _subjectGrammarLabel(r.subject),
                  formEs: r.form,
                  isWrong: r.subject == wrongRow.subject,
                  isCorrect: r.subject == correctRow.subject,
                ),
            ],
          );
        }
        // 時制・アクセント違い（例：enseñó vs enseño）
        if (correctRow != null) {
          final accentDiffTok = userTokens.where((t) =>
              t != expLower && _stripSpecial(t) == _stripSpecial(expLower)).firstOrNull;
          if (accentDiffTok != null) {
            final isDifferentAccent =
                _hasAccent(accentDiffTok) && accentDiffTok != expLower;
            return GrammarExplanation(
              itemId: item.itemId,
              lemma: verb.infinitive,
              meaningJa: item.meaningJa,
              mistakeKind: isDifferentAccent
                  ? MistakeKind.tense
                  : MistakeKind.specialChar,
              userForm: accentDiffTok,
              correctForm: correctRow.form,
              correctLabelJa: _subjectGrammarLabel(correctRow.subject),
              reasonJa: isDifferentAccent
                  ? 'アクセント記号の位置が異なります（$accentDiffTok と ${correctRow.form} は別の形です）。'
                  : '特殊文字（á/é/í/ó/ú/ü/ñ）に注意しましょう。',
              paradigmTitleJa: '${verb.infinitive}（${verb.tense.labelJa}）の活用一覧',
              paradigmRows: [
                for (final r in verb.rows)
                  GrammarParadigmRow(
                    labelJa: r.subject.labelEs,
                    subLabelJa: _subjectGrammarLabel(r.subject),
                    formEs: r.form,
                    isCorrect: r.subject == correctRow.subject,
                  ),
              ],
            );
          }
        }
      } else if (verb.kind == VerbConjugationKind.gustarType &&
          verb.specialForms.length >= 2) {
        final sg = verb.specialForms[0].formEs;
        final pl = verb.specialForms[1].formEs;
        final wrongForm = _containsPhrase(userTokens, sg) && expLower != sg.toLowerCase()
            ? sg
            : (_containsPhrase(userTokens, pl) && expLower != pl.toLowerCase()
                ? pl
                : null);
        if (wrongForm != null) {
          return GrammarExplanation(
            itemId: item.itemId,
            lemma: verb.infinitive,
            meaningJa: item.meaningJa,
            mistakeKind: MistakeKind.number,
            userForm: wrongForm,
            userLabelJa: wrongForm == sg ? '三人称単数' : '三人称複数',
            correctForm: expectedSurface,
            correctLabelJa: expectedSurface == sg ? '三人称単数' : '三人称複数',
            reasonJa: '対象が単数か複数かに合わせて $sg / $pl を使い分けます。',
            paradigmTitleJa: '${verb.infinitive} の活用',
            paradigmRows: [
              GrammarParadigmRow(
                labelJa: '対象が単数',
                formEs: sg,
                isWrong: wrongForm == sg,
                isCorrect: expectedSurface == sg,
              ),
              GrammarParadigmRow(
                labelJa: '対象が複数',
                formEs: pl,
                isWrong: wrongForm == pl,
                isCorrect: expectedSurface == pl,
              ),
            ],
          );
        }
      }
    }

    // 形容詞の性・数変化照合
    final adj = MorphologyEngine.adjectiveInflectionFor(item);
    if (adj != null) {
      final forms = <({String label, String form, bool fem, bool pl})>[
        (
          label: adj.isGenderInvariable ? '単数（男女共通）' : '男性単数',
          form: adj.mascSg,
          fem: false,
          pl: false,
        ),
        if (!adj.isGenderInvariable && adj.femSg != null)
          (label: '女性単数', form: adj.femSg!, fem: true, pl: false),
        (
          label: adj.isGenderInvariable ? '複数（男女共通）' : '男性複数',
          form: adj.mascPl,
          fem: false,
          pl: true,
        ),
        if (!adj.isGenderInvariable && adj.femPl != null)
          (label: '女性複数', form: adj.femPl!, fem: true, pl: true),
      ];
      final correctF =
          forms.where((f) => f.form.toLowerCase() == expLower).firstOrNull;
      final wrongF = forms
          .where((f) =>
              f.form.toLowerCase() != expLower &&
              userTokens.contains(f.form.toLowerCase()))
          .firstOrNull;
      if (correctF != null && wrongF != null) {
        final kind = wrongF.pl != correctF.pl
            ? MistakeKind.number
            : MistakeKind.gender;
        return GrammarExplanation(
          itemId: item.itemId,
          lemma: item.word,
          meaningJa: item.meaningJa,
          mistakeKind: kind,
          userForm: wrongF.form,
          userLabelJa: wrongF.label,
          correctForm: correctF.form,
          correctLabelJa: correctF.label,
          reasonJa:
              '${wrongF.form} は${wrongF.label}、正解の ${correctF.form} は${correctF.label}です。名詞の性・数に一致させます。',
          paradigmTitleJa: '${item.word} の変化形一覧',
          paradigmRows: [
            for (final f in forms)
              GrammarParadigmRow(
                labelJa: f.label,
                formEs: f.form,
                isWrong: f.form == wrongF.form,
                isCorrect: f.form == correctF.form,
              ),
          ],
        );
      }
    }

    // 名詞の単数・複数照合（定冠詞付き expectedSurface にも対応）
    final noun = MorphologyEngine.nounInflectionFor(item);
    if (noun != null && noun.plural != null && noun.plural != noun.singular) {
      final sg = noun.singular;
      final pl = noun.plural!;
      final expTokens = AnswerChecker.tokenize(expectedSurface, foldAccents: false);
      final bareExpLower = (expTokens.length >= 2 &&
              const {'el', 'la', 'los', 'las'}.contains(expTokens.first))
          ? expTokens.sublist(1).join(' ')
          : expLower;
      final isExpectPl = bareExpLower == pl.toLowerCase();
      final isExpectSg = bareExpLower == sg.toLowerCase();
      final wrongForm = isExpectPl && userTokens.contains(sg.toLowerCase())
          ? sg
          : (isExpectSg && userTokens.contains(pl.toLowerCase()) ? pl : null);
      if (wrongForm != null) {
        return GrammarExplanation(
          itemId: item.itemId,
          lemma: noun.singular,
          meaningJa: item.meaningJa,
          mistakeKind: MistakeKind.number,
          userForm: wrongForm,
          userLabelJa: wrongForm == sg ? '単数形' : '複数形',
          correctForm: expectedSurface,
          correctLabelJa: isExpectPl ? '複数形' : '単数形',
          reasonJa:
              '単数形は ${noun.defArticleSg} $sg、複数形は ${noun.defArticlePl} $pl です。ここでは${isExpectPl ? '複数形' : '単数形'}を使用します。',
          paradigmTitleJa: '${noun.singular} の単数・複数',
          paradigmRows: [
            GrammarParadigmRow(
              labelJa: '単数形',
              formEs: '${noun.defArticleSg} $sg',
              isWrong: wrongForm == sg,
              isCorrect: isExpectSg,
            ),
            GrammarParadigmRow(
              labelJa: '複数形',
              formEs: '${noun.defArticlePl} $pl',
              isWrong: wrongForm == pl,
              isCorrect: isExpectPl,
            ),
          ],
        );
      }
    }

    // 特殊文字のみの違い（文字選択式など厳密判定時）
    final accentOnlyTok = userTokens
        .where((t) =>
            t != expLower && _stripSpecial(t) == _stripSpecial(expLower))
        .firstOrNull;
    if (accentOnlyTok != null) {
      return GrammarExplanation(
        itemId: item.itemId,
        lemma: item.word,
        meaningJa: item.meaningJa,
        mistakeKind: MistakeKind.specialChar,
        userForm: accentOnlyTok,
        correctForm: expectedSurface,
        reasonJa: '正式なスペルは $expectedSurface です。特殊文字（á/é/í/ó/ú/ü/ñ）を正確に選びましょう。',
      );
    }

    // 編集距離が近い場合はスペルミス
    String? nearTok;
    var bestDist = 3;
    for (final t in userTokens) {
      final d = _levenshtein(t, expLower);
      if (d > 0 && d < bestDist) {
        bestDist = d;
        nearTok = t;
      }
    }
    if (nearTok != null && expLower.length >= 3) {
      return GrammarExplanation(
        itemId: item.itemId,
        lemma: item.word,
        meaningJa: item.meaningJa,
        mistakeKind: MistakeKind.spelling,
        userForm: nearTok,
        correctForm: expectedSurface,
        reasonJa: 'スペルが近いです。正しくは $expectedSurface です。',
      );
    }

    // 別の登録単語を入力した場合は混同として表示
    final other = allItems
        .where((i) =>
            i.itemId != item.itemId &&
            userTokens.contains(i.word.toLowerCase()))
        .firstOrNull;
    if (other != null && userTokens.length == 1) {
      return GrammarExplanation(
        itemId: item.itemId,
        lemma: item.word,
        meaningJa: item.meaningJa,
        mistakeKind: MistakeKind.differentWord,
        userForm: other.word,
        userLabelJa: other.meaningJa,
        correctForm: expectedSurface,
        correctLabelJa: item.meaningJa,
        reasonJa:
            '${other.word} は「${other.meaningJa}」の意味です。ここでは「${item.meaningJa}」を表す $expectedSurface を使用します。',
      );
    }

    // 欠落（回答が空または非常に短い）
    if (userTokens.isEmpty) {
      return GrammarExplanation(
        itemId: item.itemId,
        lemma: item.word,
        meaningJa: item.meaningJa,
        mistakeKind: MistakeKind.missingWord,
        correctForm: expectedSurface,
        reasonJa: 'この単語が入力されていません。',
      );
    }

    // 判別不能：無理に推測の理由を生成せず、基本情報のみ返す
    return GrammarExplanation(
      itemId: item.itemId,
      lemma: item.word,
      meaningJa: item.meaningJa,
      mistakeKind: MistakeKind.unknown,
      correctForm: expectedSurface,
    );
  }

  static MistakeKind _verbMistakeKind(VerbSubject wrong, VerbSubject correct) {
    final wrongPl =
        wrong == VerbSubject.nosotros || wrong == VerbSubject.ellosUstedes;
    final correctPl =
        correct == VerbSubject.nosotros || correct == VerbSubject.ellosUstedes;
    final wrongPerson = switch (wrong) {
      VerbSubject.yo || VerbSubject.nosotros => 1,
      VerbSubject.tu => 2,
      VerbSubject.elEllaUsted || VerbSubject.ellosUstedes => 3,
    };
    final correctPerson = switch (correct) {
      VerbSubject.yo || VerbSubject.nosotros => 1,
      VerbSubject.tu => 2,
      VerbSubject.elEllaUsted || VerbSubject.ellosUstedes => 3,
    };
    if (wrongPerson == correctPerson && wrongPl != correctPl) {
      return MistakeKind.number;
    }
    if (wrongPerson != correctPerson) {
      return MistakeKind.person;
    }
    return MistakeKind.conjugation;
  }

  static String _subjectGrammarLabel(VerbSubject s) {
    return switch (s) {
      VerbSubject.yo => '一人称単数・現在形',
      VerbSubject.tu => '二人称単数・現在形',
      VerbSubject.elEllaUsted => '三人称単数・現在形',
      VerbSubject.nosotros => '一人称複数・現在形',
      VerbSubject.ellosUstedes => '三人称複数・現在形',
    };
  }

  static bool _containsPhrase(List<String> tokens, String phrase) {
    final pToks = AnswerChecker.tokenize(phrase, foldAccents: false);
    if (pToks.isEmpty || pToks.length > tokens.length) return false;
    for (var i = 0; i <= tokens.length - pToks.length; i++) {
      var ok = true;
      for (var j = 0; j < pToks.length; j++) {
        if (tokens[i + j] != pToks[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }

  static bool _sameMultiset(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    final sa = List<String>.of(a)..sort();
    final sb = List<String>.of(b)..sort();
    for (var i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) return false;
    }
    return true;
  }

  static bool _hasAccent(String s) => s.runes.any((r) {
        final ch = String.fromCharCode(r);
        return 'áéíóúüñ'.contains(ch);
      });

  static String _stripSpecial(String s) {
    const map = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    final buf = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 0; i < a.length; i++) {
      final curr = List<int>.filled(b.length + 1, 0);
      curr[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        var m = curr[j] + 1;
        if (prev[j + 1] + 1 < m) m = prev[j + 1] + 1;
        if (prev[j] + cost < m) m = prev[j] + cost;
        curr[j + 1] = m;
      }
      prev = curr;
    }
    return prev[b.length];
  }
}
