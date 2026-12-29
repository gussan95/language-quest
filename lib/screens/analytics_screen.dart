import 'package:flutter/material.dart';

import '../analytics/analytics_engine.dart';
import '../analytics/analytics_exporter.dart';
import '../analytics/analytics_models.dart';
import '../analytics/analytics_service.dart';
import '../backup/backup_file_service.dart';
import '../data/content_repository.dart';
import '../logic/form_catalog.dart';
import '../logic/progress_service.dart';
import '../logic/review_level.dart';
import '../logic/srs_rules.dart';
import '../widgets/compact_buttons.dart';

String _fmtPct(double? ratio) =>
    ratio == null ? 'データなし' : '${(ratio * 100).round()}%';

String _fmtNum(double? value, {String unit = '', int digits = 1}) =>
    value == null ? 'データなし' : '${value.toStringAsFixed(digits)}$unit';

String _fmtDuration(Duration? d, {bool hasRecorded = true}) {
  if (d == null || !hasRecorded) return 'データなし';
  final totalMinutes = d.inMinutes;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0) return '$hours時間$minutes分';
  if (minutes > 0) return '$minutes分';
  return '${d.inSeconds}秒';
}

String _fmtElapsedSec(double? sec) {
  if (sec == null) return 'データなし';
  if (sec < 60) return '${sec.round()}秒';
  if (sec < 3600) return '${(sec / 60).round()}分';
  if (sec < 86400) return '${(sec / 3600).toStringAsFixed(1)}時間';
  return '${(sec / 86400).toStringAsFixed(1)}日';
}

