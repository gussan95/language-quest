import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../logic/answer_checker.dart';
import '../logic/grammar_explainer.dart';
import '../logic/morphology_engine.dart';
import '../logic/review_level.dart';
import '../logic/srs_rules.dart';
import '../logic/study_session.dart';
import '../models/noun_gender.dart';
import '../models/question.dart';
import 'compact_buttons.dart';
import 'gender_text.dart';
import 'grammar_explanation_card.dart';
import 'speech_widgets.dart';

/// 問題種別に応じた解答案内文を返す（通常学習・クイック復習で共有）。
String studyInstructionFor(ContentRepository content, Question question) {
  if (WordQuestionGenerator.isConjugationId(question.questionId)) {
    return '空欄に入る正しい活用形をスペイン語で入力してください。';
  }
  if (WordQuestionGenerator.isInflectionId(question.questionId)) {
    return '条件に合う正しいスペイン語の形を入力してください。';
  }
  if (!WordQuestionGenerator.isGeneratedId(question.questionId)) {
    if (question.questionType == QuestionType.word &&
        question.targetItemIds.length == 1) {
      final item = content.itemById(question.targetItemIds.first);
      if (item != null && MorphologyEngine.requiresDefiniteArticle(item)) {
        return '次の意味のスペイン語を定冠詞つきで入力してください。';
      }
    }
    return '次の日本語をスペイン語で入力してください。';
  }
  final item = question.targetItemIds.length == 1
      ? content.itemById(question.targetItemIds.first)
      : null;
  if (item?.type == 'verb') {
    return '次の意味のスペイン語（動詞の原形）を入力してください。';
  }
  if (item?.noun != null) {
    return '次の意味のスペイン語を定冠詞つきで入力してください。';
  }
  return '次の意味のスペイン語（基本形）を入力してください。';
}

/// 単一評価対象の問題で、下部固定操作領域に横並びで表示する「覚えてる」「出題しない」行。
/// 評価対象が複数または0件の場合は null を返す（複数語では各単語行内に横並び表示する）。
Widget? buildBottomKnownExcludeRow(
  BuildContext context, {
  required StudySession session,
  required VoidCallback onStateChanged,
  VoidCallback? onAfterAction,
}) {
  if (!session.isChecked || session.isFinished) {
    return null;
  }
  final evaluatedIds = session.current.evaluatedItemIds;
  if (evaluatedIds.length != 1) {
    return null;
  }
  final itemId = evaluatedIds.first;
  final question = session.current.question;
  final forms = question.targetWordForms[itemId];
  final formKey = (forms != null && forms.isNotEmpty) ? forms.first : itemId;
  final known = session.isKnown(itemId);
  final excluded = session.isExcluded(itemId);
  final canKnown = !session.isBusy &&
      (!SrsRules.isMaxed(session.stateFor(itemId)) || known);
  final canExclude = !session.isBusy;

  if (!canKnown && !known && !canExclude && !excluded) {
    return null;
  }

  return KnownExcludeActionRow(
    knownKey: Key('known_$formKey'),
    excludeKey: Key('exclude_$formKey'),
    knownLabel: known ? '覚えてる（段階15にする）' : '覚えてる',
    excludeLabel: excluded ? '出題しない（今後は出さない）' : '出題しない',
    knownSelected: known,
    excludeSelected: excluded,
    knownTooltip: known ? 'もう一度押すと取り消し' : '確定すると最大段階（段階15・90日間隔）にします',
    excludeTooltip:
        excluded ? 'もう一度押すと取り消し' : '確定すると、この単語は今後出題しません（単語一覧から戻せます）',
    onKnown: canKnown
        ? () {
            session.toggleKnown(itemId);
            onStateChanged();
            onAfterAction?.call();
          }
        : null,
    onExclude: canExclude
        ? () {
            session.toggleExcluded(itemId);
            onStateChanged();
            onAfterAction?.call();
          }
        : null,
  );
}

