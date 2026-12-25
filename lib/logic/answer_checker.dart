import '../models/noun_gender.dart';
import '../models/question.dart';

enum SentenceVerdict {
  /// 正解文または登録済みの別解と一致
  correct,

  /// 評価対象の単語はすべて合っているが、文全体は正解例と異なる
  /// （冠詞・語順・その他の語など）
  wordsCorrectSentenceDiffers,

  /// 評価対象の単語に誤りがある
  incorrect,
}

/// 名詞の前の冠詞の性の誤り（例：el leche）
class GenderError {
  const GenderError({
    required this.noun,
    required this.form,
    required this.wrongArticle,
    required this.correctArticle,
  });

  final NounInfo noun;
  final String form;
  final String wrongArticle;
  final String correctArticle;

  /// 定冠詞が欠落していた場合か（例：`hermano` のように冠詞未入力）
  bool get isMissingArticle => wrongArticle.isEmpty;

  /// 「el leche → la leche（女性名詞）」または「hermano → el hermano（男性名詞・定冠詞必須）」
  String get message => isMissingArticle
      ? '$form → $correctArticle $form（${noun.gender.label}・定冠詞必須）'
      : '$wrongArticle $form → $correctArticle $form（${noun.gender.label}）';
}

class AnswerCheckResult {
  const AnswerCheckResult({
    required this.input,
    required this.exactMatch,
    required this.accentDiffers,
    required this.itemResults,
    this.genderErrors = const {},
    this.omittedSpecialChars = const [],
  });

  final String input;

  /// 正解文または許容別解と一致したか（大文字小文字・句読点、および
  /// `allowSpecialCharOmission == true` 時は特殊文字の省略は許容）
  final bool exactMatch;

  /// 一致はしたが、アクセント記号（á, é, ñ など）が正解例と異なるか
  final bool accentDiffers;

  /// 学習対象ごとの判定
  final Map<String, bool> itemResults;

  /// 冠詞の性を間違えた名詞（学習対象ID → 誤り）。該当する名詞は不正解になる。
  final Map<String, GenderError> genderErrors;

  /// 入力省略を許容して正解した場合に、本来必要だった特殊文字（例：`['ñ']`）
  final List<String> omittedSpecialChars;

  /// キーボード入力で特殊文字（á/é/í/ó/ú/ü/ñ）の省略により正解したか
  bool get specialCharOmitted => exactMatch && omittedSpecialChars.isNotEmpty;

  bool get allItemsCorrect => itemResults.values.every((v) => v);

  SentenceVerdict get verdict {
    if (exactMatch) {
      return SentenceVerdict.correct;
    }
    return allItemsCorrect
        ? SentenceVerdict.wordsCorrectSentenceDiffers
        : SentenceVerdict.incorrect;
  }
}

/// 入力されたスペイン語を、登録済みの正解文・許容別解・語形と照合する。
/// 外部APIは使わず、オフラインで判定する。
class AnswerChecker {
  AnswerChecker._();

