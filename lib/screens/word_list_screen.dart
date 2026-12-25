import 'package:flutter/material.dart';

import '../data/content_repository.dart';
import '../logic/form_catalog.dart';
import '../logic/progress_service.dart';
import '../logic/review_level.dart';
import '../logic/srs_rules.dart';
import '../models/learning_item.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/word_form.dart';
import '../speech/speech_services.dart';
import '../widgets/compact_buttons.dart';
import '../widgets/gender_text.dart';
import '../widgets/speech_widgets.dart';

/// 単語一覧画面で絞り込みに使用するカテゴリ。
enum WordListCategory {
  all('すべて', 'すべて'),
  unlearned('未学習', '未学習'),
  inProgress('学習途中', '学習途中'),
  readyForReview('初回復習待ち', '初回復習待ち'),
  shortTerm('短期(1〜4)', '短期定着（段階1〜4）'),
  midTerm('中期(5〜8)', '中期定着（段階5〜8）'),
  longTerm('長期(9〜15)', '長期定着（段階9〜15）'),
  known('覚えてる', '覚えてる'),
  excluded('出題しない', '出題しない');

  const WordListCategory(this.chipLabel, this.description);

  /// チップ上に表示する短縮ラベル。
  final String chipLabel;

  /// 絞り込み表示・空表示に使う説明用ラベル。
  final String description;
}