/// 解答確認後の判定結果・正解例・単語別判定・覚えてる/出題しない・解説を構築する共通ヘルパー。
///
/// [hideSingleItemActions] が true の場合、評価対象が1語のみのときは各行内の
/// 「覚えてる」「出題しない」を隠し、呼び出し側の下部固定操作領域（[buildBottomKnownExcludeRow]）で
/// 重複なく1か所に表示する。
List<Widget> buildStudyFeedbackWidgets(
  BuildContext context, {
  required ContentRepository content,
  required StudySession session,
  required bool answeredByChoice,
  required VoidCallback onStateChanged,
  VoidCallback? onAfterAction,
  bool compact = false,
  bool hideSingleItemActions = false,
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final result = session.checkResult!;
  final question = session.current.question;
  final evaluated = session.current.evaluatedItemIds.toSet();
  final verdict = result.verdict;
  final isCorrect = verdict == SentenceVerdict.correct;
  final hideInlineActions = hideSingleItemActions && evaluated.length == 1;

  final (String verdictText, Color verdictColor) = switch (verdict) {
    SentenceVerdict.correct => ('正解！', Colors.green.shade700),
    SentenceVerdict.wordsCorrectSentenceDiffers => (
        '単語は合っていますが、文全体が正解例と異なります',
        Colors.orange.shade800
      ),
    SentenceVerdict.incorrect => ('間違いがあります', Colors.red.shade700),
  };

  final grammarExplanations = GrammarExplainer.analyze(
    question: question,
    result: result,
    content: content,
    itemJudgments: session.judgments,
  );
  final collapseParadigms =
      compact || grammarExplanations.length > 1 || MediaQuery.sizeOf(context).height < 640;

  return [
    SizedBox(height: compact ? 6 : 8),
    // 判定見出し + 正解例 + 音声ボタンをコンパクトに集約
    Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: verdictColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: verdictColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isCorrect ? Icons.check_circle : Icons.error_outline,
                color: verdictColor,
                size: 18,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  verdictText,
                  key: const Key('verdictText'),
                  style: (compact
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.titleMedium)
                      ?.copyWith(
                    color: verdictColor,
                    fontWeight: FontWeight.bold,
                    height: 1.2,
                  ),
                ),
              ),
              SpeakButton(
                key: const Key('speakAnswer'),
                text: question.answerEs,
                label: '正解例',
                iconSize: compact ? 22 : 24,
                onDone: onAfterAction,
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '正解：',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Expanded(
                child: Text(
                  question.answerEs,
                  key: const Key('answerText'),
                  style: (compact
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleLarge)
                      ?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: compact ? 17 : 19,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
          if (result.input.trim().isNotEmpty &&
              (!isCorrect || result.specialCharOmitted))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('回答：', style: theme.textTheme.bodySmall),
                  Expanded(
                    child: Text(
                      result.input.trim(),
                      key: const Key('inputText'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (result.accentDiffers && !result.specialCharOmitted)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'アクセント記号（á, é, ñ など）に注意しましょう',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Colors.amber.shade900,
                ),
              ),
            ),
          if (question.acceptedAnswers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '別解：${question.acceptedAnswers.join(' / ')}',
                    style: theme.textTheme.bodySmall,
                  ),
                  for (final (i, alt) in question.acceptedAnswers.indexed)
                    SpeakButton(
                      key: Key('speakAlt_$i'),
                      text: alt,
                      label: '別解 $alt',
                      iconSize: 18,
                      onDone: onAfterAction,
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
    for (final exp in grammarExplanations)
      GrammarExplanationCard(
        explanation: exp,
        compact: compact,
        collapseParadigm: collapseParadigms,
      ),
    SizedBox(height: compact ? 6 : 8),
    Text(
      '単語ごとの判定（タップで修正できます）',
      style: theme.textTheme.labelSmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.bold,
      ),
    ),
    const SizedBox(height: 3),
    for (final itemId in question.targetItemIds)
      ItemJudgmentTile(
        key: Key('item_$itemId'),
        form: question.targetWordForms[itemId]!.first,
        meaning: content.itemById(itemId)?.meaningJa ?? '',
        noun: content.nouns[itemId],
        genderError: result.genderErrors[itemId]?.message,
        correct: session.judgments[itemId] ?? false,
        evaluated: evaluated.contains(itemId),
        levelChange: evaluated.contains(itemId)
            ? _compactLevelSummary(
                session.previewChange(
                  itemId,
                  answeredByChoice: answeredByChoice,
                ),
              )
            : null,
        onTap: session.isBusy
            ? null
            : () {
                session.toggleItem(itemId);
                onStateChanged();
                onAfterAction?.call();
              },
        onSpoken: onAfterAction,
        known: session.isKnown(itemId),
        alreadyExcluded: session.isAlreadyExcluded(itemId),
        excluded: session.isExcluded(itemId),
        hideActions: hideInlineActions,
        onExclude: hideInlineActions ||
                session.isBusy ||
                !evaluated.contains(itemId)
            ? null
            : () {
                session.toggleExcluded(itemId);
                onStateChanged();
                onAfterAction?.call();
              },
        onKnown: hideInlineActions ||
                session.isBusy ||
                !evaluated.contains(itemId) ||
                (SrsRules.isMaxed(session.stateFor(itemId)) &&
                    !session.isKnown(itemId))
            ? null
            : () {
                session.toggleKnown(itemId);
                onStateChanged();
                onAfterAction?.call();
              },
      ),
    if (verdict != SentenceVerdict.correct)
      CheckboxListTile(
        key: const Key('sentenceAccepted'),
        dense: true,
        visualDensity: const VisualDensity(vertical: -3),
        contentPadding: EdgeInsets.zero,
        value: session.sentenceAccepted,
        onChanged: session.isBusy
            ? null
            : (v) {
                session.setSentenceAccepted(v ?? false);
                onStateChanged();
                onAfterAction?.call();
              },
        title: const Text(
          '自分の解答も正しい表現として扱う',
          style: TextStyle(fontSize: 13),
        ),
        controlAffinity: ListTileControlAffinity.leading,
      ),
    if (question.explanationJa.trim().isNotEmpty) ...[
      const SizedBox(height: 4),
      Text(
        question.explanationJa,
        key: const Key('explanationText'),
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: compact ? 12.5 : 13,
          height: 1.3,
        ),
      ),
    ],
  ];
}

String? _compactLevelSummary(LevelChange? change) {
  if (change == null) return null;
  if (change.excluded) return change.summary;
  if (change.known) return change.summary;
  return change.summary;
}

class ItemJudgmentTile extends StatelessWidget {
  const ItemJudgmentTile({
    super.key,
    required this.form,
    required this.meaning,
    required this.noun,
    required this.genderError,
    required this.correct,
    required this.evaluated,
    required this.levelChange,
    required this.onTap,
    this.onSpoken,
    this.known = false,
    this.onKnown,
    this.alreadyExcluded = false,
    this.excluded = false,
    this.onExclude,
    this.hideActions = false,
  });

  final String form;
  final String meaning;
  final NounInfo? noun;
  final String? genderError;
  final bool correct;
  final bool evaluated;
  final String? levelChange;
  final VoidCallback? onTap;
  final VoidCallback? onSpoken;
  final bool known;
  final VoidCallback? onKnown;
  final bool alreadyExcluded;
  final bool excluded;
  final VoidCallback? onExclude;
  final bool hideActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = correct ? Colors.green.shade700 : Colors.red.shade700;
    final showActions = !hideActions &&
        (onKnown != null || known || onExclude != null || excluded);

    final meaningText = evaluated
        ? meaning
        : alreadyExcluded
            ? '$meaning（出題しない単語のため記録しません）'
            : '$meaning（このセッションで記録済みのため今回は記録しません）';

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    correct ? Icons.check_circle : Icons.cancel,
                    color: color,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 1,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          form,
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 15.5,
                          ),
                        ),
                        if (noun != null) ...[
                          NounWithArticle(
                            noun!,
                            colored: false,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          GenderLabel(noun!.gender, colored: false),
                        ],
                        Text(
                          meaningText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SpeakButton(
                    key: Key('speakWord_$form'),
                    text: form,
                    iconSize: 20,
                    onDone: onSpoken,
                  ),
                  Text(
                    correct ? '正解' : '不正解',
                    style: TextStyle(
                      color: color,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              if (noun?.articleNoteJa != null)
                Padding(
                  padding: const EdgeInsets.only(left: 24, top: 1),
                  child: Text(
                    noun!.articleNoteJa!,
                    key: Key('studyNounArticleNote_$form'),
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              if (genderError != null)
                Padding(
                  padding: const EdgeInsets.only(left: 24, top: 1),
                  child: Text(
                    '冠詞の性が違います：$genderError',
                    key: const Key('genderError'),
                    style: TextStyle(color: Colors.red.shade700, fontSize: 12),
                  ),
                ),
              if (levelChange != null)
                Padding(
                  padding: const EdgeInsets.only(left: 24, top: 1),
                  child: Text(
                    '定着段階 $levelChange',
                    style: TextStyle(color: color, fontSize: 12),
                  ),
                ),
              if (showActions)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: KnownExcludeActionRow(
                    knownKey: Key('known_$form'),
                    excludeKey: Key('exclude_$form'),
                    knownLabel: known ? '覚えてる（段階15にする）' : '覚えてる',
                    excludeLabel: excluded ? '出題しない（今後は出さない）' : '出題しない',
                    knownSelected: known,
                    excludeSelected: excluded,
                    showKnown: onKnown != null || known,
                    showExclude: onExclude != null || excluded,
                    knownTooltip: known
                        ? 'もう一度押すと取り消し'
                        : '確定すると最大段階（段階15・90日間隔）にします',
                    excludeTooltip: excluded
                        ? 'もう一度押すと取り消し'
                        : '確定すると、この単語は今後出題しません（単語一覧から戻せます）',
                    onKnown: onKnown,
                    onExclude: onExclude,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
