import '../logic/answer_checker.dart';
import 'question.dart';

/// 選択式問題の出題方向。
enum ChoiceDirection {
  /// 日本語からスペイン語を選ぶ
  jaToEs,

  /// スペイン語から日本語訳を選ぶ（単語単体問題で利用）
  esToJa,
}

/// 文章・単語内の各選択位置の種類。
enum ChoiceSlotKind {
  /// 学習対象の単語・表現（SRS 評価対象）
  target,

  /// 名詞の前の冠詞（el / la / los / las / un / una / al / del 等）
  article,

  /// 学習対象外の補助語（数詞・接続詞・前置詞後の代名詞など）
  helper,

  /// 固有名詞などの固定表示トークン（タップ選択なし）
  fixed,
}

/// 選択式問題の 1 つの選択位置（または固定表示）。
class ChoiceSlot {
  const ChoiceSlot({
    required this.index,
    required this.leadingText,
    required this.trailingText,
    required this.correctOption,
    required this.options,
    required this.itemIds,
    required this.kind,
  });

  final int index;

  /// スロット直前に付く記号・空白（例："¿", " ", ""）
  final String leadingText;

  /// スロット直後に付く記号・空白（例：".", ", ", "? "）
  final String trailingText;

  /// 基準正解の文字列（句読点を含まない）
  final String correctOption;

  /// 選択肢一覧（1問の回答中は順序を固定する。fixed の場合は [correctOption] のみ）
  final List<String> options;

  /// このスロットに関連する学習対象 ID（0 個以上）
  final List<String> itemIds;

  final ChoiceSlotKind kind;

  bool get isFixed => kind == ChoiceSlotKind.fixed;

  ChoiceSlot copyWith({List<String>? options}) {
    return ChoiceSlot(
      index: index,
      leadingText: leadingText,
      trailingText: trailingText,
      correctOption: correctOption,
      options: options != null ? List.unmodifiable(options) : this.options,
      itemIds: itemIds,
      kind: kind,
    );
  }
}

/// 選択式として構築された 1 問分のデータ（回答中の表示順を固定する）。
class ChoiceQuestion {
  const ChoiceQuestion({
    required this.question,
    required this.direction,
    required this.slots,
  });

  final Question question;
  final ChoiceDirection direction;
  final List<ChoiceSlot> slots;

  /// ユーザーが選択操作を行うスロット番号の一覧（左から順）
  List<int> get interactiveSlotIndices => [
        for (final slot in slots)
          if (!slot.isFixed) slot.index
      ];

  /// 単一単語を選んで即採点できる 4 択単語問題か
  bool get isSingleStepWord =>
      question.questionType == QuestionType.word &&
      interactiveSlotIndices.length == 1;

  /// 選択済みリストから、句読点・固有名詞を含めた文文字列を組み立てる。
  String assemble(List<String?> selections) {
    final buffer = StringBuffer();
    for (final slot in slots) {
      final token =
          slot.isFixed ? slot.correctOption : (selections[slot.index] ?? '');
      buffer
        ..write(slot.leadingText)
        ..write(token)
        ..write(slot.trailingText);
    }
    return buffer.toString().trim();
  }
}

/// 選択式問題の採点結果と画面表示用の位置別正誤情報。
class ChoiceEvaluation {
  const ChoiceEvaluation({
    required this.checkResult,
    required this.slotCorrect,
    required this.selectedOptions,
    required this.assembledSentence,
    required this.wrongCorrections,
  });

  final AnswerCheckResult checkResult;

  /// 各スロットの正誤（[ChoiceQuestion.slots] と同じ長さ）
  final List<bool> slotCorrect;

  /// 確定時の各スロット選択内容
  final List<String?> selectedOptions;

  /// ユーザーが組み立てた文
  final String assembledSentence;

  /// 誤答したスロットの添字 → 正しい表記
  final Map<int, String> wrongCorrections;
}
