import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../logic/form_catalog.dart';
import '../logic/review_level.dart';
import '../logic/srs_rules.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import 'analytics_models.dart';

enum AnalyticsPeriod {
  today('今日'),
  days7('過去7日間'),
  days30('過去30日間'),
  days90('過去90日間'),
  all('全期間');

  const AnalyticsPeriod(this.labelJa);

  final String labelJa;
}

enum HistoryGranularity {
  daily('日別'),
  weekly('週別'),
  monthly('月別');

  const HistoryGranularity(this.labelJa);

  final String labelJa;
}

enum WeaknessSort {
  lowestAccuracy('正答率が低い順'),
  mostIncorrect('不正解回数が多い順'),
  lowestStage('定着段階が低い順'),
  recentIncorrect('直近の不正解順'),
  mostAnswered('回答数が多い順');

  const WeaknessSort(this.labelJa);

  final String labelJa;
}

class MemoryDistributionSummary {
  const MemoryDistributionSummary({
    required this.unlearned,
    required this.inProgress,
    required this.readyForReview,
    required this.shortTerm,
    required this.midTerm,
    required this.longTerm,
    required this.known,
    required this.excluded,
    required this.stageCounts,
    required this.stageEntityIds,
  });

  final int unlearned;
  final int inProgress;
  final int readyForReview;
  final int shortTerm;
  final int midTerm;
  final int longTerm;
  final int known;
  final int excluded;

  /// 段階1〜15（添字 0〜14）の件数
  final List<int> stageCounts;

  /// 段階1〜15（添字 0〜14）ごとの対象IDリスト（タップ詳細用）
  final List<List<String>> stageEntityIds;
}

class SrsStageAccuracyStat {
  const SrsStageAccuracyStat({
    required this.stageNumber,
    required this.intervalLabel,
    required this.dueAnswered,
    required this.dueCorrect,
    required this.earlyAnswered,
    required this.earlyCorrect,
    required this.avgElapsedSec,
    required this.medianElapsedSec,
  });

  final int stageNumber;
  final String intervalLabel;
  final int dueAnswered;
  final int dueCorrect;
  final int earlyAnswered;
  final int earlyCorrect;
  final double? avgElapsedSec;
  final double? medianElapsedSec;

  int get dueIncorrect => dueAnswered - dueCorrect;
  int get earlyIncorrect => earlyAnswered - earlyCorrect;
  int get totalAnswered => dueAnswered + earlyAnswered;

  double? get dueAccuracy =>
      dueAnswered == 0 ? null : dueCorrect / dueAnswered;

  double? get earlyAccuracy =>
      earlyAnswered == 0 ? null : earlyCorrect / earlyAnswered;

  /// 回答数が10未満の場合は参考値として表示する。
  bool get isReferenceOnly => dueAnswered < 10;
}

class WeaknessRow {
  const WeaknessRow({
    required this.id,
    required this.formId,
    required this.itemId,
    required this.displayLabel,
    required this.meaningJa,
    required this.answeredCount,
    required this.correctCount,
    required this.incorrectCount,
    required this.currentStage,
    this.lastIncorrectAt,
  });

  final String id;
  final String formId;
  final String itemId;
  final String displayLabel;
  final String meaningJa;
  final int answeredCount;
  final int correctCount;
  final int incorrectCount;
  final int currentStage;
  final DateTime? lastIncorrectAt;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;
}

class CategoryAccuracyRow {
  const CategoryAccuracyRow({
    required this.key,
    required this.labelJa,
    required this.answeredCount,
    required this.correctCount,
  });

  final String key;
  final String labelJa;
  final int answeredCount;
  final int correctCount;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;
}

class ErrorCategoryRow {
  const ErrorCategoryRow({
    required this.category,
    required this.count,
  });

  final AnalyticsErrorCategory category;
  final int count;
}

class FormatAccuracyRow {
  const FormatAccuracyRow({
    required this.format,
    required this.answeredCount,
    required this.correctCount,
    required this.avgResponseTimeMs,
  });

  final AnalyticsAnswerFormat format;
  final int answeredCount;
  final int correctCount;
  final double? avgResponseTimeMs;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;
}

class HistorySeriesRow {
  const HistorySeriesRow({
    required this.label,
    required this.studySeconds,
    required this.answeredCount,
    required this.correctCount,
    required this.newWordsCompleted,
    required this.newFormsCompleted,
    required this.longTermReachedForms,
    required this.hasRecordedTime,
  });

  final String label;
  final int studySeconds;
  final int answeredCount;
  final int correctCount;
  final int newWordsCompleted;
  final int newFormsCompleted;
  final int longTermReachedForms;
  final bool hasRecordedTime;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;
}

