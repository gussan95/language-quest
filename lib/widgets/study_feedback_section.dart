import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../logic/answer_checker.dart';
import '../logic/grammar_explainer.dart';
import '../logic/srs_rules.dart';
import '../logic/study_session.dart';
import '../models/noun_gender.dart';
import '../models/question.dart';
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
    return '次の日本語をスペイン語で入力してください。';
  }
  final item = question.targetItemIds.length == 1
      ? content.itemById(question.targetItemIds.first)
      : null;
  if (item?.type == 'verb') {
    return '次の意味のスペイン語（動詞の原形）を入力してください。';
  }
  if (item?.noun != null) {
    return '次の意味のスペイン語を入力してください（冠詞つきでも正解）。';
  }
  return '次の意味のスペイン語（基本形）を入力してください。';
}

/// 解答確認後の判定結果・正解例・単語別判定・覚えてる/出題しない・解説を構築する共通ヘルパー。
List<Widget> buildStudyFeedbackWidgets(
  BuildContext context, {
  required ContentRepository content,
  required StudySession session,
  required bool answeredByChoice,
  required VoidCallback onStateChanged,
  VoidCallback? onAfterAction,
  bool compact = false,
}) {
  final theme = Theme.of(context);
  final result = session.checkResult!;
  final question = session.current.question;
  final evaluated = session.current.evaluatedItemIds.toSet();
  final verdict = result.verdict;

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

  return [
    SizedBox(height: compact ? 12 : 20),
    Text(
      verdictText,
      key: const Key('verdictText'),
      style: (compact ? theme.textTheme.titleMedium : theme.textTheme.titleLarge)
          ?.copyWith(color: verdictColor, fontWeight: FontWeight.bold),
    ),
    if (result.accentDiffers && !result.specialCharOmitted)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          'アクセント記号（á, é, ñ など）に注意しましょう',
          style: theme.textTheme.bodyMedium,
        ),
      ),
    for (final exp in grammarExplanations)
      GrammarExplanationCard(explanation: exp, compact: compact),
    SizedBox(height: compact ? 8 : 12),
    Text('正解例', style: theme.textTheme.labelLarge),
    Row(
      children: [
        Expanded(
          child: Text(
            question.answerEs,
            key: const Key('answerText'),
            style: (compact
                    ? theme.textTheme.titleLarge
                    : theme.textTheme.headlineSmall)
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        SpeakButton(
          key: const Key('speakAnswer'),
          text: question.answerEs,
          label: '正解例',
          iconSize: compact ? 24 : 28,
          onDone: onAfterAction,
        ),
      ],
    ),
    if (result.input.trim().isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('あなたの解答: ', style: theme.textTheme.bodyMedium),
            Expanded(
              child: Text(
                result.input.trim(),
                key: const Key('inputText'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    if (question.acceptedAnswers.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          '別解: ${question.acceptedAnswers.join(' / ')}',
          style: theme.textTheme.bodyMedium,
        ),
      ),
    if (question.acceptedAnswers.isNotEmpty)
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (i, alt) in question.acceptedAnswers.indexed)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SpeakButton(
                  key: Key('speakAlt_$i'),
                  text: alt,
                  label: '別解 $alt',
                  iconSize: 20,
                  onDone: onAfterAction,
                ),
                Text('別解${i + 1}', style: theme.textTheme.bodySmall),
              ],
            ),
        ],
      ),
    SizedBox(height: compact ? 10 : 16),
    Text('単語ごとの判定（タップで修正できます）', style: theme.textTheme.labelLarge),
    const SizedBox(height: 4),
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
            ? session
                .previewChange(
                  itemId,
                  answeredByChoice: answeredByChoice,
                )
                ?.summary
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
        onExclude: session.isBusy || !evaluated.contains(itemId)
            ? null
            : () {
                session.toggleExcluded(itemId);
                onStateChanged();
                onAfterAction?.call();
              },
        onKnown: session.isBusy ||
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
        contentPadding: EdgeInsets.zero,
        value: session.sentenceAccepted,
        onChanged: session.isBusy
            ? null
            : (v) {
                session.setSentenceAccepted(v ?? false);
                onStateChanged();
                onAfterAction?.call();
              },
        title: const Text('自分の解答も正しい表現として扱う'),
        controlAffinity: ListTileControlAffinity.leading,
      ),
    SizedBox(height: compact ? 8 : 12),
    Text(
      question.explanationJa,
      key: const Key('explanationText'),
      style: compact ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge,
    ),
  ];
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = correct ? Colors.green.shade700 : Colors.red.shade700;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: Icon(
        correct ? Icons.check_circle : Icons.cancel,
        color: color,
      ),
      title: noun == null
          ? Text(
              form,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            )
          : Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  form,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                NounWithArticle(
                  noun!,
                  colored: false,
                  style: const TextStyle(fontSize: 14),
                ),
                GenderLabel(noun!.gender, colored: false),
              ],
            ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            evaluated
                ? meaning
                : alreadyExcluded
                    ? '$meaning（出題しない単語のため記録しません）'
                    : '$meaning（このセッションで記録済みのため今回は記録しません）',
          ),
          if (noun?.articleNoteJa != null)
            Text(
              noun!.articleNoteJa!,
              key: Key('studyNounArticleNote_$form'),
              style: theme.textTheme.bodySmall,
            ),
          if (genderError != null)
            Text(
              '冠詞の性が違います：$genderError',
              key: const Key('genderError'),
              style: TextStyle(color: Colors.red.shade700, fontSize: 13),
            ),
          if (levelChange != null)
            Text(
              '定着段階 $levelChange',
              style: TextStyle(color: color, fontSize: 13),
            ),
          if (onKnown != null || known || onExclude != null || excluded)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (onKnown != null || known)
                    FilterChip(
                      key: Key('known_$form'),
                      label: Text(known ? '覚えてる（段階15にする）' : '覚えてる'),
                      tooltip:
                          known ? 'もう一度押すと取り消し' : '確定すると最大段階（段階15・90日間隔）にします',
                      selected: known,
                      showCheckmark: true,
                      visualDensity: VisualDensity.compact,
                      onSelected: onKnown == null ? null : (_) => onKnown!(),
                    ),
                  if (onExclude != null || excluded)
                    FilterChip(
                      key: Key('exclude_$form'),
                      label: Text(excluded ? '出題しない（今後は出さない）' : '出題しない'),
                      tooltip: excluded
                          ? 'もう一度押すと取り消し'
                          : '確定すると、この単語は今後出題しません（単語一覧から戻せます）',
                      selected: excluded,
                      showCheckmark: true,
                      visualDensity: VisualDensity.compact,
                      onSelected:
                          onExclude == null ? null : (_) => onExclude!(),
                    ),
                ],
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SpeakButton(
            key: Key('speakWord_$form'),
            text: form,
            onDone: onSpoken,
          ),
          Text(correct ? '正解' : '不正解', style: TextStyle(color: color)),
        ],
      ),
    );
  }
}
