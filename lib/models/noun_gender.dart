/// 名詞の文法上の性
enum NounGender {
  masculine,
  feminine;

  static NounGender? parse(String? value) => switch (value) {
        'masculine' => NounGender.masculine,
        'feminine' => NounGender.feminine,
        _ => null,
      };

  String get label => this == NounGender.masculine ? '男性名詞' : '女性名詞';
}

/// 名詞の性と冠詞の情報（判定・表示の両方から参照する）
class NounInfo {
  const NounInfo({
    required this.word,
    required this.gender,
    required this.article,
    this.forms = const [],
  });

  /// 単数形（例：leche）
  final String word;
  final NounGender gender;

  /// 単数形の定冠詞（例：la。agua は女性名詞でも el）
  final String article;

  /// 語形（単数・複数）
  final List<String> forms;

  /// 「la leche」「el agua」「las vacaciones」
  String get withArticle => '$article $word';

  /// 常に複数形で使う名詞か（例：las vacaciones）
  bool get isAlwaysPlural => article == 'los' || article == 'las';

  /// 強勢のある a / ha で始まるため、女性名詞でも単数冠詞だけ el / un を使う例外か
  bool get usesMasculineSingularArticle =>
      gender == NounGender.feminine && article == 'el';

  /// 冠詞の例外や常時複数の補足説明（該当しない名詞は null）
  String? get articleNoteJa {
    if (usesMasculineSingularArticle) {
      return '※語頭の強勢 a / ha のため、女性名詞でも単数冠詞は el / un を使います（複数は las）';
    }
    if (isAlwaysPlural) {
      return '※常に複数形（$article $word）で使う名詞です';
    }
    return null;
  }

  bool isPluralForm(String form) =>
      isAlwaysPlural ||
      (form.toLowerCase() != word.toLowerCase() &&
          form.toLowerCase().endsWith('s'));

  static const Set<String> masculineArticles = {
    'el',
    'los',
    'un',
    'unos',
    'al',
    'del',
  };
  static const Set<String> feminineArticles = {'la', 'las', 'una', 'unas'};

  static bool isArticle(String token) =>
      masculineArticles.contains(token) || feminineArticles.contains(token);

  /// [articleToken] をこの名詞（語形 [form]）の前に置くのが性として正しいか。
  /// 性は冠詞の文字ではなく [gender] で判断する。
  /// ただし el agua のように、単数で el / un を使う女性名詞や、
  /// las vacaciones のように常に複数形で使う名詞はそれぞれ正しく扱う。
  bool articleMatches(String articleToken, String form) {
    final a = articleToken.toLowerCase();
    if (!isArticle(a)) {
      return true;
    }
    if (isAlwaysPlural) {
      return gender == NounGender.masculine
          ? const {'los', 'unos'}.contains(a)
          : const {'las', 'unas'}.contains(a);
    }
    if (!isPluralForm(form) &&
        gender == NounGender.feminine &&
        article == 'el') {
      return const {'el', 'un', 'al', 'del'}.contains(a);
    }
    return gender == NounGender.masculine
        ? masculineArticles.contains(a)
        : feminineArticles.contains(a);
  }

  /// [wrongArticle] を、この名詞の性に合う冠詞に直したもの
  /// （例：leche に el → la、una → una のまま、al → a la）
  String correctArticleFor(String wrongArticle, String form) {
    final a = wrongArticle.toLowerCase();
    final plural = isPluralForm(form);
    final elException =
        !plural && gender == NounGender.feminine && article == 'el';
    final m = gender == NounGender.masculine || elException;
    switch (a) {
      case 'el' || 'la':
        return plural ? (m ? 'los' : 'las') : article;
      case 'los' || 'las':
        return m ? 'los' : 'las';
      case 'un' || 'una':
        return plural ? (m ? 'unos' : 'unas') : (m ? 'un' : 'una');
      case 'unos' || 'unas':
        return m ? 'unos' : 'unas';
      case 'al':
        return plural ? (m ? 'a los' : 'a las') : (m ? 'al' : 'a la');
      case 'del':
        return plural ? (m ? 'de los' : 'de las') : (m ? 'del' : 'de la');
      default:
        return article;
    }
  }
}
