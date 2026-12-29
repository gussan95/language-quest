import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/analytics/analytics_engine.dart';
import 'package:language_quest/analytics/analytics_exporter.dart';
import 'package:language_quest/analytics/analytics_models.dart';
import 'package:language_quest/analytics/analytics_service.dart';
import 'package:language_quest/analytics/analytics_store.dart';
import 'package:language_quest/analytics/study_time_tracker.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/models/progress.dart';

import 'helpers.dart';

void main() {
  late ContentRepository content;
  final now = DateTime.utc(2026, 12, 27, 12, 0);

  setUpAll(() {
    content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('学習分析エンジン・学習時間・エクスポートテスト', () {
    test('分母0の指標は0%ではなくnull（データなし）になり、過去未計測を推測補完しない', () {
      final report = AnalyticsEngine.buildReport(
        content: content,
        progress: Progress.empty,
        snapshot: AnalyticsSnapshot.empty,
        now: now,
      );
      expect(report.accuracy, isNull);
      expect(report.wordsPerHour, isNull);
      expect(report.firstReviewAccuracy, isNull);
      expect(report.longTermChallengeAccuracy, isNull);
      expect(report.hasAnyRecordedStudyTime, isFalse);
      expect(report.totalWords, 550);
    });

    test('二重集計防止・学習/定着モード分離・特殊文字省略・SRS回答前段階・期限前/後分離', () async {
      final service = AnalyticsService(
        store: InMemoryAnalyticsStore(),
        deviceId: 'dev_1',
        clock: () => now,
        autoLoad: false,
      );

      final evRetention = StudyEvent(
        eventId: 'ev_1',
        answeredAt: now,
        deviceId: 'dev_1',
        mode: AnalyticsMode.retention,
        questionId: 'q_s1',
        anchorItemId: 'verb_tener',
        answerFormat: AnalyticsAnswerFormat.sentenceTyping,
        correct: true,
        isSentenceQuestion: true,
        isFirstSeenQuestion: true,
        isGeneratedQuestion: false,
        specialCharOmitted: true,
        normalizedSentence: 'tengo un perro',
        formEvaluations: const [
          FormEvaluationRecord(
            formId: 'verb_tener::present_1sg',
            itemId: 'verb_tener',
            correct: true,
            stageBefore: 5, // 段階6（30分）
            stageAfter: 6,
            elapsedSincePrevSec: 2400,
            wasDue: true,
          ),
        ],
      );
      // 同一 eventId を2回記録しても二重集計しない
      await service.recordEvent(evRetention);
      await service.recordEvent(evRetention);

      // 期限前・不正解（冠詞欠落）
      await service.recordEvent(StudyEvent(
        eventId: 'ev_2',
        answeredAt: now,
        deviceId: 'dev_1',
        mode: AnalyticsMode.retention,
        questionId: 'auto_word_noun_perro',
        anchorItemId: 'noun_perro',
        answerFormat: AnalyticsAnswerFormat.wordTyping,
        correct: false,
        errorCategories: const [AnalyticsErrorCategory.articleMissing],
        formEvaluations: const [
          FormEvaluationRecord(
            formId: 'noun_perro::singular',
            itemId: 'noun_perro',
            correct: false,
            stageBefore: 5,
            stageAfter: 4,
            elapsedSincePrevSec: 600,
            wasDue: false,
            errorCategories: [AnalyticsErrorCategory.articleMissing],
          ),
        ],
      ));

      // 学習モードの回答（定着モードの正答率へ混ぜない）
      await service.recordEvent(StudyEvent(
        eventId: 'ev_learn',
        answeredAt: now,
        deviceId: 'dev_1',
        mode: AnalyticsMode.learn,
        questionId: 'learn_noun_casa_final',
        anchorItemId: 'noun_casa',
        answerFormat: AnalyticsAnswerFormat.learnFinalTyping,
        correct: true,
        learnStageNumber: 6,
        completedWordItemId: 'noun_casa',
      ));

      final report = AnalyticsEngine.buildReport(
        content: content,
        progress: Progress(states: {
          'noun_perro': learnedState(
            'noun_perro',
            stage: 4,
            nextReviewAt: now.add(const Duration(minutes: 10)),
          ),
        }),
        snapshot: service.snapshot,
        now: now,
      );

      expect(report.answeredCount, 2); // 学習モードと重複ev_1は除外
      expect(report.correctCount, 1); // 特殊文字省略正解は正解のまま
      expect(report.specialCharOmittedCount, 1);
      expect(report.unseenSentenceStats.unseenAnswered, 1);
      expect(report.unseenSentenceStats.unseenAccuracy, 1.0);
      expect(report.learnEffectiveness.learnAnswered, 1);
      expect(report.learnEffectiveness.completedWords, 1);

      final s6 = report.srsStageStats[5]; // 段階6（添字5）
      expect(s6.dueAnswered, 1);
      expect(s6.dueCorrect, 1);
      expect(s6.earlyAnswered, 1);
      expect(s6.earlyCorrect, 0);
      expect(s6.avgElapsedSec, 1500.0);

      expect(
        report.errorCategoryStats.first.category,
        AnalyticsErrorCategory.articleMissing,
      );

      // 集計データの再構築が冪等
      final rebuilt = AnalyticsEngine.rebuildAggregates(service.snapshot);
      expect(rebuilt.processedEventIds.length, 3);
      expect(rebuilt.dailyBuckets.values.first.answeredCount, 2);

      // CSV・JSON エクスポート
      final jsonStr = AnalyticsExporter.toJsonString(
        snapshot: service.snapshot,
        report: report,
        exportedAt: now,
      );
      final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect(parsed['type'], AnalyticsExporter.exportType);
      expect(parsed.containsKey('accessToken'), isFalse);

      final csvStr = AnalyticsExporter.toCsvString(
        snapshot: service.snapshot,
        report: report,
      );
      expect(csvStr, contains('# daily_stats'));
      expect(csvStr, contains('# srs_interval_stats'));
      expect(csvStr, contains('# error_category_stats'));
    });

    test('学習時間はバックグラウンドとPC/スマホ同時利用の重複を除外する', () {
      var clockNow = now;
      final tracker = StudyTimeTracker(
        idleTimeout: const Duration(seconds: 120),
        clock: () => clockNow,
      );
      tracker.startSession(mode: AnalyticsMode.retention, deviceId: 'android');
      clockNow = clockNow.add(const Duration(seconds: 60));
      final span1 = tracker.pause(clockNow)!;
      expect(span1.duration, const Duration(seconds: 60));

      // バックグラウンドで30分経過しても加算されない
      clockNow = clockNow.add(const Duration(minutes: 30));
      tracker.resume(clockNow);
      clockNow = clockNow.add(const Duration(seconds: 40));
      final span2 = tracker.stopSession(clockNow)!;
      expect(span2.duration, const Duration(seconds: 40));

      // 同時利用区間マージ（0〜60秒と30〜90秒 → 合計90秒）
      final total = StudyTimeSpan.mergedTotalDuration([
        StudyTimeSpan(
          startAt: now,
          endAt: now.add(const Duration(seconds: 60)),
          deviceId: 'android',
          mode: AnalyticsMode.retention,
        ),
        StudyTimeSpan(
          startAt: now.add(const Duration(seconds: 30)),
          endAt: now.add(const Duration(seconds: 90)),
          deviceId: 'pc_web',
          mode: AnalyticsMode.retention,
        ),
      ]);
      expect(total, const Duration(seconds: 90));
    });
  });
}