class UnseenSentenceStats {
  const UnseenSentenceStats({
    required this.unseenAnswered,
    required this.unseenCorrect,
    required this.seenAnswered,
    required this.seenCorrect,
    required this.fixedAnswered,
    required this.fixedCorrect,
    required this.templateAnswered,
    required this.templateCorrect,
    required this.challengeAnswered,
    required this.challengeCorrect,
  });

  final int unseenAnswered;
  final int unseenCorrect;
  final int seenAnswered;
  final int seenCorrect;
  final int fixedAnswered;
  final int fixedCorrect;
  final int templateAnswered;
  final int templateCorrect;
  final int challengeAnswered;
  final int challengeCorrect;

  double? get unseenAccuracy =>
      unseenAnswered == 0 ? null : unseenCorrect / unseenAnswered;
  double? get seenAccuracy =>
      seenAnswered == 0 ? null : seenCorrect / seenAnswered;
  double? get fixedAccuracy =>
      fixedAnswered == 0 ? null : fixedCorrect / fixedAnswered;
  double? get templateAccuracy =>
      templateAnswered == 0 ? null : templateCorrect / templateAnswered;
  double? get challengeAccuracy =>
      challengeAnswered == 0 ? null : challengeCorrect / challengeAnswered;
}

class LearnModeEffectivenessStats {
  const LearnModeEffectivenessStats({
    required this.learnAnswered,
    required this.learnCorrect,
    required this.completedWords,
    required this.conjugationIncorrectCount,
    required this.finalTypingAnswered,
    required this.finalTypingCorrect,
    required this.firstReviewAnswered,
    required this.firstReviewCorrect,
    required this.fallbackDueNotReachedCount,
    required this.avgLearnSecondsPerWord,
  });

  final int learnAnswered;
  final int learnCorrect;
  final int completedWords;
  final int conjugationIncorrectCount;
  final int finalTypingAnswered;
  final int finalTypingCorrect;
  final int firstReviewAnswered;
  final int firstReviewCorrect;
  final int fallbackDueNotReachedCount;
  final double? avgLearnSecondsPerWord;

  double? get learnAccuracy =>
      learnAnswered == 0 ? null : learnCorrect / learnAnswered;
  double? get finalTypingAccuracy =>
      finalTypingAnswered == 0 ? null : finalTypingCorrect / finalTypingAnswered;
  double? get firstReviewAccuracy =>
      firstReviewAnswered == 0 ? null : firstReviewCorrect / firstReviewAnswered;
}

/// 学習分析画面・エクスポートで共有する統合レポート。
class AnalyticsReport {
  const AnalyticsReport({
    required this.period,
    required this.granularity,
    // 現在の記憶状態（期間切り替えで変動させない）
    required this.totalWords,
    required this.startedWords,
    required this.completedWords,
    required this.learnedForms,
    required this.longTermWords,
    required this.longTermForms,
    required this.knownWords,
    required this.excludedWords,
    required this.wordDistribution,
    required this.formDistribution,
    // 期間内の実績
    required this.totalStudyDuration,
    required this.hasAnyRecordedStudyTime,
    required this.answeredCount,
    required this.correctCount,
    required this.reviewAnsweredCount,
    required this.newWordsCompletedInPeriod,
    required this.newFormsCompletedInPeriod,
    required this.activeDays,
    required this.specialCharOmittedCount,
    // 効率指標
    required this.wordsPerHour,
    required this.formsPerHour,
    required this.answersPerMinute,
    required this.firstReviewAccuracy,
    required this.longTermChallengeAccuracy,
    required this.unseenSentenceStats,
    // 詳細分析
    required this.srsStageStats,
    required this.allFormStats,
    required this.weakFormsRanked,
    required this.lowSampleForms,
    required this.posStats,
    required this.errorCategoryStats,
    required this.formatStats,
    required this.learnEffectiveness,
    required this.historySeries,
  });

  final AnalyticsPeriod period;
  final HistoryGranularity granularity;

  final int totalWords;
  final int startedWords;
  final int completedWords;
  final int learnedForms;
  final int longTermWords;
  final int longTermForms;
  final int knownWords;
  final int excludedWords;
  final MemoryDistributionSummary wordDistribution;
  final MemoryDistributionSummary formDistribution;

  final Duration totalStudyDuration;
  final bool hasAnyRecordedStudyTime;
  final int answeredCount;
  final int correctCount;
  final int reviewAnsweredCount;
  final int newWordsCompletedInPeriod;
  final int newFormsCompletedInPeriod;
  final int activeDays;
  final int specialCharOmittedCount;

  final double? wordsPerHour;
  final double? formsPerHour;
  final double? answersPerMinute;
  final double? firstReviewAccuracy;
  final double? longTermChallengeAccuracy;
  final UnseenSentenceStats unseenSentenceStats;

