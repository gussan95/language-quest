import '../models/choice_question.dart';
import '../models/noun_gender.dart';
import 'answer_checker.dart';

/// 選択式問題における回答を一括採点し、スロット別および学習対象別の正誤を返す。
class ChoiceEvaluator {
  ChoiceEvaluator._();

  static ChoiceEvaluation evaluate({
    required ChoiceQuestion choiceQuestion,
    required List<String?> selections,
    Map<String, NounInfo> nouns = const {},
  }) {
    final question = choiceQuestion.question;
    final slots = choiceQuestion.slots;

    if (choiceQuestion.direction == ChoiceDirection.esToJa) {
      final selected = selections.isNotEmpty ? (selections.first ?? '') : '';
      final correct = selected == slots.first.correctOption;
      final itemId = question.targetItemIds.first;
      return ChoiceEvaluation(
        checkResult: AnswerCheckResult(
          input: selected,
          exactMatch: correct,
          accentDiffers: false,
          itemResults: Map.unmodifiable({itemId: correct}),
        ),
        slotCorrect: List.unmodifiable([correct]),
        selectedOptions: List.unmodifiable([selected]),
        assembledSentence: selected,
        wrongCorrections: correct
            ? const {}
            : Map.unmodifiable({0: slots.first.correctOption}),
      );
    }

    final effectiveSelections = <String?>[
      for (final slot in slots)
        slot.isFixed
            ? slot.correctOption
            : (slot.index < selections.length ? selections[slot.index] : null),
    ];
    final assembled = choiceQuestion.assemble(effectiveSelections);
    final base = AnswerChecker.check(
      question,
      assembled,
      nouns: nouns,
    );

    final slotCorrect = <bool>[];
    final wrongCorrections = <int, String>{};
    for (final slot in slots) {
      if (slot.isFixed) {
        slotCorrect.add(true);
        continue;
      }
      final sel = effectiveSelections[slot.index] ?? '';
      final ok = base.exactMatch || _tokensEqualStrict(sel, slot.correctOption);
      slotCorrect.add(ok);
      if (!ok) {
        wrongCorrections[slot.index] = slot.correctOption;
      }
    }

    // 学習対象 ID ごとの正誤を決定する：
    // - exactMatch（許容別解含む）なら全ターゲット正解
    // - そうでなければ各ターゲットに関連付くスロットの正誤を見る
    //   - 同一単語が複数回出現し 1 箇所でも誤答があれば不正解を優先
    //   - 1 スロットが複数 itemId を包含する場合（例: Soy de）は base.itemResults も参照し、
    //     実際に含まれている単語（例: de）まで誤答にしない
    //   - 冠詞の性誤りが検出された名詞は不正解にする
    final itemResults = <String, bool>{};
    for (final itemId in question.targetItemIds) {
      if (base.exactMatch) {
        itemResults[itemId] = true;
        continue;
      }
      if (base.genderErrors.containsKey(itemId)) {
        itemResults[itemId] = false;
        continue;
      }
      final linkedSlots =
          slots.where((s) => s.itemIds.contains(itemId)).toList();
      if (linkedSlots.isEmpty) {
        itemResults[itemId] = base.itemResults[itemId] ?? false;
        continue;
      }
      var allLinkedCorrect = true;
      for (final slot in linkedSlots) {
        if (slotCorrect[slot.index]) {
          continue;
        }
        // 複数 itemId を含むフレーズスロットでのみ部分一致（関係ない語を誤答にしない）を救済
        if (slot.itemIds.length > 1 && (base.itemResults[itemId] ?? false)) {
          continue;
        }
        allLinkedCorrect = false;
        break;
      }
      itemResults[itemId] =
          allLinkedCorrect && !base.genderErrors.containsKey(itemId);
    }

    return ChoiceEvaluation(
      checkResult: AnswerCheckResult(
        input: assembled,
        exactMatch: base.exactMatch,
        accentDiffers: base.accentDiffers,
        itemResults: Map.unmodifiable(itemResults),
        genderErrors: base.genderErrors,
      ),
      slotCorrect: List.unmodifiable(slotCorrect),
      selectedOptions: List.unmodifiable(effectiveSelections),
      assembledSentence: assembled,
      wrongCorrections: Map.unmodifiable(wrongCorrections),
    );
  }

  static bool _tokensEqualStrict(String a, String b) {
    final ta = AnswerChecker.tokenize(a, foldAccents: false);
    final tb = AnswerChecker.tokenize(b, foldAccents: false);
    if (ta.length != tb.length || ta.isEmpty) {
      return false;
    }
    for (var i = 0; i < ta.length; i++) {
      if (ta[i] != tb[i]) {
        return false;
      }
    }
    return true;
  }
}