  /// アクセント記号（á/é/í/ó/ú/ü）を外す対応表。
  static const Map<String, String> _accentMap = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
  };

  /// キーボード入力で省略を許容する特殊文字（á/é/í/ó/ú/ü/ñ）の対応表。
  static const Map<String, String> _specialCharMap = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
  };

  static const Map<String, String> _nfdToNfc = {
    'a\u0301': 'á',
    'A\u0301': 'Á',
    'e\u0301': 'é',
    'E\u0301': 'É',
    'i\u0301': 'í',
    'I\u0301': 'Í',
    'o\u0301': 'ó',
    'O\u0301': 'Ó',
    'u\u0301': 'ú',
    'U\u0301': 'Ú',
    'u\u0308': 'ü',
    'U\u0308': 'Ü',
    'n\u0303': 'ñ',
    'N\u0303': 'Ñ',
  };

  static final RegExp _nfdPattern =
      RegExp(r'[aAeEiIoOuU]\u0301|[uU]\u0308|[nN]\u0303');
  static final RegExp _combiningMarks = RegExp(r'\p{Mn}', unicode: true);
  static final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);
  static final RegExp _spaces = RegExp(r'\s+');

  /// NFD（基底文字＋結合記号）のスペイン語表記を NFC に正規化し、
  /// 残った結合発音区別符号を除去する（単語の途中分断を防ぐ）。
  static String normalizeUnicode(String text) {
    final composed = text.replaceAllMapped(
      _nfdPattern,
      (m) => _nfdToNfc[m.group(0)!]!,
    );
    return composed.replaceAll(_combiningMarks, '');
  }

  /// [nouns] を渡すと、名詞の前の冠詞の性（el / la など）も確認する。
  ///
  /// [allowSpecialCharOmission] が true（キーボード入力時の既定値）のとき、
  /// 正式な回答・許容別解との一致を確認したうえで、`á→a, é→e, í→i, ó→o, ú→u, ü→u, ñ→n`
  /// の「省略のみ」を正解扱いとし、[AnswerCheckResult.omittedSpecialChars] を記録する。
  /// 明示的に異なるアクセント（例：`enseño` に対する `enseñó`）や
  /// 不要なアクセント付与は省略ではないため不正解とする。
  ///
  /// 文字選択式では false を指定し、`n`/`ñ` およびアクセント記号を厳密に判定する。
  static AnswerCheckResult check(
    Question question,
    String input, {
    Map<String, NounInfo> nouns = const {},
    bool allowSpecialCharOmission = true,
  }) {
    final strictInput = tokenize(input, foldAccents: false);
    final looseInput = tokenize(input, foldAccents: true);

    final answers = [question.answerEs, ...question.acceptedAnswers];
    var exact = false;
    var accentDiffers = false;
    var omittedChars = const <String>[];

    // 1. 正式な回答・許容別解との完全一致（大文字小文字・句読点のみ無視）を最優先
    for (final answer in answers) {
      final strictAnswer = tokenize(answer, foldAccents: false);
      if (_listEquals(strictAnswer, strictInput)) {
        exact = true;
        accentDiffers = false;
        omittedChars = const [];
        break;
      }
    }

    // 2. キーボード入力では、特殊文字の「省略のみ」を許容する。
    //    明示的な誤アクセント（例：enseñó vs enseño）や余分なアクセントは拒否する。
    if (!exact && allowSpecialCharOmission) {
      for (final answer in answers) {
        final strictAnswer = tokenize(answer, foldAccents: false);
        final diff = _omissionOnlyDiff(strictAnswer, strictInput);
        if (diff != null) {
          exact = true;
          accentDiffers = true;
          omittedChars = diff;
          break;
        }
      }
    }

    final results = <String, bool>{};
    final genderErrors = <String, GenderError>{};
    for (final itemId in question.targetItemIds) {
      if (exact) {
        results[itemId] = true;
        continue;
      }
      final forms = question.targetWordForms[itemId] ?? const [];
      var found = false;
      final noun = nouns[itemId];
      for (final form in forms) {
        final strictForm = tokenize(form, foldAccents: false);
        final int at;
        if (allowSpecialCharOmission) {
          at = _indexOfSequenceOmissionAware(strictInput, strictForm);
        } else {
          at = _indexOfSequence(strictInput, strictForm);
        }
        if (at >= 0) {
          found = true;
          if (noun != null && at > 0) {
            final before = looseInput[at - 1];
            if (NounInfo.isArticle(before) &&
                !noun.articleMatches(before, form)) {
              genderErrors[itemId] = GenderError(
                noun: noun,
                form: form,
                wrongArticle: before,
                correctArticle: noun.correctArticleFor(before, form),
              );
            }
          }
          break;
        }

        // 単語問題で定冠詞付き名詞（el hermano / la agua / las vacaciones 等）が必須の場合、
        // 名詞本体のみ合っていれば「冠詞欠落」または「冠詞誤り」として名詞本体の誤りと区別する。
        if (question.questionType == QuestionType.word &&
            noun != null &&
            strictForm.length >= 2 &&
            const {'el', 'la', 'los', 'las'}.contains(strictForm.first)) {
          final expectedArticle = strictForm.first;
          final bareTokens = strictForm.sublist(1);
          final bareText = bareTokens.join(' ');
          final int bareAt;
          if (allowSpecialCharOmission) {
            bareAt = _indexOfSequenceOmissionAware(strictInput, bareTokens);
          } else {
            bareAt = _indexOfSequence(strictInput, bareTokens);
          }
          if (bareAt >= 0) {
            final before = bareAt > 0 ? looseInput[bareAt - 1] : '';
            if (before != expectedArticle) {
              found = true;
              final wrongArticle =
                  NounInfo.isArticle(before) ? before : '';
              genderErrors[itemId] = GenderError(
                noun: noun,
                form: bareText,
                wrongArticle: wrongArticle,
                correctArticle: expectedArticle,
              );
              break;
            }
          }
        }
      }
      results[itemId] = found && !genderErrors.containsKey(itemId);
    }

    return AnswerCheckResult(
      input: input,
      exactMatch: exact,
      accentDiffers: exact && accentDiffers,
      itemResults: Map.unmodifiable(results),
      genderErrors: Map.unmodifiable(genderErrors),
      omittedSpecialChars: List.unmodifiable(omittedChars),
    );
  }

  /// [expected] の特殊文字を省略しただけの入力なら省略文字リストを返す。
  /// 別の文字・別アクセント・不要なアクセント付与が1文字でもあれば null。
  static List<String>? _omissionOnlyDiff(
    List<String> expected,
    List<String> actual,
  ) {
    if (expected.length != actual.length) return null;
    final omitted = <String>[];
    for (var i = 0; i < expected.length; i++) {
      final expRunes = expected[i].runes.toList(growable: false);
      final actRunes = actual[i].runes.toList(growable: false);
      if (expRunes.length != actRunes.length) return null;
      for (var j = 0; j < expRunes.length; j++) {
        final e = String.fromCharCode(expRunes[j]);
        final a = String.fromCharCode(actRunes[j]);
        if (e == a) continue;
        final base = _specialCharMap[e];
        if (base != null && base == a) {
          if (!omitted.contains(e)) {
            omitted.add(e);
          }
        } else {
          // 特殊文字の省略ではない（例：ó vs o の逆、ó vs é、別スペル、ñ を余分に付与など）
          return null;
        }
      }
    }
    return omitted;
  }

  static int _indexOfSequenceOmissionAware(
    List<String> haystack,
    List<String> needle,
  ) {
    if (needle.isEmpty || needle.length > haystack.length) {
      return -1;
    }
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      final slice = haystack.sublist(i, i + needle.length);
      if (_omissionOnlyDiff(needle, slice) != null) {
        return i;
      }
    }
    return -1;
  }

  /// 小文字化し、句読点を除いて単語に分ける。
  static List<String> tokenize(String text, {required bool foldAccents}) {
    var t = normalizeUnicode(text).toLowerCase().replaceAll(_nonWord, ' ');
    if (foldAccents) {
      final buffer = StringBuffer();
      for (final rune in t.runes) {
        final ch = String.fromCharCode(rune);
        buffer.write(_accentMap[ch] ?? ch);
      }
      t = buffer.toString();
    }
    t = t.trim();
    return t.isEmpty ? const [] : t.split(_spaces);
  }

  /// [needle] が [haystack] の中で始まる位置（なければ -1）
  static int _indexOfSequence(List<String> haystack, List<String> needle) {
    if (needle.isEmpty || needle.length > haystack.length) {
      return -1;
    }
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        return i;
      }
    }
    return -1;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}