  final List<SrsStageAccuracyStat> srsStageStats;
  final List<WeaknessRow> allFormStats;
  final List<WeaknessRow> weakFormsRanked;
  final List<WeaknessRow> lowSampleForms;
  final List<CategoryAccuracyRow> posStats;
  final List<ErrorCategoryRow> errorCategoryStats;
  final List<FormatAccuracyRow> formatStats;
  final LearnModeEffectivenessStats learnEffectiveness;
  final List<HistorySeriesRow> historySeries;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;

  Duration? get avgStudyPerActiveDay => activeDays == 0 || !hasAnyRecordedStudyTime
      ? null
      : Duration(milliseconds: totalStudyDuration.inMilliseconds ~/ activeDays);
}

/// 学習分析の計算エンジン（副作用なし・純粋関数）。
class AnalyticsEngine {
  AnalyticsEngine._();

  static const int defaultMinWeaknessAnswers = 5;

  static AnalyticsReport buildReport({
    required ContentRepository content,
    required Progress progress,
    required AnalyticsSnapshot snapshot,
    required DateTime now,
    AnalyticsPeriod period = AnalyticsPeriod.days30,
    HistoryGranularity granularity = HistoryGranularity.daily,
    int minWeaknessAnswers = defaultMinWeaknessAnswers,
    WeaknessSort weaknessSort = WeaknessSort.lowestAccuracy,
  }) {
    final catalog = FormCatalog.of(content);
    final cutoff = _periodStart(period, now);

    // 1. 現在の記憶状態（期間切り替えで変化させない）
    var startedWords = 0;
    var completedWords = 0;
    var longTermWords = 0;
    var knownWords = 0;
    var excludedWords = 0;

    var wUnlearned = 0;
    var wInProgress = 0;
    var wReady = 0;
    var wShort = 0;
    var wMid = 0;
    var wLong = 0;
    final wStageCounts = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final wStageIds = List.generate(SrsRules.stageIntervals.length, (_) => <String>[]);

    var learnedForms = 0;
    var longTermForms = 0;
    var fUnlearned = 0;
    var fInProgress = 0;
    var fReady = 0;
    var fShort = 0;
    var fMid = 0;
    var fLong = 0;
    var fKnown = 0;
    var fExcluded = 0;
    final fStageCounts = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final fStageIds = List.generate(SrsRules.stageIntervals.length, (_) => <String>[]);

    for (final item in content.items) {
      final isExcluded = progress.isExcluded(item.itemId);
      final wState = catalog.summarizeItemState(item.itemId, progress);
      final wStatus = catalog.summarizeLearningStatus(item.itemId, progress);
      final isKnown = wState.isSrsStarted && SrsRules.isMaxed(wState);

      if (isExcluded) {
        excludedWords++;
      } else if (isKnown) {
        knownWords++;
      }

      if (wStatus != WordLearningStatus.unlearned) {
        startedWords++;
      }
      if (wStatus == WordLearningStatus.readyForReview ||
          wStatus == WordLearningStatus.inSrs) {
        completedWords++;
      }
      if (!isExcluded) {
        switch (wStatus) {
          case WordLearningStatus.unlearned:
            wUnlearned++;
          case WordLearningStatus.inProgress:
            wInProgress++;
          case WordLearningStatus.readyForReview:
            wReady++;
          case WordLearningStatus.inSrs:
            final st = wState.reviewStage.clamp(0, SrsRules.lastStage);
            wStageCounts[st]++;
            wStageIds[st].add(item.itemId);
            switch (SrsRules.tierForStage(st)) {
              case RetentionTier.shortTerm:
                wShort++;
              case RetentionTier.midTerm:
                wMid++;
              case RetentionTier.longTerm:
                wLong++;
                longTermWords++;
            }
        }
      }

      for (final form in catalog.formsFor(item.itemId)) {
        final fs = progress.formStateFor(form.formId);
        if (isExcluded) {
          fExcluded++;
          continue;
        }
        if (fs.isSrsStarted || fs.inImmediateQueue) {
          learnedForms++;
          final st = fs.reviewStage.clamp(0, SrsRules.lastStage);
          fStageCounts[st]++;
          fStageIds[st].add(form.formId);
          if (SrsRules.isMaxed(fs)) {
            fKnown++;
          }
          switch (SrsRules.tierForStage(st)) {
            case RetentionTier.shortTerm:
              fShort++;
            case RetentionTier.midTerm:
              fMid++;
            case RetentionTier.longTerm:
              fLong++;
              longTermForms++;
          }
        } else if (fs.isReadyForFirstReview) {
          learnedForms++;
          fReady++;
        } else if (progress.activeLearnSession?.containsUnfinished(item.itemId) ==
            true) {
          fInProgress++;
        } else {
          fUnlearned++;
        }
      }
    }

    final wordDistribution = MemoryDistributionSummary(
      unlearned: wUnlearned,
      inProgress: wInProgress,
      readyForReview: wReady,
      shortTerm: wShort,
      midTerm: wMid,
      longTerm: wLong,
      known: knownWords,
      excluded: excludedWords,
      stageCounts: List.unmodifiable(wStageCounts),
      stageEntityIds: List<List<String>>.unmodifiable(
        [for (final list in wStageIds) List<String>.unmodifiable(list)],
      ),
    );

    final formDistribution = MemoryDistributionSummary(
      unlearned: fUnlearned,
      inProgress: fInProgress,
      readyForReview: fReady,
      shortTerm: fShort,
      midTerm: fMid,
      longTerm: fLong,
      known: fKnown,
      excluded: fExcluded,
      stageCounts: List<int>.unmodifiable(fStageCounts),
      stageEntityIds: List<List<String>>.unmodifiable(
        [for (final list in fStageIds) List<String>.unmodifiable(list)],
      ),
    );

    // 2. 期間内イベント・学習時間抽出
    final periodEvents = cutoff == null
        ? snapshot.events
        : snapshot.events
            .where((e) => !e.answeredAt.isBefore(cutoff))
            .toList(growable: false);
    final periodSpans = cutoff == null
        ? snapshot.timeSpans
        : snapshot.timeSpans
            .where((s) => !s.endAt.isBefore(cutoff))
            .toList(growable: false);

    final mergedDuration = StudyTimeSpan.mergedTotalDuration(periodSpans);
    final hasRecordedTime = periodSpans.isNotEmpty;

    // 3. 問題単位集計（学習モードと定着モードを分離し、二重計上を防ぐ）
    var retentionAnswered = 0;
    var retentionCorrect = 0;
    var specialCharOmittedCount = 0;
    var firstReviewAnswered = 0;
    var firstReviewCorrect = 0;
    var challengeAnswered = 0;
    var challengeCorrect = 0;
    final completedWordSet = <String>{};
    final completedFormSet = <String>{};
    final activeDateKeys = <String>{};

    var unseenAnswered = 0;
    var unseenCorrect = 0;
    var seenAnswered = 0;
    var seenCorrect = 0;
    var fixedAnswered = 0;
    var fixedCorrect = 0;
    var templateAnswered = 0;
    var templateCorrect = 0;

    // 学習モード専用
    var learnAnswered = 0;
    var learnCorrect = 0;
    var learnWordsCompleted = 0;
    var learnConjIncorrect = 0;
    var learnFinalTypingAns = 0;
    var learnFinalTypingOk = 0;
    var learnFallbackCount = 0;

    final srsDueAns = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final srsDueOk = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final srsEarlyAns = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final srsEarlyOk = List<int>.filled(SrsRules.stageIntervals.length, 0);
    final srsElapsedLists =
        List.generate(SrsRules.stageIntervals.length, (_) => <int>[]);

    final posAns = <String, int>{};
    final posOk = <String, int>{};
    final errCounts = <AnalyticsErrorCategory, int>{};
    final fmtAns = <AnalyticsAnswerFormat, int>{};
    final fmtOk = <AnalyticsAnswerFormat, int>{};
    final fmtRtSum = <AnalyticsAnswerFormat, int>{};
    final fmtRtCnt = <AnalyticsAnswerFormat, int>{};

    final periodFormAns = <String, int>{};
    final periodFormOk = <String, int>{};
    final periodFormLastWrong = <String, DateTime>{};

    for (final ev in periodEvents) {
      activeDateKeys.add(ev.dateKey);
      if (ev.specialCharOmitted) {
        specialCharOmittedCount++;
      }
      if (ev.completedWordItemId != null) {
        completedWordSet.add(ev.completedWordItemId!);
        if (ev.mode == AnalyticsMode.learn) {
          learnWordsCompleted++;
        }
        for (final f in catalog.formsFor(ev.completedWordItemId!)) {
          completedFormSet.add(f.formId);
        }
      }

      // 回答形式別集計（全モード区別）
      fmtAns[ev.answerFormat] = (fmtAns[ev.answerFormat] ?? 0) + 1;
      if (ev.correct) {
        fmtOk[ev.answerFormat] = (fmtOk[ev.answerFormat] ?? 0) + 1;
      }
      if (ev.responseTimeMs != null) {
        fmtRtSum[ev.answerFormat] =
            (fmtRtSum[ev.answerFormat] ?? 0) + ev.responseTimeMs!;
        fmtRtCnt[ev.answerFormat] = (fmtRtCnt[ev.answerFormat] ?? 0) + 1;
      }

      // 学習モードは定着モード正答率に混ぜない
      if (ev.mode == AnalyticsMode.learn) {
        learnAnswered++;
        if (ev.correct) learnCorrect++;
        if (ev.learnStageNumber == 5 && !ev.correct) {
          learnConjIncorrect++;
        }
        if (ev.answerFormat == AnalyticsAnswerFormat.learnFinalTyping) {
          learnFinalTypingAns++;
          if (ev.correct) learnFinalTypingOk++;
        }
        if (ev.learnDueFallbackUsed == true) {
          learnFallbackCount++;
        }
        continue;
      }

      // ここから定着モード・長期記憶チャレンジ・クイック復習
      retentionAnswered++;
      if (ev.correct) retentionCorrect++;

      if (ev.isFirstReview == true) {
        firstReviewAnswered++;
        if (ev.correct) firstReviewCorrect++;
      }

      if (ev.mode == AnalyticsMode.longTermChallenge) {
        challengeAnswered++;
        if (ev.correct) challengeCorrect++;
      }

      // 初見文章・生成文章分析
      if (ev.isSentenceQuestion) {
        if (ev.isFirstSeenQuestion == true) {
          unseenAnswered++;
          if (ev.correct) unseenCorrect++;
        } else if (ev.isFirstSeenQuestion == false) {
          seenAnswered++;
          if (ev.correct) seenCorrect++;
        }
        final isTpl = ev.isGeneratedQuestion ??
            WordQuestionGenerator.isTemplateSentenceId(ev.questionId);
        if (isTpl) {
          templateAnswered++;
          if (ev.correct) templateCorrect++;
        } else {
          fixedAnswered++;
          if (ev.correct) fixedCorrect++;
        }
      }

      // 品詞別（親単語ベース）
      final pos = ev.posType ?? content.itemById(ev.anchorItemId)?.type ?? 'other';
      posAns[pos] = (posAns[pos] ?? 0) + 1;
      if (ev.correct) posOk[pos] = (posOk[pos] ?? 0) + 1;

      // 誤答分類（特殊文字省略で正解したものは不正解として集計しない）
      if (!ev.correct) {
        if (ev.errorCategories.isEmpty) {
          errCounts[AnalyticsErrorCategory.undetermined] =
              (errCounts[AnalyticsErrorCategory.undetermined] ?? 0) + 1;
        } else {
          for (final cat in ev.errorCategories) {
            errCounts[cat] = (errCounts[cat] ?? 0) + 1;
          }
        }
      }

      // 形態単位の集計（SRS段階別・苦手分析）
      if (ev.formEvaluations.isNotEmpty) {
        for (final fe in ev.formEvaluations) {
          periodFormAns[fe.formId] = (periodFormAns[fe.formId] ?? 0) + 1;
          if (fe.correct) {
            periodFormOk[fe.formId] = (periodFormOk[fe.formId] ?? 0) + 1;
          } else {
            final prev = periodFormLastWrong[fe.formId];
            if (prev == null || ev.answeredAt.isAfter(prev)) {
              periodFormLastWrong[fe.formId] = ev.answeredAt;
            }
          }
          if (fe.stageBefore != null &&
              fe.stageBefore! >= 0 &&
              fe.stageBefore! < SrsRules.stageIntervals.length) {
            final st = fe.stageBefore!;
            if (fe.wasDue == true) {
              srsDueAns[st]++;
              if (fe.correct) srsDueOk[st]++;
            } else if (fe.wasDue == false) {
              srsEarlyAns[st]++;
              if (fe.correct) srsEarlyOk[st]++;
            }
            if (fe.elapsedSincePrevSec != null &&
                fe.elapsedSincePrevSec! >= 0) {
              srsElapsedLists[st].add(fe.elapsedSincePrevSec!);
            }
          }
        }
      } else if (ev.stageBefore != null &&
          ev.stageBefore! >= 0 &&
          ev.stageBefore! < SrsRules.stageIntervals.length) {
        final st = ev.stageBefore!;
        if (ev.wasDue == true) {
          srsDueAns[st]++;
          if (ev.correct) srsDueOk[st]++;
        } else if (ev.wasDue == false) {
          srsEarlyAns[st]++;
          if (ev.correct) srsEarlyOk[st]++;
        }
        if (ev.elapsedSincePrevSec != null && ev.elapsedSincePrevSec! >= 0) {
          srsElapsedLists[st].add(ev.elapsedSincePrevSec!);
        }
      }
    }

    // 4. SRS 段階別レポート（1〜15）
    final srsStageStats = <SrsStageAccuracyStat>[];
    for (var i = 0; i < SrsRules.stageIntervals.length; i++) {
      final elapsed = srsElapsedLists[i]..sort();
      double? avgSec;
      double? medianSec;
      if (elapsed.isNotEmpty) {
        avgSec = elapsed.reduce((a, b) => a + b) / elapsed.length;
        final mid = elapsed.length ~/ 2;
        medianSec = elapsed.length.isOdd
            ? elapsed[mid].toDouble()
            : (elapsed[mid - 1] + elapsed[mid]) / 2.0;
      }
      srsStageStats.add(SrsStageAccuracyStat(
        stageNumber: i + 1,
        intervalLabel: ReviewLevel.intervalLabel(i + 1),
        dueAnswered: srsDueAns[i],
        dueCorrect: srsDueOk[i],
        earlyAnswered: srsEarlyAns[i],
        earlyCorrect: srsEarlyOk[i],
        avgElapsedSec: avgSec,
        medianElapsedSec: medianSec,
      ));
    }

    // 5. 苦手形態ランキング（5回答以上と少回答を分離）
    final allFormStats = <WeaknessRow>[];
    for (final e in periodFormAns.entries) {
      final fid = e.key;
      final ans = e.value;
      final ok = periodFormOk[fid] ?? 0;
      final formEntry = catalog.formById(fid);
      final iid = formEntry?.itemId ?? fid.split('::').first;
      final item = content.itemById(iid);
      final fs = progress.formStateFor(fid);
      allFormStats.add(WeaknessRow(
        id: fid,
        formId: fid,
        itemId: iid,
        displayLabel: formEntry != null
            ? catalog.displaySurfaceFor(formEntry, content)
            : fid,
        meaningJa: item?.meaningJa ?? '',
        answeredCount: ans,
        correctCount: ok,
        incorrectCount: ans - ok,
        currentStage: fs.isSrsStarted ? ReviewLevel.of(fs) : 0,
        lastIncorrectAt: periodFormLastWrong[fid],
      ));
    }

    int compareWeakness(WeaknessRow a, WeaknessRow b) {
      return switch (weaknessSort) {
        WeaknessSort.lowestAccuracy =>
          (a.accuracy ?? 1.0).compareTo(b.accuracy ?? 1.0),
        WeaknessSort.mostIncorrect =>
          b.incorrectCount.compareTo(a.incorrectCount),
        WeaknessSort.lowestStage => a.currentStage.compareTo(b.currentStage),
        WeaknessSort.recentIncorrect => (b.lastIncorrectAt ??
                DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(
                a.lastIncorrectAt ?? DateTime.fromMillisecondsSinceEpoch(0)),
        WeaknessSort.mostAnswered =>
          b.answeredCount.compareTo(a.answeredCount),
      };
    }

    final ranked = allFormStats
        .where((r) => r.answeredCount >= minWeaknessAnswers)
        .toList()
      ..sort(compareWeakness);
    final lowSample = allFormStats
        .where((r) => r.answeredCount < minWeaknessAnswers)
        .toList()
      ..sort(compareWeakness);

    // 6. 学習履歴シリーズ（日別/週別/月別・正答率は総正解/総回答で算出）
    final historySeries = _buildHistorySeries(
      events: periodEvents,
      spans: periodSpans,
      granularity: granularity,
    );

    // 7. 効率指標（分母0は null）
    final hours = mergedDuration.inMilliseconds / 3600000.0;
    final minutes = mergedDuration.inMilliseconds / 60000.0;
    final wordsPerHour =
        hasRecordedTime && hours > 0 ? completedWordSet.length / hours : null;
    final formsPerHour =
        hasRecordedTime && hours > 0 ? completedFormSet.length / hours : null;
    final answersPerMinute =
        hasRecordedTime && minutes > 0 ? retentionAnswered / minutes : null;

    final learnSeconds = StudyTimeSpan.mergedTotalDuration(
      periodSpans.where((s) => s.mode == AnalyticsMode.learn),
    ).inSeconds;

    final posRows = [
      for (final e in posAns.entries)
        CategoryAccuracyRow(
          key: e.key,
          labelJa: _posLabel(e.key),
          answeredCount: e.value,
          correctCount: posOk[e.key] ?? 0,
        ),
    ]..sort((a, b) => b.answeredCount.compareTo(a.answeredCount));

    final errRows = [
      for (final e in errCounts.entries)
        ErrorCategoryRow(category: e.key, count: e.value),
    ]..sort((a, b) => b.count.compareTo(a.count));

    final fmtRows = [
      for (final e in fmtAns.entries)
        FormatAccuracyRow(
          format: e.key,
          answeredCount: e.value,
          correctCount: fmtOk[e.key] ?? 0,
          avgResponseTimeMs: (fmtRtCnt[e.key] ?? 0) == 0
              ? null
              : fmtRtSum[e.key]! / fmtRtCnt[e.key]!,
        ),
    ];

    return AnalyticsReport(
      period: period,
      granularity: granularity,
      totalWords: content.items.length,
      startedWords: startedWords,
      completedWords: completedWords,
      learnedForms: learnedForms,
      longTermWords: longTermWords,
      longTermForms: longTermForms,
      knownWords: knownWords,
      excludedWords: excludedWords,
      wordDistribution: wordDistribution,
      formDistribution: formDistribution,
      totalStudyDuration: mergedDuration,
      hasAnyRecordedStudyTime: hasRecordedTime,
      answeredCount: retentionAnswered,
      correctCount: retentionCorrect,
      reviewAnsweredCount: retentionAnswered,
      newWordsCompletedInPeriod: completedWordSet.length,
      newFormsCompletedInPeriod: completedFormSet.length,
      activeDays: activeDateKeys.length,
      specialCharOmittedCount: specialCharOmittedCount,
      wordsPerHour: wordsPerHour,
      formsPerHour: formsPerHour,
      answersPerMinute: answersPerMinute,
      firstReviewAccuracy: firstReviewAnswered == 0
          ? null
          : firstReviewCorrect / firstReviewAnswered,
      longTermChallengeAccuracy:
          challengeAnswered == 0 ? null : challengeCorrect / challengeAnswered,
      unseenSentenceStats: UnseenSentenceStats(
        unseenAnswered: unseenAnswered,
        unseenCorrect: unseenCorrect,
        seenAnswered: seenAnswered,
        seenCorrect: seenCorrect,
        fixedAnswered: fixedAnswered,
        fixedCorrect: fixedCorrect,
        templateAnswered: templateAnswered,
        templateCorrect: templateCorrect,
        challengeAnswered: challengeAnswered,
        challengeCorrect: challengeCorrect,
      ),
      srsStageStats: List.unmodifiable(srsStageStats),
      allFormStats: List.unmodifiable(allFormStats),
      weakFormsRanked: List.unmodifiable(ranked),
      lowSampleForms: List.unmodifiable(lowSample),
      posStats: List.unmodifiable(posRows),
      errorCategoryStats: List.unmodifiable(errRows),
      formatStats: List.unmodifiable(fmtRows),
      learnEffectiveness: LearnModeEffectivenessStats(
        learnAnswered: learnAnswered,
        learnCorrect: learnCorrect,
        completedWords: learnWordsCompleted,
        conjugationIncorrectCount: learnConjIncorrect,
        finalTypingAnswered: learnFinalTypingAns,
        finalTypingCorrect: learnFinalTypingOk,
        firstReviewAnswered: firstReviewAnswered,
        firstReviewCorrect: firstReviewCorrect,
        fallbackDueNotReachedCount: learnFallbackCount,
        avgLearnSecondsPerWord: learnWordsCompleted > 0 && learnSeconds > 0
            ? learnSeconds / learnWordsCompleted
            : null,
      ),
      historySeries: List.unmodifiable(historySeries),
    );
  }

  /// 全イベント・時間スパンから日別／形態別の集計済みデータを冪等に再構築する。
  static AnalyticsSnapshot rebuildAggregates(AnalyticsSnapshot snapshot) {
    final dailyAcc = <String, _MutableDaily>{};
    final formAcc = <String, _MutableForm>{};
    final processed = <String>{};
    final seenSentences = <String>{};

    for (final ev in snapshot.events) {
      if (!processed.add(ev.eventId)) continue;
      if (ev.isSentenceQuestion &&
          ev.normalizedSentence != null &&
          ev.normalizedSentence!.isNotEmpty) {
        seenSentences.add(ev.normalizedSentence!);
      }
      final dk = ev.dateKey;
      final d = dailyAcc.putIfAbsent(dk, () => _MutableDaily());
      if (ev.mode != AnalyticsMode.learn) {
        d.answered++;
        if (ev.correct) d.correct++;
        d.review++;
      }
      if (ev.completedWordItemId != null) {
        d.newWords++;
      }
      if (ev.specialCharOmitted) {
        d.specialOmitted++;
      }
      for (final fe in ev.formEvaluations) {
        final f = formAcc.putIfAbsent(
          fe.formId,
          () => _MutableForm(fe.itemId),
        );
        f.answered++;
        if (fe.correct) {
          f.correct++;
        } else {
          f.incorrect++;
          if (f.lastIncorrectAt == null ||
              ev.answeredAt.isAfter(f.lastIncorrectAt!)) {
            f.lastIncorrectAt = ev.answeredAt;
          }
        }
        if (fe.stageBefore != null &&
            fe.stageBefore! < SrsRules.typingRequiredMinStage &&
            fe.stageAfter != null &&
            fe.stageAfter! >= SrsRules.typingRequiredMinStage) {
          d.longTermReached++;
        }
      }
    }

    // 日別の有効学習時間は重複マージして二重加算を防ぐ
    final spansByDay = <String, List<StudyTimeSpan>>{};
    for (final s in snapshot.timeSpans) {
      spansByDay.putIfAbsent(s.dateKey, () => []).add(s);
    }
    for (final e in spansByDay.entries) {
      final d = dailyAcc.putIfAbsent(e.key, () => _MutableDaily());
      d.studySeconds = StudyTimeSpan.mergedTotalDuration(e.value).inSeconds;
    }

    return snapshot.copyWith(
      processedEventIds: Set.unmodifiable(processed),
      seenNormalizedSentences: Set.unmodifiable(seenSentences),
      dailyBuckets: Map.unmodifiable({
        for (final e in dailyAcc.entries)
          e.key: DailyAnalyticsBucket(
            dateKey: e.key,
            answeredCount: e.value.answered,
            correctCount: e.value.correct,
            reviewCount: e.value.review,
            newWordsCompleted: e.value.newWords,
            longTermReachedForms: e.value.longTermReached,
            studySeconds: e.value.studySeconds,
            specialCharOmittedCount: e.value.specialOmitted,
          ),
      }),
      formBuckets: Map.unmodifiable({
        for (final e in formAcc.entries)
          e.key: FormAnalyticsBucket(
            formId: e.key,
            itemId: e.value.itemId,
            answeredCount: e.value.answered,
            correctCount: e.value.correct,
            incorrectCount: e.value.incorrect,
            lastIncorrectAt: e.value.lastIncorrectAt,
          ),
      }),
    );
  }

  static List<HistorySeriesRow> _buildHistorySeries({
    required List<StudyEvent> events,
    required List<StudyTimeSpan> spans,
    required HistoryGranularity granularity,
  }) {
    String bucketKey(DateTime dt) {
      final l = dt.toLocal();
      switch (granularity) {
        case HistoryGranularity.daily:
          return '${l.year.toString().padLeft(4, '0')}-'
              '${l.month.toString().padLeft(2, '0')}-'
              '${l.day.toString().padLeft(2, '0')}';
        case HistoryGranularity.weekly:
          final monday = l.subtract(Duration(days: l.weekday - 1));
          return '${monday.year.toString().padLeft(4, '0')}-'
              '${monday.month.toString().padLeft(2, '0')}-'
              '${monday.day.toString().padLeft(2, '0')}週';
        case HistoryGranularity.monthly:
          return '${l.year.toString().padLeft(4, '0')}-'
              '${l.month.toString().padLeft(2, '0')}';
      }
    }

    final acc = <String, _MutableDaily>{};
    final spanGroups = <String, List<StudyTimeSpan>>{};

    for (final ev in events) {
      final key = bucketKey(ev.answeredAt);
      final d = acc.putIfAbsent(key, () => _MutableDaily());
      if (ev.mode != AnalyticsMode.learn) {
        d.answered++;
        if (ev.correct) d.correct++;
        d.review++;
      }
      if (ev.completedWordItemId != null) {
        d.newWords++;
      }
      for (final fe in ev.formEvaluations) {
        if (fe.stageBefore != null &&
            fe.stageBefore! < SrsRules.typingRequiredMinStage &&
            fe.stageAfter != null &&
            fe.stageAfter! >= SrsRules.typingRequiredMinStage) {
          d.longTermReached++;
        }
      }
    }

    for (final s in spans) {
      final key = bucketKey(s.startAt);
      spanGroups.putIfAbsent(key, () => []).add(s);
      acc.putIfAbsent(key, () => _MutableDaily()).hasRecordedTime = true;
    }
    for (final e in spanGroups.entries) {
      acc[e.key]!.studySeconds =
          StudyTimeSpan.mergedTotalDuration(e.value).inSeconds;
    }

    final keys = acc.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final key in keys)
        HistorySeriesRow(
          label: key,
          studySeconds: acc[key]!.studySeconds,
          answeredCount: acc[key]!.answered,
          correctCount: acc[key]!.correct,
          newWordsCompleted: acc[key]!.newWords,
          newFormsCompleted: 0,
          longTermReachedForms: acc[key]!.longTermReached,
          hasRecordedTime: acc[key]!.hasRecordedTime,
        ),
    ];
  }

  static DateTime? _periodStart(AnalyticsPeriod period, DateTime now) {
    final l = now.toLocal();
    final todayStart = DateTime(l.year, l.month, l.day);
    return switch (period) {
      AnalyticsPeriod.today => todayStart,
      AnalyticsPeriod.days7 => todayStart.subtract(const Duration(days: 6)),
      AnalyticsPeriod.days30 => todayStart.subtract(const Duration(days: 29)),
      AnalyticsPeriod.days90 => todayStart.subtract(const Duration(days: 89)),
      AnalyticsPeriod.all => null,
    };
  }

  static String _posLabel(String type) {
    return switch (type) {
      'verb' => '動詞',
      'noun' => '名詞',
      'adjective' => '形容詞',
      'adverb' => '副詞',
      'pronoun' => '代名詞',
      'determiner' => '決定詞',
      'preposition' => '前置詞',
      'conjunction' => '接続詞',
      'question' => '疑問詞',
      'greeting' => '挨拶',
      'phrase' => '表現',
      _ => 'その他',
    };
  }
}

class _MutableDaily {
  int answered = 0;
  int correct = 0;
  int review = 0;
  int newWords = 0;
  int longTermReached = 0;
  int studySeconds = 0;
  int specialOmitted = 0;
  bool hasRecordedTime = false;
}

class _MutableForm {
  _MutableForm(this.itemId);

  final String itemId;
  int answered = 0;
  int correct = 0;
  int incorrect = 0;
  DateTime? lastIncorrectAt;
}
