import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../logic/progress_service.dart';
import '../logic/review_level.dart';
import '../logic/srs_rules.dart';
import '../models/learning_item.dart';
import '../models/memory_state.dart';
import '../speech/speech_services.dart';
import '../widgets/gender_text.dart';
import '../widgets/speech_widgets.dart';

/// 単語一覧：各単語の学習状態・定着段階（1〜15）・復習間隔・次回復習目安を表示する。
/// 従来の習熟度％表示は行わず、単語難易度 Lv.1〜Lv.5 と SRS 定着段階を明確に区別する。
class WordListScreen extends StatefulWidget {
  const WordListScreen({
    super.key,
    required this.content,
    required this.progressService,
  });

  final ContentRepository content;
  final ProgressService progressService;

  @override
  State<WordListScreen> createState() => _WordListScreenState();
}

class _WordListScreenState extends State<WordListScreen> {
  ContentRepository get content => widget.content;

  ProgressService get progressService => widget.progressService;

  bool _saving = false;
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

  Future<bool> _runSave(Future<bool> Function() action) async {
    if (_saving) {
      return false;
    }
    setState(() => _saving = true);
    final saved = await action();
    if (!mounted) {
      return false;
    }
    setState(() => _saving = false);
    if (!saved) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('保存できませんでした')));
    }
    return saved;
  }

  /// 「覚えてる」：最大段階（段階15・90日間隔）にして、取り消せるようにメッセージを出す
  Future<void> _markKnown(LearningItem item) async {
    final previous = progressService.stateFor(item.itemId);
    final genderPending =
        progressService.progress.genderReviewPending.contains(item.itemId);
    if (!await _runSave(() => progressService.markKnown(item.itemId)) ||
        !mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        key: const Key('knownSnackBar'),
        content: Text(
          '「${item.word}」を${ReviewLevel.describe(ReviewLevel.max)}にしました',
        ),
        action: SnackBarAction(
          key: const Key('undoKnown'),
          label: '元に戻す',
          onPressed: () {
            _runSave(
              () => progressService.restoreItem(
                previous,
                genderPending: genderPending,
              ),
            );
          },
        ),
      ));
  }

  /// 「出題しない」に入れる／出題に戻す（取り消せるようにメッセージを出す）
  Future<void> _setExcluded(LearningItem item, bool excluded) async {
    if (!await _runSave(
          () => progressService.setExcluded(item.itemId, excluded),
        ) ||
        !mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        key: const Key('excludeSnackBar'),
        content: Text(excluded
            ? '「${item.word}」を出題しないようにしました'
            : '「${item.word}」を出題に戻しました'),
        action: SnackBarAction(
          key: const Key('undoExclude'),
          label: '元に戻す',
          onPressed: () {
            _runSave(
              () => progressService.setExcluded(item.itemId, !excluded),
            );
          },
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = progressService.progress;
    final now = progressService.now();
    final playerLevel = progressService.playerLevel;

    final byDifficulty = <int, List<LearningItem>>{};
    for (final item in content.items) {
      byDifficulty.putIfAbsent(item.difficultyLevel, () => []).add(item);
    }
    final difficulties = byDifficulty.keys.toList()..sort();

    var unlearnedCount = 0;
    var inProgressCount = 0;
    var readyCount = 0;
    var shortCount = 0;
    var midCount = 0;
    var longCount = 0;
    var excludedCount = 0;

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) {
        excludedCount++;
        continue;
      }
      final state = progress.stateFor(item.itemId);
      final status = progress.learningStatusOf(item.itemId);
      switch (status) {
        case WordLearningStatus.unlearned:
          unlearnedCount++;
        case WordLearningStatus.inProgress:
          inProgressCount++;
        case WordLearningStatus.readyForReview:
          readyCount++;
        case WordLearningStatus.inSrs:
          final tier = SrsRules.tierForStage(
            state.reviewStage < 0 ? 0 : state.reviewStage,
          );
          switch (tier) {
            case RetentionTier.shortTerm:
              shortCount++;
            case RetentionTier.midTerm:
              midCount++;
            case RetentionTier.longTerm:
              longCount++;
          }
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('単語一覧')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('定着状況（15段階SRS）', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    '学習モードを完了すると「初回復習待ち」になり、定着モードで初めて回答すると段階1（15秒）からSRSが始まります。'
                    '段階5〜8では文章問題、段階9〜15では入力式が必須になります（最高段階15は90日間隔）。'
                    'もう覚えている単語は「覚えてる」で段階15（90日間隔）にできます。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _StatusChip(
                        key: const Key('unlearnedCount'),
                        color: theme.colorScheme.outline,
                        label: '未学習 $unlearnedCount',
                      ),
                      if (inProgressCount > 0)
                        _StatusChip(
                          key: const Key('inProgressCount'),
                          color: Colors.blue.shade700,
                          label: '学習途中 $inProgressCount',
                        ),
                      _StatusChip(
                        key: const Key('readyCount'),
                        color: Colors.teal.shade700,
                        label: '初回復習待ち $readyCount',
                      ),
                      _StatusChip(
                        key: const Key('shortTermCount'),
                        color: Colors.orange.shade800,
                        label: '短期(1〜4) $shortCount',
                      ),
                      _StatusChip(
                        key: const Key('midTermCount'),
                        color: Colors.amber.shade900,
                        label: '中期(5〜8) $midCount',
                      ),
                      _StatusChip(
                        key: const Key('longTermCount'),
                        color: Colors.green.shade700,
                        label: '長期(9〜15) $longCount',
                      ),
                      _StatusChip(
                        key: const Key('excludedCount'),
                        color: theme.colorScheme.outline,
                        label: '出題しない $excludedCount',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          for (final difficulty in difficulties) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 4),
              child: Text(
                difficulty <= playerLevel
                    ? '単語難易度 Lv.$difficulty'
                    : '単語難易度 Lv.$difficulty（プレイヤーLv.$difficultyで解放）',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: difficulty <= playerLevel
                      ? null
                      : theme.colorScheme.outline,
                ),
              ),
            ),
            for (final item in byDifficulty[difficulty]!)
              _WordTile(
                key: Key('word_${item.itemId}'),
                item: item,
                state: progress.stateFor(item.itemId),
                status: progress.learningStatusOf(item.itemId),
                now: now,
                genderErrors: progress.genderErrorCounts[item.itemId] ?? 0,
                genderPending:
                    progress.genderReviewPending.contains(item.itemId),
                locked: difficulty > playerLevel,
                excluded: progress.isExcluded(item.itemId),
                onKnown: _saving ||
                        progress.isExcluded(item.itemId) ||
                        SrsRules.isMaxed(progress.stateFor(item.itemId))
                    ? null
                    : () => _markKnown(item),
                onToggleExcluded: _saving
                    ? null
                    : () =>
                        _setExcluded(item, !progress.isExcluded(item.itemId)),
              ),
          ],
        ],
      ),
    );
  }
}