/// 単語 [itemId] がカテゴリ [category] に該当するかを判定する（学習状態・SRSデータは変更しない）。
bool matchesWordListCategory(
  WordListCategory category,
  String itemId,
  Progress progress, {
  FormCatalog? catalog,
}) {
  if (category == WordListCategory.all) {
    return true;
  }
  final isExcluded = progress.isExcluded(itemId);
  if (category == WordListCategory.excluded) {
    return isExcluded;
  }
  if (isExcluded) {
    return false;
  }
  final state = catalog != null
      ? catalog.summarizeItemState(itemId, progress)
      : progress.stateFor(itemId);
  final status = catalog != null
      ? catalog.summarizeLearningStatus(itemId, progress)
      : progress.learningStatusOf(itemId);
  switch (category) {
    case WordListCategory.all:
    case WordListCategory.excluded:
      return true;
    case WordListCategory.unlearned:
      return status == WordLearningStatus.unlearned;
    case WordListCategory.inProgress:
      return status == WordLearningStatus.inProgress;
    case WordListCategory.readyForReview:
      return status == WordLearningStatus.readyForReview;
    case WordListCategory.shortTerm:
      return status == WordLearningStatus.inSrs &&
          SrsRules.tierForStage(state.reviewStage < 0 ? 0 : state.reviewStage) ==
              RetentionTier.shortTerm;
    case WordListCategory.midTerm:
      return status == WordLearningStatus.inSrs &&
          SrsRules.tierForStage(state.reviewStage < 0 ? 0 : state.reviewStage) ==
              RetentionTier.midTerm;
    case WordListCategory.longTerm:
      return status == WordLearningStatus.inSrs &&
          SrsRules.tierForStage(state.reviewStage < 0 ? 0 : state.reviewStage) ==
              RetentionTier.longTerm;
    case WordListCategory.known:
      return SrsRules.isMaxed(state);
  }
}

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
  WordListCategory _selectedCategory = WordListCategory.all;

  void _selectCategory(WordListCategory category) {
    setState(() {
      if (category != WordListCategory.all && _selectedCategory == category) {
        _selectedCategory = WordListCategory.all;
      } else {
        _selectedCategory = category;
      }
    });
  }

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
    final catalog = FormCatalog.of(content);
    final previousForms = <String, MemoryState>{
      for (final f in catalog.formsFor(item.itemId))
        f.formId: progressService.formStateFor(f.formId),
    };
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
                previousFormStates: previousForms,
              ),
            );
          },
        ),
      ));
  }

  void _showWordDetail(LearningItem item) {
    final catalog = FormCatalog.of(content);
    final forms = catalog.formsFor(item.itemId);
    final progress = progressService.progress;
    final summaryState = catalog.summarizeItemState(item.itemId, progress);
    final summaryStatus =
        catalog.summarizeLearningStatus(item.itemId, progress);
    final now = progressService.now();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _WordDetailSheet(
        item: item,
        content: content,
        forms: forms,
        progress: progress,
        summaryState: summaryState,
        summaryStatus: summaryStatus,
        now: now,
      ),
    );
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
    final catalog = FormCatalog.of(content);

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
    var knownCount = 0;
    var excludedCount = 0;

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) {
        excludedCount++;
        continue;
      }
      final state = catalog.summarizeItemState(item.itemId, progress);
      if (SrsRules.isMaxed(state)) {
        knownCount++;
      }
      final status = catalog.summarizeLearningStatus(item.itemId, progress);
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

    final totalCount = content.items.length;
    final filteredByDifficulty = <int, List<LearningItem>>{};
    var visibleWordCount = 0;
    for (final difficulty in difficulties) {
      final matched = [
        for (final item in byDifficulty[difficulty]!)
          if (matchesWordListCategory(
            _selectedCategory,
            item.itemId,
            progress,
            catalog: catalog,
          ))
            item,
      ];
      if (matched.isNotEmpty) {
        filteredByDifficulty[difficulty] = matched;
        visibleWordCount += matched.length;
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
                    'もう覚えている単語は「覚えてる」で段階15（90日間隔）にできます。各マークをタップすると絞り込めます。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _StatusChip(
                        key: const Key('allCount'),
                        color: theme.colorScheme.primary,
                        label: 'すべて $totalCount',
                        selected: _selectedCategory == WordListCategory.all,
                        onTap: () => _selectCategory(WordListCategory.all),
                      ),
                      _StatusChip(
                        key: const Key('unlearnedCount'),
                        color: theme.colorScheme.outline,
                        label: '未学習 $unlearnedCount',
                        selected:
                            _selectedCategory == WordListCategory.unlearned,
                        onTap: () => _selectCategory(WordListCategory.unlearned),
                      ),
                      _StatusChip(
                        key: const Key('inProgressCount'),
                        color: Colors.blue.shade700,
                        label: '学習途中 $inProgressCount',
                        selected:
                            _selectedCategory == WordListCategory.inProgress,
                        onTap: () =>
                            _selectCategory(WordListCategory.inProgress),
                      ),
                      _StatusChip(
                        key: const Key('readyCount'),
                        color: Colors.teal.shade700,
                        label: '初回復習待ち $readyCount',
                        selected: _selectedCategory ==
                            WordListCategory.readyForReview,
                        onTap: () =>
                            _selectCategory(WordListCategory.readyForReview),
                      ),
                      _StatusChip(
                        key: const Key('shortTermCount'),
                        color: Colors.orange.shade800,
                        label: '短期(1〜4) $shortCount',
                        selected:
                            _selectedCategory == WordListCategory.shortTerm,
                        onTap: () => _selectCategory(WordListCategory.shortTerm),
                      ),
                      _StatusChip(
                        key: const Key('midTermCount'),
                        color: Colors.amber.shade900,
                        label: '中期(5〜8) $midCount',
                        selected: _selectedCategory == WordListCategory.midTerm,
                        onTap: () => _selectCategory(WordListCategory.midTerm),
                      ),
                      _StatusChip(
                        key: const Key('longTermCount'),
                        color: Colors.green.shade700,
                        label: '長期(9〜15) $longCount',
                        selected:
                            _selectedCategory == WordListCategory.longTerm,
                        onTap: () => _selectCategory(WordListCategory.longTerm),
                      ),
                      _StatusChip(
                        key: const Key('knownCount'),
                        color: Colors.indigo.shade700,
                        label: '覚えてる $knownCount',
                        selected: _selectedCategory == WordListCategory.known,
                        onTap: () => _selectCategory(WordListCategory.known),
                      ),
                      _StatusChip(
                        key: const Key('excludedCount'),
                        color: theme.colorScheme.outline,
                        label: '出題しない $excludedCount',
                        selected:
                            _selectedCategory == WordListCategory.excluded,
                        onTap: () => _selectCategory(WordListCategory.excluded),
                      ),
                    ],
                  ),
                  if (_selectedCategory != WordListCategory.all) ...[
                    const SizedBox(height: 10),
                    Text(
                      '絞り込み中：${_selectedCategory.description}（再タップで解除）',
                      key: const Key('activeCategoryFilterLabel'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (visibleWordCount == 0)
            Card(
              key: const Key('emptyFilteredWords'),
              margin: const EdgeInsets.only(top: 16),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Text(
                      '「${_selectedCategory.description}」に該当する単語はありません',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('clearCategoryFilterButton'),
                      onPressed: () => _selectCategory(WordListCategory.all),
                      child: const Text('絞り込みを解除'),
                    ),
                  ],
                ),
              ),
            ),
          for (final difficulty in difficulties)
            if (filteredByDifficulty.containsKey(difficulty)) ...[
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
              for (final item in filteredByDifficulty[difficulty]!)
                _WordTile(
                  key: Key('word_${item.itemId}'),
                  item: item,
                  state: catalog.summarizeItemState(item.itemId, progress),
                  status:
                      catalog.summarizeLearningStatus(item.itemId, progress),
                  formCount: catalog.formsFor(item.itemId).length,
                  now: now,
                  genderErrors: progress.genderErrorCounts[item.itemId] ?? 0,
                  genderPending:
                      progress.genderReviewPending.contains(item.itemId),
                  locked: difficulty > playerLevel,
                  excluded: progress.isExcluded(item.itemId),
                  onTap: () => _showWordDetail(item),
                  onKnown: _saving ||
                          progress.isExcluded(item.itemId) ||
                          SrsRules.isMaxed(
                            catalog.summarizeItemState(item.itemId, progress),
                          )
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
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? color : Colors.transparent,
        borderRadius: borderRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: borderRadius,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: color, width: selected ? 1.5 : 1.0),
              borderRadius: borderRadius,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const Icon(Icons.check, size: 14, color: Colors.white),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : color,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WordTile extends StatelessWidget {
  const _WordTile({
    super.key,
    required this.item,
    required this.state,
    required this.status,
    required this.formCount,
    required this.now,
    required this.genderErrors,
    required this.genderPending,
    required this.locked,
    this.onTap,
    this.onKnown,
    this.excluded = false,
    this.onToggleExcluded,
  });

  final LearningItem item;
  final MemoryState state;
  final WordLearningStatus status;
  final int formCount;
  final DateTime now;
  final int genderErrors;
  final bool genderPending;
  final bool locked;
  final VoidCallback? onTap;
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
          onTap: onTap,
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
              if (formCount > 1)
                Text(
                  '管理形態：$formCount形態（タップして詳細）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              const SizedBox(height: 6),
              KnownExcludeActionRow(
                knownKey: Key('known_${item.itemId}'),
                excludeKey: Key('exclude_${item.itemId}'),
                knownLabel: '覚えてる',
                excludeLabel: excluded ? '出題に戻す' : '出題しない',
                excludeSelected: excluded,
                showKnown: onKnown != null,
                onKnown: onKnown,
                onExclude: onToggleExcluded,
                minHeight: 48,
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

/// 単語行タップ時に表示する形態別SRSの詳細ボトムシート。
class _WordDetailSheet extends StatelessWidget {
  const _WordDetailSheet({
    required this.item,
    required this.content,
    required this.forms,
    required this.progress,
    required this.summaryState,
    required this.summaryStatus,
    required this.now,
  });

  final LearningItem item;
  final ContentRepository content;
  final List<WordFormEntry> forms;
  final Progress progress;
  final MemoryState summaryState;
  final WordLearningStatus summaryStatus;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final overallStage = ReviewLevel.of(summaryState);
    final overallLabel = switch (summaryStatus) {
      WordLearningStatus.unlearned => '未学習',
      WordLearningStatus.inProgress => '学習途中',
      WordLearningStatus.readyForReview => '初回復習待ち',
      WordLearningStatus.inSrs => '$overallStage / ${ReviewLevel.max}',
    };

    return SafeArea(
      child: ConstrainedBox(
        key: Key('wordDetailSheet_${item.itemId}'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.noun != null)
                        NounWithArticle(
                          item.noun!,
                          colored: false,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      else
                        Text(
                          item.word,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      Text(item.meaningJa, style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
                SpeakButton(
                  text: item.noun == null
                      ? item.word
                      : '${item.noun!.article} ${item.word}',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '全体定着段階：$overallLabel（必須形態の最低段階）',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
            if (item.noun?.articleNoteJa != null) ...[
              const SizedBox(height: 4),
              Text(item.noun!.articleNoteJa!, style: theme.textTheme.bodySmall),
            ],
            const Divider(height: 20),
            Text(
              '形態別の定着状況（${forms.length}形態）',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            for (final form in forms) _buildFormRow(context, form),
          ],
        ),
      ),
    );
  }

  Widget _buildFormRow(BuildContext context, WordFormEntry form) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fs = progress.formStateFor(form.formId);
    final stage = ReviewLevel.of(fs);
    final challengeReady = SrsRules.requiresTyping(fs);

    final String stageText;
    final String intervalText;
    final Color color;
    if (!fs.learned) {
      stageText = '未学習';
      intervalText = '-';
      color = scheme.outline;
    } else if (fs.isReadyForFirstReview) {
      stageText = '初回復習待ち';
      intervalText = '未開始';
      color = Colors.teal.shade700;
    } else {
      stageText = '$stage / ${ReviewLevel.max}';
      intervalText = ReviewLevel.intervalLabel(stage);
      color = challengeReady
          ? Colors.green.shade700
          : (fs.reviewStage >= SrsRules.sentenceMinStage
              ? Colors.amber.shade900
              : Colors.orange.shade800);
    }

    return Container(
      key: Key('formRow_${form.formId}'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  FormCatalog.of(content).displaySurfaceFor(form, content),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(form.labelJa, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                stageText,
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
              Text('周期：$intervalText', style: theme.textTheme.bodySmall),
              if (challengeReady)
                Container(
                  margin: const EdgeInsets.only(top: 2),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'チャレンジ可',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.green.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
