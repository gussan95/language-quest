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

  /// 「el leche → la leche（女性名詞）」
  String get message =>
      '$wrongArticle $form → $correctArticle $form（${noun.gender.label}）';
}

class AnswerCheckResult {
  const AnswerCheckResult({
    required this.input,
    required this.exactMatch,
    required this.accentDiffers,
    required this.itemResults,
    this.genderErrors = const {},
  });

  final String input;

  /// 正解文または許容別解と一致したか（大文字小文字・句読点・アクセント記号は区別しない）
  final bool exactMatch;

  /// 一致はしたが、アクセント記号（á, é, ñ など）が正解例と異なるか
  final bool accentDiffers;

  /// 学習対象ごとの判定
  final Map<String, bool> itemResults;

  /// 冠詞の性を間違えた名詞（学習対象ID → 誤り）。該当する名詞は不正解になる。
  final Map<String, GenderError> genderErrors;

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

  /// アクセント記号を外す対応表。
  /// ñ は独立した文字（año と ano は別の語）なので、n とは同一視しない。
  static const Map<String, String> _accentMap = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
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
  static AnswerCheckResult check(
    Question question,
    String input, {
    Map<String, NounInfo> nouns = const {},
  }) {
    final strictInput = tokenize(input, foldAccents: false);
    final looseInput = tokenize(input, foldAccents: true);

    final answers = [question.answerEs, ...question.acceptedAnswers];
    var exact = false;
    var accentDiffers = false;
    for (final answer in answers) {
      if (_listEquals(tokenize(answer, foldAccents: true), looseInput)) {
        exact = true;
        accentDiffers =
            !_listEquals(tokenize(answer, foldAccents: false), strictInput);
        if (!accentDiffers) {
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
      for (final form in forms) {
        final at =
            _indexOfSequence(looseInput, tokenize(form, foldAccents: true));
        if (at < 0) {
          continue;
        }
        found = true;
        final noun = nouns[itemId];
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
      results[itemId] = found && !genderErrors.containsKey(itemId);
    }

    return AnswerCheckResult(
      input: input,
      exactMatch: exact,
      accentDiffers: exact && accentDiffers,
      itemResults: Map.unmodifiable(results),
      genderErrors: Map.unmodifiable(genderErrors),
    );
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
