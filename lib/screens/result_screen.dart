import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../logic/review_level.dart';
import '../logic/study_session.dart';
import '../models/noun_gender.dart';
import '../speech/speech_services.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/gender_text.dart';
import '../widgets/speech_widgets.dart';

class ResultScreen extends StatefulWidget {
  const ResultScreen({
    super.key,
    required this.result,
    this.content,
    this.allReviewsCompleted = false,
    this.remainingOtherScopeMessage,
    this.onReturnHome,
  });

  final SessionResult result;

  /// 単語名の表示に使う（なければ単語IDを表示）
  final ContentRepository? content;

  /// 期限到来・即復習・初回復習待ちを含めた定着対象をすべて終えたか
  final bool allReviewsCompleted;

  /// 別カテゴリ（長期記憶チャレンジまたは通常定着）に残っている復習対象の案内
  final String? remainingOtherScopeMessage;

  /// ホームへ戻ったときにホーム画面の集計を再計算させるための通知
  final VoidCallback? onReturnHome;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  SpeechServices? _speech;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speech = SpeechScope.maybeOf(context);
  }

  @override
  void dispose() {
    _speech?.tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final content = widget.content;
    final theme = Theme.of(context);
    final seenChangeIds = <String>{};

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          widget.onReturnHome?.call();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('復習結果'),
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      if (widget.allReviewsCompleted) ...[
                        Card(
                          key: const Key('allReviewsCompletedCard'),
                          color: theme.colorScheme.primaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.check_circle,
                                  color: theme.colorScheme.onPrimaryContainer,
                                  size: 28,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    '全ての復習単語を終えました！',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color:
                                          theme.colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.remainingOtherScopeMessage != null) ...[
                        Card(
                          key: const Key('otherScopeRemainingNotice'),
                          color: theme.colorScheme.secondaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Text(
                              widget.remainingOtherScopeMessage!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          child: Column(
                            children: [
                              _ResultRow(
                                label: '回答した問題数',
                                value: '${result.answeredCount} 問',
                              ),
                              _ResultRow(
                                label: '正解数',
                                value: '${result.correctCount} 問',
                              ),
                              _ResultRow(
                                label: '不正解数',
                                value: '${result.incorrectCount} 問',
                              ),
                              _ResultRow(
                                label: '正答率',
                                value: '${result.accuracyPercent}%',
                              ),
                              _ResultRow(
                                label: '単語（正解 / 不正解）',
                                value:
                                    '${result.wordCorrectCount} / ${result.wordIncorrectCount} 語',
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (result.levelChanges.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('単語の定着段階の変化', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        for (final (i, change) in result.levelChanges.indexed)
                          _LevelChangeTile(
                            key: Key(seenChangeIds.add(change.itemId)
                                ? 'change_${change.itemId}'
                                : 'change_${change.itemId}_$i'),
                            speakKey: i == 0 ||
                                    result.levelChanges.indexWhere(
                                            (c) => c.itemId == change.itemId) ==
                                        i
                                ? Key('speakChange_${change.itemId}')
                                : Key('speakChange_${change.itemId}_$i'),
                            word: content?.itemById(change.itemId)?.word ??
                                change.itemId,
                            noun: content?.nouns[change.itemId],
                            change: change,
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 52,
                  child: FilledButton(
                    key: const Key('backToHomeButton'),
                    // Enter キーでホームに戻れるようにする
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(),
                    child: SingleLineButtonText(
                      'ホームに戻る',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(value, style: style?.copyWith(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

class _LevelChangeTile extends StatelessWidget {
  const _LevelChangeTile({
    super.key,
    this.speakKey,
    required this.word,
    required this.noun,
    required this.change,
  });

  final Key? speakKey;
  final String word;

  /// 名詞なら冠詞つき・性の色で表示する
  final NounInfo? noun;
  final LevelChange change;

  @override
  Widget build(BuildContext context) {
    final up = change.afterLevel > change.beforeLevel;
    final down = change.afterLevel < change.beforeLevel;
    final color = change.correct ? Colors.green.shade700 : Colors.red.shade700;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        up
            ? Icons.arrow_upward
            : down
                ? Icons.arrow_downward
                : Icons.arrow_forward,
        color: color,
      ),
      title: noun == null
          ? Text(word, style: const TextStyle(fontWeight: FontWeight.bold))
          : NounWithArticle(
              noun!,
              colored: false,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
      subtitle: Text(change.summary),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SpeakButton(
            key: speakKey,
            text: noun == null ? word : '${noun!.article} ${noun!.word}',
          ),
          Text(change.correct ? '正解' : '不正解', style: TextStyle(color: color)),
        ],
      ),
    );
  }
}