Color _statusColor(
  BuildContext context,
  MemoryState state,
  WordLearningStatus status,
) {
  if (state.learned && state.inImmediateQueue) {
    return Colors.red.shade700;
  }
  switch (status) {
    case WordLearningStatus.unlearned:
      return Theme.of(context).colorScheme.outline;
    case WordLearningStatus.inProgress:
      return Colors.blue.shade700;
    case WordLearningStatus.readyForReview:
      return Colors.teal.shade700;
    case WordLearningStatus.inSrs:
      final stage = state.reviewStage < 0 ? 0 : state.reviewStage;
      if (stage >= SrsRules.typingRequiredMinStage) {
        return Colors.green.shade700;
      }
      if (stage >= SrsRules.sentenceMinStage) {
        return Colors.amber.shade900;
      }
      return Colors.orange.shade800;
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    super.key,
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(label, style: TextStyle(color: color)),
    );
  }
}

class _WordTile extends StatelessWidget {
  const _WordTile({
    super.key,
    required this.item,
    required this.state,
    required this.status,
    required this.now,
    required this.genderErrors,
    required this.genderPending,
    required this.locked,
    this.onKnown,
    this.excluded = false,
    this.onToggleExcluded,
  });

  final LearningItem item;
  final MemoryState state;
  final WordLearningStatus status;
  final DateTime now;
  final int genderErrors;
  final bool genderPending;
  final bool locked;
  final VoidCallback? onKnown;
  final bool excluded;
  final VoidCallback? onToggleExcluded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stageLevel = ReviewLevel.of(state);
    final color = excluded
        ? theme.colorScheme.outline
        : _statusColor(context, state, status);
    final inProgress = status == WordLearningStatus.inProgress;
    final stateDesc = ReviewLevel.describeState(state, inProgress: inProgress);
    final remainingText = ReviewLevel.remaining(
      state,
      now,
      inProgress: inProgress,
    );

