import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../logic/answer_checker.dart';
import '../logic/grammar_explainer.dart';
import '../logic/progress_service.dart';
import '../models/memory_state.dart';
import '../models/question.dart';
import 'analytics_engine.dart';
import 'analytics_models.dart';
import 'analytics_store.dart';
import 'study_time_tracker.dart';

/// 学習イベントの記録・学習時間計測・集計管理を行うサービス。
///
/// - 記録処理に失敗しても正式な SRS 更新・学習進行は絶対に止めない。
/// - 同じ `eventId` は `processedEventIds` で二重集計を防止する。
class AnalyticsService extends ChangeNotifier {
  AnalyticsService({
    required this.store,
    this.deviceId = 'local_device',
    DateTime Function()? clock,
    this.autoLoad = true,
  })  : _clock = clock ?? DateTime.now,
        timeTracker = StudyTimeTracker(clock: clock ?? DateTime.now) {
    if (autoLoad) {
      unawaited(load());
    }
  }

  final AnalyticsStore store;
  final String deviceId;
  final DateTime Function() _clock;
  final StudyTimeTracker timeTracker;
  final bool autoLoad;

  AnalyticsSnapshot _snapshot = AnalyticsSnapshot.empty;
  bool _loaded = false;
  Future<void> _writeTail = Future<void>.value();

  AnalyticsSnapshot get snapshot => _snapshot;

  bool get isLoaded => _loaded;

  Future<void> load() async {
    try {
      _snapshot = await store.load();
    } catch (_) {
      _snapshot = AnalyticsSnapshot.empty;
    }
    _loaded = true;
    notifyListeners();
  }

  String _nextEventId(DateTime at) {
    final nonce = Random.secure().nextInt(0x7fffffff).toRadixString(36);
    return 'ev_${at.toUtc().microsecondsSinceEpoch}_$nonce';
  }

