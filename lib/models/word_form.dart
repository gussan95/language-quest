import 'morphology.dart';

/// 単語IDと形態タグを結合する安定した区切り文字。
const String formIdSeparator = '::';

/// 形態別SRSで管理する1つの形態（原形・活用形・性数変化形など）。
class WordFormEntry {
  const WordFormEntry({
    required this.formId,
    required this.itemId,
    required this.formTag,
    required this.surface,
    required this.labelJa,
    required this.posType,
    this.isRequired = true,
    this.isInfinitive = false,
    this.subject,
    this.tense,
    this.extraNoteJa,
  });

  /// 安定した形態ID（例：`verb_tener::present_1sg`）
  final String formId;

  /// 親となる [LearningItem.itemId]（例：`verb_tener`）
  final String itemId;

  /// 文法上の形態タグ（例：`infinitive`, `present_1sg`, `singular`, `plural`, `masc_sg`）
  final String formTag;

  /// 表示・照合に使う正規表記（例：`tengo`, `perros`, `bonita`）
  final String surface;

  /// 日本語の文法ラベル（例：`一人称単数・現在形`, `複数形`, `女性単数`）
  final String labelJa;

  /// 親単語の品詞タイプ（`verb`, `noun`, `adjective` 等）
  final String posType;

  /// 親単語の必須学習形態に含まれるか
  final bool isRequired;

  /// 動詞の原形（不定詞）か
  final bool isInfinitive;

  /// 動詞活用形の場合の主語区分
  final VerbSubject? subject;

  /// 動詞活用形の場合の時制
  final VerbTense? tense;

  /// 文法解説用の補足
  final String? extraNoteJa;

  static String makeId(String itemId, String formTag) =>
      '$itemId$formIdSeparator$formTag';

  static String parentItemIdOf(String formId) {
    final idx = formId.indexOf(formIdSeparator);
    return idx < 0 ? formId : formId.substring(0, idx);
  }

  static String? formTagOf(String formId) {
    final idx = formId.indexOf(formIdSeparator);
    return idx < 0 ? null : formId.substring(idx + formIdSeparator.length);
  }

  static bool isFormId(String id) => id.contains(formIdSeparator);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WordFormEntry &&
          runtimeType == other.runtimeType &&
          formId == other.formId;

  @override
  int get hashCode => formId.hashCode;

  @override
  String toString() => 'WordFormEntry($formId: $surface [$labelJa])';
}

/// 問題文中で回答対象となる形態の出現情報。
class FormTargetOccurrence {
  const FormTargetOccurrence({
    required this.formId,
    required this.itemId,
    required this.surface,
    this.tokenIndex,
  });

  final String formId;
  final String itemId;
  final String surface;
  final int? tokenIndex;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FormTargetOccurrence &&
          runtimeType == other.runtimeType &&
          formId == other.formId &&
          itemId == other.itemId &&
          surface == other.surface &&
          tokenIndex == other.tokenIndex;

  @override
  int get hashCode => Object.hash(formId, itemId, surface, tokenIndex);
}
