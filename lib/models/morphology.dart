import '../models/noun_gender.dart';
import '../models/question.dart';

/// 動詞の時制（初期段階は直説法現在形のみ。将来的に過去形・未来形・接続法を拡張可能）。
enum VerbTense {
  presentIndicative('直説法現在形');

  const VerbTense(this.labelJa);
  final String labelJa;
}

/// 中南米スペイン語を基準とした 5 主語区分（vosotros は含めない）。
enum VerbSubject {
  yo(
    key: 'yo',
    labelEs: 'yo',
    promptSubjectEs: 'Yo',
    pronounJa: '私は',
    fullLabelJa: '私は',
  ),
  tu(
    key: 'tu',
    labelEs: 'tú',
    promptSubjectEs: 'Tú',
    pronounJa: '君は',
    fullLabelJa: '君は',
  ),
  elEllaUsted(
    key: 'el',
    labelEs: 'él / ella / usted',
    promptSubjectEs: 'Ella',
    pronounJa: '彼女は',
    fullLabelJa: '彼・彼女・あなたは',
  ),
  nosotros(
    key: 'nos',
    labelEs: 'nosotros / nosotras',
    promptSubjectEs: 'Nosotros',
    pronounJa: '私たちは',
    fullLabelJa: '私たちは',
  ),
  ellosUstedes(
    key: 'ellos',
    labelEs: 'ellos / ellas / ustedes',
    promptSubjectEs: 'Ellos',
    pronounJa: '彼らは',
    fullLabelJa: '彼ら・彼女ら・あなたたちは',
  );

  const VerbSubject({
    required this.key,
    required this.labelEs,
    required this.promptSubjectEs,
    required this.pronounJa,
    required this.fullLabelJa,
  });

  final String key;
  final String labelEs;
  final String promptSubjectEs;
  final String pronounJa;
  final String fullLabelJa;
}

/// 動詞の活用分類
enum VerbConjugationKind {
  regularAr('規則動詞・-ar型'),
  regularEr('規則動詞・-er型'),
  regularIr('規則動詞・-ir型'),
  stemChanging('語幹変化動詞'),
  irregular('不規則動詞'),
  reflexiveRegular('再帰動詞（規則型）'),
  reflexiveIrregular('再帰動詞（語幹変化・不規則）'),
  gustarType('gustar型（3人称単数・複数）'),
  impersonal('非人称動詞（hay）');

  const VerbConjugationKind(this.labelJa);
  final String labelJa;

  bool get hasFiveSubjects =>
      this != VerbConjugationKind.gustarType &&
      this != VerbConjugationKind.impersonal;
}

/// 1つの主語に対する活用行データ
class VerbConjugationRow {
  const VerbConjugationRow({
    required this.subject,
    required this.form,
    required this.stem,
    required this.ending,
    required this.meaningJa,
    required this.exampleEs,
    required this.exampleJa,
    this.reflexivePronoun,
    this.isIrregular = false,
  });

  final VerbSubject subject;

  /// 完全な活用表記（例："como", "me llamo"）
  final String form;

  /// 再帰代名詞（例："me"）。非再帰動詞は null
  final String? reflexivePronoun;

  /// 語幹（視覚ハイライト用）
  final String stem;

  /// 活用語尾（視覚ハイライト用）
  final String ending;

  /// 「私は食べる」などの主語つき日本語訳
  final String meaningJa;

  /// 主語つき例文（例："Yo como pan."）
  final String exampleEs;

  /// 例文の日本語訳
  final String exampleJa;

  /// 規則活用と異なる不規則・語幹変化を含むか
  final bool isIrregular;
}

/// 動詞の活用パラダイム全体
class VerbParadigm {
  const VerbParadigm({
    required this.itemId,
    required this.infinitive,
    required this.kind,
    required this.explanationJa,
    this.tense = VerbTense.presentIndicative,
    this.rows = const [],
    this.specialForms = const [],
  });

  final String itemId;
  final String infinitive;
  final VerbConjugationKind kind;
  final String explanationJa;
  final VerbTense tense;

  /// 5主語の活用一覧（gustar型・impersonal では空）
  final List<VerbConjugationRow> rows;

  /// gustar型・impersonal 用の確認済み活用・例文一覧
  final List<
          ({String labelJa, String formEs, String exampleEs, String exampleJa})>
      specialForms;

  bool get isRegular =>
      kind == VerbConjugationKind.regularAr ||
      kind == VerbConjugationKind.regularEr ||
      kind == VerbConjugationKind.regularIr;
}

/// 名詞の性・冠詞・単複変化データ
class NounInflection {
  const NounInflection({
    required this.itemId,
    required this.gender,
    required this.singular,
    required this.plural,
    required this.defArticleSg,
    required this.defArticlePl,
    required this.indefArticleSg,
    required this.indefArticlePl,
    this.isAlwaysPlural = false,
    this.isInvariablePlural = false,
    this.noteJa,
  });

  final String itemId;
  final NounGender gender;
  final String singular;
  final String? plural;
  final String defArticleSg;
  final String defArticlePl;
  final String indefArticleSg;
  final String indefArticlePl;

  /// vacaciones のように常に複数形で使う名詞か
  final bool isAlwaysPlural;

  /// lunes などのように単数と複数で語尾が変わらない名詞か
  final bool isInvariablePlural;

  /// 冠詞の例外（el agua 等）や不可算・常時複数の補足説明
  final String? noteJa;

  bool get hasPlural => plural != null;
}

/// 形容詞の性数変化データ
class AdjectiveInflection {
  const AdjectiveInflection({
    required this.itemId,
    required this.mascSg,
    required this.femSg,
    required this.mascPl,
    required this.femPl,
    required this.isGenderInvariable,
    required this.examples,
  });

  final String itemId;
  final String mascSg;
  final String? femSg;
  final String mascPl;
  final String? femPl;

  /// grande / fácil のように男性・女性で語尾が変わらない形容詞か
  final bool isGenderInvariable;

  /// 例文リスト（表記・日本語説明）
  final List<({String labelJa, String spanish, String japanese})> examples;
}

/// 所有形容詞・指示詞・疑問詞・熟語などの変化表
class SimpleInflectionTable {
  const SimpleInflectionTable({
    required this.itemId,
    required this.titleJa,
    this.noteJa,
    required this.entries,
  });

  final String itemId;
  final String titleJa;
  final String? noteJa;
  final List<
      ({
        String labelJa,
        String formEs,
        String? exampleEs,
        String? exampleJa
      })> entries;
}

/// 動的に生成された活用・変化問題
class GeneratedFormQuestion {
  const GeneratedFormQuestion({
    required this.question,
    required this.formKey,
    this.blankTemplateEs,
    this.isReverseEsToJa = false,
    this.customDistractors,
    this.hintJa,
  });

  final Question question;
  final String formKey;

  /// 選択・入力時の空欄ヒント文（例："Tú ＿＿＿＿."）
  final String? blankTemplateEs;

  /// スペイン語 → 日本語 の逆方向問題（選択式専用）か
  final bool isReverseEsToJa;

  /// 同単語の活用形・変化形など専用の誤答選択肢（日→西・西→日どちらでも指定可能）
  final List<String>? customDistractors;

  final String? hintJa;
}