  static String normalizeSentence(String raw) {
    return AnswerChecker.normalizeUnicode(raw)
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// 回答確定イベントを記録する（二重集計防止・例外吸収で学習を止めない）。
  Future<void> recordEvent(StudyEvent event) {
    final completer = Completer<void>();
    _writeTail = _writeTail.then((_) async {
      try {
        if (_snapshot.processedEventIds.contains(event.eventId)) {
          return;
        }
        final nextEvents = <StudyEvent>[..._snapshot.events, event];
        final nextProcessed = Set<String>.of(_snapshot.processedEventIds)
          ..add(event.eventId);
        final nextSeen = Set<String>.of(_snapshot.seenNormalizedSentences);
        if (event.isSentenceQuestion &&
            event.normalizedSentence != null &&
            event.normalizedSentence!.isNotEmpty) {
          nextSeen.add(event.normalizedSentence!);
        }
        _snapshot = AnalyticsEngine.rebuildAggregates(
          _snapshot.copyWith(
            events: List.unmodifiable(nextEvents),
            processedEventIds: Set.unmodifiable(nextProcessed),
            seenNormalizedSentences: Set.unmodifiable(nextSeen),
          ),
        );
        await store.save(_snapshot);
        notifyListeners();
      } catch (_) {
        // 分析保存失敗で正式な学習を止めない
      } finally {
        completer.complete();
      }
    });
    return completer.future;
  }

  /// 有効学習時間区間を記録する。
  Future<void> recordTimeSpan(StudyTimeSpan? span) {
    if (span == null || span.duration <= Duration.zero) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _writeTail = _writeTail.then((_) async {
      try {
        final nextSpans = <StudyTimeSpan>[..._snapshot.timeSpans, span];
        _snapshot = AnalyticsEngine.rebuildAggregates(
          _snapshot.copyWith(timeSpans: List.unmodifiable(nextSpans)),
        );
        await store.save(_snapshot);
        notifyListeners();
      } catch (_) {
        // 分析保存失敗で学習を止めない
      } finally {
        completer.complete();
      }
    });
    return completer.future;
  }

  /// AnswerCheckResult と GrammarExplainer から誤答分類リストを安全に抽出する。
  static List<AnalyticsErrorCategory> classifyErrors({
    required Question question,
    required AnswerCheckResult? result,
    required ContentRepository content,
    required Map<String, bool> itemJudgments,
    required bool questionCorrect,
  }) {
    if (questionCorrect || result == null) {
      return const [];
    }
    final cats = <AnalyticsErrorCategory>{};
    for (final gErr in result.genderErrors.values) {
      if (gErr.isMissingArticle) {
        cats.add(AnalyticsErrorCategory.articleMissing);
      } else {
        final w = gErr.wrongArticle.toLowerCase();
        final c = gErr.correctArticle.toLowerCase();
        final isPlW = w == 'los' || w == 'las';
        final isPlC = c == 'los' || c == 'las';
        if (isPlW != isPlC) {
          cats.add(AnalyticsErrorCategory.articleNumber);
        } else {
          cats.add(AnalyticsErrorCategory.articleGender);
        }
      }
    }
    final explanations = GrammarExplainer.analyze(
      question: question,
      result: result,
      content: content,
      itemJudgments: itemJudgments,
    );
    for (final exp in explanations) {
      if (exp.isSpecialCharOmissionNote) continue;
      switch (exp.mistakeKind) {
        case MistakeKind.person:
          cats.add(AnalyticsErrorCategory.verbPerson);
        case MistakeKind.number:
          cats.add(AnalyticsErrorCategory.number);
        case MistakeKind.gender:
          cats.add(AnalyticsErrorCategory.gender);
        case MistakeKind.article:
          break; // genderErrors で詳細分類済み
        case MistakeKind.conjugation:
          cats.add(AnalyticsErrorCategory.verbPerson);
        case MistakeKind.tense:
          cats.add(AnalyticsErrorCategory.accent);
        case MistakeKind.spelling:
          cats.add(AnalyticsErrorCategory.spelling);
        case MistakeKind.specialChar:
          cats.add(AnalyticsErrorCategory.accent);
        case MistakeKind.missingWord:
          cats.add(AnalyticsErrorCategory.other);
        case MistakeKind.wordOrder:
          cats.add(AnalyticsErrorCategory.wordOrder);
        case MistakeKind.differentWord:
          cats.add(AnalyticsErrorCategory.other);
        case MistakeKind.unknown:
          cats.add(AnalyticsErrorCategory.undetermined);
      }
    }
    if (cats.isEmpty) {
      cats.add(AnalyticsErrorCategory.undetermined);
    }
    return List.unmodifiable(cats);
  }

  /// 定着モード・長期記憶チャレンジ・クイック復習の回答確定を記録する。
  Future<void> recordRetentionAnswer({
    required AnalyticsMode mode,
    required Question question,
    required String anchorItemId,
    required AnalyticsAnswerFormat answerFormat,
    required bool questionCorrect,
    required Map<String, bool> itemJudgments,
    required Map<String, bool> formJudgments,
    required Map<String, MemoryState> beforeFormStates,
    required ProgressService progressService,
    required ContentRepository content,
    required AnswerCheckResult? checkResult,
    bool isRetry = false,
  }) async {
    final now = _clock();
    final isSentence = question.questionType == QuestionType.sentence;
    final normSentence =
        isSentence ? normalizeSentence(question.answerEs) : null;
    final isFirstSeen = isSentence && normSentence != null
        ? !_snapshot.seenNormalizedSentences.contains(normSentence) &&
            !progressService.progress.questionSeenCounts
                .containsKey(question.questionId)
        : !progressService.progress.questionSeenCounts
            .containsKey(question.questionId);

    final errors = classifyErrors(
      question: question,
      result: checkResult,
      content: content,
      itemJudgments: itemJudgments,
      questionCorrect: questionCorrect,
    );

    final evals = <FormEvaluationRecord>[];
    for (final e in formJudgments.entries) {
      final fid = e.key;
      final ok = e.value;
      final before = beforeFormStates[fid];
      final after = progressService.formStateFor(fid);
      final isFirst = before != null ? !before.isSrsStarted : null;
      final wasDue = before != null && before.isSrsStarted
          ? before.isDue(now)
          : null;
      final elapsedSec = before?.lastAnsweredAt != null
          ? now.difference(before!.lastAnsweredAt!).inSeconds
          : null;
      evals.add(FormEvaluationRecord(
        formId: fid,
        itemId: fid.split('::').first,
        correct: ok,
        stageBefore: before != null && before.isSrsStarted
            ? before.reviewStage
            : null,
        stageAfter: after.isSrsStarted ? after.reviewStage : null,
        dueBefore: before?.nextReviewAt,
        dueAfter: after.nextReviewAt,
        elapsedSincePrevSec: elapsedSec != null && elapsedSec >= 0
            ? elapsedSec
            : null,
        wasDue: wasDue,
        isFirstReview: isFirst,
        errorCategories: ok ? const [] : errors,
      ));
    }

    final anchorBefore = evals.isNotEmpty ? evals.first.stageBefore : null;
    final anchorAfter = evals.isNotEmpty ? evals.first.stageAfter : null;

    await recordEvent(StudyEvent(
      eventId: _nextEventId(now),
      answeredAt: now,
      deviceId: deviceId,
      mode: mode,
      questionId: question.questionId,
      anchorItemId: anchorItemId,
      targetFormIds: evals.map((e) => e.formId).toList(growable: false),
      answerFormat: answerFormat,
      correct: questionCorrect,
      formEvaluations: evals,
      stageBefore: anchorBefore,
      stageAfter: anchorAfter,
      dueBefore: evals.isNotEmpty ? evals.first.dueBefore : null,
      dueAfter: evals.isNotEmpty ? evals.first.dueAfter : null,
      elapsedSincePrevSec:
          evals.isNotEmpty ? evals.first.elapsedSincePrevSec : null,
      isFirstReview: evals.isNotEmpty ? evals.first.isFirstReview : null,
      wasDue: evals.isNotEmpty ? evals.first.wasDue : null,
      isFirstSeenQuestion: isFirstSeen,
      isGeneratedQuestion: WordQuestionGenerator.isGeneratedId(question.questionId),
      isSentenceQuestion: isSentence,
      normalizedSentence: normSentence,
      errorCategories: errors,
      responseTimeMs: timeTracker.elapsedResponseMs(now),
      specialCharOmitted: checkResult?.specialCharOmitted ?? false,
      isRetry: isRetry,
      posType: content.itemById(anchorItemId)?.type,
    ));
  }

  /// 学習モードの回答確定を記録する（定着モードとは明確に分離）。
  Future<void> recordLearnAnswer({
    required String itemId,
    required String stepId,
    required int learnStageNumber,
    required AnalyticsAnswerFormat answerFormat,
    required bool correct,
    int? tempStageBefore,
    bool dueFallbackUsed = false,
    String? completedWordItemId,
    String? posType,
  }) async {
    final now = _clock();
    await recordEvent(StudyEvent(
      eventId: _nextEventId(now),
      answeredAt: now,
      deviceId: deviceId,
      mode: AnalyticsMode.learn,
      questionId: 'learn_${itemId}_$stepId',
      anchorItemId: itemId,
      answerFormat: answerFormat,
      correct: correct,
      responseTimeMs: timeTracker.elapsedResponseMs(now),
      learnStageNumber: learnStageNumber,
      learnTempStageBefore: tempStageBefore,
      learnDueFallbackUsed: dueFallbackUsed,
      posType: posType,
      completedWordItemId: completedWordItemId,
    ));
  }

  /// 分析集計データを再構築する（冪等）。
  Future<void> rebuildAggregates() async {
    _snapshot = AnalyticsEngine.rebuildAggregates(_snapshot);
    await store.save(_snapshot);
    notifyListeners();
  }

  /// 全分析データをリセットする（学習データリセット時など）。
  Future<void> reset() async {
    _snapshot = AnalyticsSnapshot.empty;
    await store.save(_snapshot);
    notifyListeners();
  }
}

class AnalyticsScope extends InheritedWidget {
  const AnalyticsScope({
    super.key,
    required this.service,
    required super.child,
  });

  final AnalyticsService service;

  static AnalyticsService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AnalyticsScope>()?.service;

  @override
  bool updateShouldNotify(AnalyticsScope oldWidget) =>
      service != oldWidget.service;
}