    final String avatarText = switch (status) {
      WordLearningStatus.unlearned => '-',
      WordLearningStatus.inProgress => '学',
      WordLearningStatus.readyForReview => '待',
      WordLearningStatus.inSrs => '$stageLevel',
    };

    final String statusLine;
    if (excluded) {
      statusLine = '出題しない（$stateDesc のまま停止中）';
    } else if (status == WordLearningStatus.inSrs) {
      final tier = ReviewLevel.tierLabel(stageLevel);
      final interval = ReviewLevel.intervalLabel(stageLevel);
      final q = state.inImmediateQueue ? '・即復習' : '';
      statusLine = '定着段階：$stageLevel / ${ReviewLevel.max}（$interval）$q　[$tier]';
    } else {
      statusLine = stateDesc;
    }

    return Opacity(
      opacity: excluded || (locked && status == WordLearningStatus.unlearned)
          ? 0.6
          : 1,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: color.withValues(alpha: 0.15),
            child: Text(
              avatarText,
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
          ),
          title: _title(context),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                statusLine,
                key: Key('status_${item.itemId}'),
                style: TextStyle(color: color, fontWeight: FontWeight.w500),
              ),
              if (!excluded)
                Text(
                  remainingText,
                  style: theme.textTheme.bodySmall,
                ),
              if (item.noun?.articleNoteJa != null)
                Text(
                  item.noun!.articleNoteJa!,
                  key: Key('nounNote_${item.itemId}'),
                  style: theme.textTheme.bodySmall,
                ),
              if (genderErrors > 0)
                Text(
                  genderPending
                      ? '冠詞ミス $genderErrors回（優先して復習中）'
                      : '冠詞ミス $genderErrors回',
                  key: Key('genderErrors_${item.itemId}'),
                  style: theme.textTheme.bodySmall,
                ),
              Wrap(
                spacing: 4,
                children: [
                  if (onKnown != null)
                    TextButton.icon(
                      key: Key('known_${item.itemId}'),
                      style: _compact,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('覚えてる'),
                      onPressed: onKnown,
                    ),
                  TextButton.icon(
                    key: Key('exclude_${item.itemId}'),
                    style: _compact,
                    icon: Icon(
                      excluded ? Icons.replay : Icons.block,
                      size: 18,
                    ),
                    label: Text(excluded ? '出題に戻す' : '出題しない'),
                    onPressed: onToggleExcluded,
                  ),
                ],
              ),
            ],
          ),
          trailing: Text(
            '○${state.correctCount} ×${state.incorrectCount}',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ),
    );
  }

  static final ButtonStyle _compact = TextButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 8),
  );

  Widget _title(BuildContext context) {
    final noun = item.noun;
    final speak = SpeakButton(
      key: Key('speak_${item.itemId}'),
      text: noun == null ? item.word : '${noun.article} ${noun.word}',
    );
    if (noun == null) {
      return Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${item.word}　${item.meaningJa}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          speak,
        ],
      );
    }
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        NounWithArticle(
          noun,
          key: Key('noun_${item.itemId}'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(item.meaningJa,
            style: const TextStyle(fontWeight: FontWeight.bold)),
        GenderLabel(noun.gender),
        speak,
      ],
    );
  }
}