/// 学習分析画面（概要・記憶定着・苦手分析・学習履歴の4タブ構成）。
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({
    super.key,
    required this.content,
    required this.progressService,
    this.analyticsService,
    this.backupFileService,
  });

  final ContentRepository content;
  final ProgressService progressService;
  final AnalyticsService? analyticsService;
  final BackupFileService? backupFileService;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController =
      TabController(length: 4, vsync: this);
  AnalyticsPeriod _period = AnalyticsPeriod.days30;
  HistoryGranularity _granularity = HistoryGranularity.daily;
  bool _distByWord = false;
  WeaknessSort _weaknessSort = WeaknessSort.lowestAccuracy;
  bool _showLowSample = false;
  int _historyPageSize = 20;

  AnalyticsService? get _service =>
      widget.analyticsService ?? AnalyticsScope.maybeOf(context);

  BackupFileService? get _fileService =>
      widget.backupFileService ?? BackupFileScope.maybeOf(context);

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _export({required bool asCsv}) async {
    final service = _service;
    final snapshot = service?.snapshot ?? AnalyticsSnapshot.empty;
    final now = widget.progressService.now();
    final report = AnalyticsEngine.buildReport(
      content: widget.content,
      progress: widget.progressService.progress,
      snapshot: snapshot,
      now: now,
      period: _period,
      granularity: _granularity,
      weaknessSort: _weaknessSort,
    );
    final ext = asCsv ? 'csv' : 'json';
    final fileName = AnalyticsExporter.defaultFileName(now, extension: ext);
    final body = asCsv
        ? AnalyticsExporter.toCsvString(snapshot: snapshot, report: report)
        : AnalyticsExporter.toJsonString(
            snapshot: snapshot,
            report: report,
            exportedAt: now,
          );
    final mime = asCsv ? 'text/csv;charset=utf-8' : 'application/json;charset=utf-8';
    final fileService = _fileService;
    if (fileService != null && fileService.isSupported) {
      final ok = await fileService.saveTextFile(
        fileName: fileName,
        content: body,
        mimeType: mime,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ok ? '分析データを保存しました（$fileName）' : 'エクスポートに失敗しました。',
            ),
          ),
        );
      }
      return;
    }
    if (mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('分析データ（${ext.toUpperCase()}）'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: SelectableText(
                body.length > 4000 ? '${body.substring(0, 4000)}\n...(省略)' : body,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const SingleLineButtonText('閉じる'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    Widget buildBody(BuildContext context) {
      final snapshot = service?.snapshot ?? AnalyticsSnapshot.empty;
      final now = widget.progressService.now();
      final report = AnalyticsEngine.buildReport(
        content: widget.content,
        progress: widget.progressService.progress,
        snapshot: snapshot,
        now: now,
        period: _period,
        granularity: _granularity,
        weaknessSort: _weaknessSort,
      );

      return Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                for (final p in AnalyticsPeriod.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: Key('analyticsPeriod_${p.name}'),
                      label: Text(p.labelJa),
                      selected: _period == p,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _period = p),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(context, report),
                _buildRetentionTab(context, report),
                _buildWeaknessTab(context, report),
                _buildHistoryTab(context, report, snapshot),
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('学習分析'),
        actions: [
          PopupMenuButton<String>(
            key: const Key('analyticsExportMenu'),
            tooltip: '分析データをエクスポート',
            icon: const Icon(Icons.download_outlined),
            onSelected: (v) => _export(asCsv: v == 'csv'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'csv', child: Text('CSVでエクスポート')),
              PopupMenuItem(value: 'json', child: Text('JSONでエクスポート')),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: false,
          tabs: const [
            Tab(key: Key('analyticsTabOverview'), child: SingleLineButtonText('概要')),
            Tab(key: Key('analyticsTabRetention'), child: SingleLineButtonText('記憶定着')),
            Tab(key: Key('analyticsTabWeakness'), child: SingleLineButtonText('苦手分析')),
            Tab(key: Key('analyticsTabHistory'), child: SingleLineButtonText('学習履歴')),
          ],
        ),
      ),
      body: service != null
          ? ListenableBuilder(
              listenable: Listenable.merge([service, widget.progressService]),
              builder: (context, _) => buildBody(context),
            )
          : ListenableBuilder(
              listenable: widget.progressService,
              builder: (context, _) => buildBody(context),
            ),
    );
  }

  Widget _buildOverviewTab(BuildContext context, AnalyticsReport report) {
    return ListView(
      key: const Key('analyticsOverviewList'),
      padding: const EdgeInsets.all(12),
      children: [
        _SectionCard(
          title: '学習状況（現在）',
          subtitle: '期間切り替えに依存しない現在の記憶状態です。',
          children: [
            _MetricRow('総登録単語数', '${report.totalWords}語'),
            _MetricRow('学習開始済み単語数', '${report.startedWords}語'),
            _MetricRow('学習完了済み単語数', '${report.completedWords}語'),
            _MetricRow('学習済み形態数', '${report.learnedForms}形態'),
            _MetricRow('長期記憶到達（段階9〜15）', '${report.longTermWords}語 / ${report.longTermForms}形態'),
            _MetricRow('覚えてる登録', '${report.knownWords}語'),
            _MetricRow('出題しない登録', '${report.excludedWords}語'),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '学習実績（${report.period.labelJa}）',
          subtitle: '学習モードの回答は定着モードの正答率と分離して集計します。',
          children: [
            _MetricRow(
              '有効学習時間（推定）',
              _fmtDuration(
                report.totalStudyDuration,
                hasRecorded: report.hasAnyRecordedStudyTime,
              ),
            ),
            _MetricRow('復習回答数', '${report.answeredCount}問'),
            _MetricRow('復習正答率', _fmtPct(report.accuracy)),
            _MetricRow('新規学習完了', '${report.newWordsCompletedInPeriod}語 / ${report.newFormsCompletedInPeriod}形態'),
            _MetricRow('学習した日数', '${report.activeDays}日'),
            _MetricRow(
              '1日あたり平均学習時間',
              _fmtDuration(
                report.avgStudyPerActiveDay,
                hasRecorded: report.avgStudyPerActiveDay != null,
              ),
            ),
            if (report.specialCharOmittedCount > 0)
              _MetricRow('特殊文字省略での正解（別集計）', '${report.specialCharOmittedCount}回'),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '学習効率',
          subtitle: '分母が0の指標は「データなし」と表示します。',
          children: [
            _MetricRow('学習完了単語数／時間', _fmtNum(report.wordsPerHour, unit: '語/時')),
            _MetricRow('学習完了形態数／時間', _fmtNum(report.formsPerHour, unit: '形態/時')),
            _MetricRow('回答数／分', _fmtNum(report.answersPerMinute, unit: '問/分')),
            _MetricRow('初回復習正答率', _fmtPct(report.firstReviewAccuracy)),
            _MetricRow('長期記憶チャレンジ正答率', _fmtPct(report.longTermChallengeAccuracy)),
            _MetricRow(
              '初見文章正答率',
              _fmtPct(report.unseenSentenceStats.unseenAccuracy),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRetentionTab(BuildContext context, AnalyticsReport report) {
    final dist = _distByWord ? report.wordDistribution : report.formDistribution;
    final maxStageCount = dist.stageCounts.fold<int>(1, (m, c) => c > m ? c : m);
    final unit = _distByWord ? '語' : '形態';

    return ListView(
      key: const Key('analyticsRetentionList'),
      padding: const EdgeInsets.all(12),
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment<bool>(
              value: false,
              label: SingleLineButtonText('形態単位'),
            ),
            ButtonSegment<bool>(
              value: true,
              label: SingleLineButtonText('単語単位'),
            ),
          ],
          selected: {_distByWord},
          onSelectionChanged: (s) {
            if (s.isNotEmpty) setState(() => _distByWord = s.first);
          },
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '記憶区分サマリー（$_distByWordLabel）',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _MiniBadge('未学習', '${dist.unlearned}$unit', Colors.grey),
                _MiniBadge('学習中', '${dist.inProgress}$unit', Colors.blue),
                _MiniBadge('初回復習待ち', '${dist.readyForReview}$unit', Colors.teal),
                _MiniBadge('短期(1〜4)', '${dist.shortTerm}$unit', Colors.orange),
                _MiniBadge('中期(5〜8)', '${dist.midTerm}$unit', Colors.amber.shade800),
                _MiniBadge('長期(9〜15)', '${dist.longTerm}$unit', Colors.green.shade700),
                _MiniBadge('覚えてる', '${dist.known}$unit', Colors.indigo),
                _MiniBadge('出題しない', '${dist.excluded}$unit', Colors.blueGrey),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '15段階分布（タップで対象一覧）',
          children: [
            for (var i = 0; i < SrsRules.stageIntervals.length; i++)
              InkWell(
                onTap: dist.stageCounts[i] == 0
                    ? null
                    : () => _showStageItemsSheet(
                          context,
                          stageNumber: i + 1,
                          ids: dist.stageEntityIds[i],
                          isWord: _distByWord,
                        ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 58,
                        child: Text(
                          '段階${i + 1}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            minHeight: 14,
                            value: dist.stageCounts[i] / maxStageCount,
                            color: i + 1 >= SrsRules.typingRequiredMinStage
                                ? Colors.green.shade700
                                : (i + 1 >= SrsRules.sentenceMinStage
                                    ? Colors.amber.shade800
                                    : Colors.orange.shade700),
                            backgroundColor:
                                Theme.of(context).colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 54,
                        child: Text(
                          '${dist.stageCounts[i]}$unit',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '復習間隔別の記憶定着分析（回答前段階基準）',
          subtitle: '期限到達後と期限前を分離集計。回答数10未満は参考値。正式なSRS周期は自動変更しません。',
          children: [
            for (final s in report.srsStageStats)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '段階${s.stageNumber}（${s.intervalLabel}）${s.isReferenceOnly && s.dueAnswered > 0 ? ' [参考値]' : ''}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '期限後：${_fmtPct(s.dueAccuracy)}（${s.dueAnswered}回）',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                    Text(
                      '期限前：${_fmtPct(s.earlyAccuracy)}（${s.earlyAnswered}回）｜'
                      '実経過 平均${_fmtElapsedSec(s.avgElapsedSec)} / 中央値${_fmtElapsedSec(s.medianElapsedSec)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  String get _distByWordLabel => _distByWord ? '単語単位' : '形態単位';

  void _showStageItemsSheet(
    BuildContext context, {
    required int stageNumber,
    required List<String> ids,
    required bool isWord,
  }) {
    final catalog = FormCatalog.of(widget.content);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: [
            Text(
              '段階$stageNumber（${ReviewLevel.intervalLabel(stageNumber)}）：${ids.length}件',
              style: Theme.of(ctx)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            for (final id in ids.take(100))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  isWord
                      ? (widget.content.itemById(id)?.word ?? id)
                      : (() {
                          final f = catalog.formById(id);
                          return f != null
                              ? catalog.displaySurfaceFor(f, widget.content)
                              : id;
                        })(),
                ),
                subtitle: Text(
                  widget.content.itemById(id.split('::').first)?.meaningJa ?? '',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWeaknessTab(BuildContext context, AnalyticsReport report) {
    final list = _showLowSample ? report.lowSampleForms : report.weakFormsRanked;
    return ListView(
      key: const Key('analyticsWeaknessList'),
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<WeaknessSort>(
                initialValue: _weaknessSort,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '並び替え',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final s in WeaknessSort.values)
                    DropdownMenuItem(
                      value: s,
                      child: Text(
                        s.labelJa,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _weaknessSort = v);
                },
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('5回答未満'),
              selected: _showLowSample,
              onSelected: (v) => setState(() => _showLowSample = v),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: _showLowSample
              ? '回答数が少ない形態（参考：${list.length}件）'
              : '苦手形態ランキング（5回答以上：${list.length}件）',
          children: [
            if (list.isEmpty)
              Text(
                _showLowSample
                    ? '該当する形態はありません。'
                    : '5回以上回答した形態がまだありません。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            for (final row in list.take(40))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${row.displayLabel}（${row.meaningJa}）',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${row.answeredCount}回（×${row.incorrectCount}）｜段階${row.currentStage}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Text(
                      _fmtPct(row.accuracy),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: (row.accuracy ?? 1) < 0.7
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '品詞別正答率',
          children: [
            if (report.posStats.isEmpty) const Text('データなし'),
            for (final row in report.posStats)
              _MetricRow(
                '${row.labelJa}（${row.answeredCount}問）',
                _fmtPct(row.accuracy),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '文法・誤答分類別集計',
          subtitle: '1回の誤答が複数分類に該当する場合があるため、合計は誤答問題数と一致しないことがあります。',
          children: [
            if (report.errorCategoryStats.isEmpty) const Text('データなし'),
            for (final row in report.errorCategoryStats)
              _MetricRow(row.category.labelJa, '${row.count}件'),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '回答形式別分析',
          subtitle: '形式によって対象SRS段階が異なるため、単純比較だけで優劣を断定しないでください。',
          children: [
            if (report.formatStats.isEmpty) const Text('データなし'),
            for (final row in report.formatStats)
              _MetricRow(
                '${row.format.labelJa}（${row.answeredCount}回）',
                '${_fmtPct(row.accuracy)}｜${row.avgResponseTimeMs == null ? '時間未計測' : '${(row.avgResponseTimeMs! / 1000).toStringAsFixed(1)}秒'}',
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '初見文章・応用力分析',
          children: [
            _MetricRow(
              '初見文章（${report.unseenSentenceStats.unseenAnswered}問）',
              _fmtPct(report.unseenSentenceStats.unseenAccuracy),
            ),
            _MetricRow(
              '既出文章（${report.unseenSentenceStats.seenAnswered}問）',
              _fmtPct(report.unseenSentenceStats.seenAccuracy),
            ),
            _MetricRow(
              '固定文章（${report.unseenSentenceStats.fixedAnswered}問）',
              _fmtPct(report.unseenSentenceStats.fixedAccuracy),
            ),
            _MetricRow(
              'テンプレート生成（${report.unseenSentenceStats.templateAnswered}問）',
              _fmtPct(report.unseenSentenceStats.templateAccuracy),
            ),
            _MetricRow(
              '長期記憶チャレンジ（${report.unseenSentenceStats.challengeAnswered}問）',
              _fmtPct(report.unseenSentenceStats.challengeAccuracy),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '学習モード効果分析（定着モードと分離）',
          children: [
            _MetricRow(
              '学習モード正答率（${report.learnEffectiveness.learnAnswered}回）',
              _fmtPct(report.learnEffectiveness.learnAccuracy),
            ),
            _MetricRow(
              '最終入力テスト正答率',
              _fmtPct(report.learnEffectiveness.finalTypingAccuracy),
            ),
            _MetricRow(
              '活用形練習の不正解回数',
              '${report.learnEffectiveness.conjugationIncorrectCount}回',
            ),
            _MetricRow(
              '学習完了後の初回復習正答率',
              _fmtPct(report.learnEffectiveness.firstReviewAccuracy),
            ),
            _MetricRow(
              '1単語あたり平均学習時間',
              _fmtElapsedSec(report.learnEffectiveness.avgLearnSecondsPerWord),
            ),
            _MetricRow(
              '出題目安未到達フォールバック',
              '${report.learnEffectiveness.fallbackDueNotReachedCount}回',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHistoryTab(
    BuildContext context,
    AnalyticsReport report,
    AnalyticsSnapshot snapshot,
  ) {
    final series = report.historySeries;
    final visibleSeries = series.take(_historyPageSize).toList(growable: false);
    final maxAns = series.fold<int>(1, (m, r) => r.answeredCount > m ? r.answeredCount : m);

    return ListView(
      key: const Key('analyticsHistoryList'),
      padding: const EdgeInsets.all(12),
      children: [
        SegmentedButton<HistoryGranularity>(
          segments: [
            for (final g in HistoryGranularity.values)
              ButtonSegment<HistoryGranularity>(
                value: g,
                label: SingleLineButtonText(g.labelJa),
              ),
          ],
          selected: {_granularity},
          onSelectionChanged: (s) {
            if (s.isNotEmpty) setState(() => _granularity = s.first);
          },
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '学習推移（${_granularity.labelJa}）',
          subtitle: '正答率は総正解数÷総回答数で算出。記録なし期間は欠損として扱います。',
          children: [
            if (visibleSeries.isEmpty) const Text('対象期間の学習履歴がありません。'),
            for (final row in visibleSeries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          row.label,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${row.answeredCount}問｜${_fmtPct(row.accuracy)}｜'
                          '${row.hasRecordedTime ? _fmtDuration(Duration(seconds: row.studySeconds)) : '時間未計測'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        minHeight: 8,
                        value: row.answeredCount / maxAns,
                      ),
                    ),
                    Text(
                      '新規完了：${row.newWordsCompleted}語｜長期到達：${row.longTermReachedForms}形態',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            if (series.length > _historyPageSize)
              TextButton(
                onPressed: () => setState(() => _historyPageSize += 20),
                child: const SingleLineButtonText('さらに読み込む'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SectionCard(
          title: '直近の回答イベント（最新30件）',
          children: [
            if (snapshot.events.isEmpty) const Text('回答イベントはまだ記録されていません。'),
            for (final ev in snapshot.events.reversed.take(30))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      ev.correct ? Icons.check_circle_outline : Icons.cancel_outlined,
                      size: 16,
                      color: ev.correct
                          ? Colors.green.shade700
                          : Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${ev.dateKey}｜${ev.mode.labelJa}｜${ev.answerFormat.labelJa}｜${ev.anchorItemId}',
                        style: const TextStyle(fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    this.subtitle,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: theme.textTheme.labelSmall),
            ],
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge(this.label, this.value, this.color);

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
