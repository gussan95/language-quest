/// 学習分析システム用のデータモデル。
///
/// - 過去データに存在しない項目（回答時間・誤答分類等）は null のまま保持し、
///   推測で架空の値を補完しない。
/// - 問題単位の回答数と形態単位の評価数を明確に区別する。
library;

/// 学習イベントの回答モード。
enum AnalyticsMode {
  learn('学習モード'),
  retention('定着モード'),
  longTermChallenge('長期記憶チャレンジ'),
  quickReview('クイック復習');

  const AnalyticsMode(this.labelJa);

  final String labelJa;
}

/// 学習イベントの回答形式（仕様書 28 節）。
enum AnalyticsAnswerFormat {
  wordChoice('単語4択'),
  letterChoice('文字4択'),
  sentenceChoice('文章選択式'),
  wordTyping('単語入力式'),
  sentenceTyping('文章入力式'),
  learnFinalTyping('学習最終入力');

  const AnalyticsAnswerFormat(this.labelJa);

  final String labelJa;
}

/// 文法・誤答分類（仕様書 27 節、GrammarExplainer / AnswerChecker を再利用）。
enum AnalyticsErrorCategory {
  verbPerson('動詞の人称変化'),
  number('単数・複数'),
  gender('男性・女性'),
  articleGender('冠詞の性別'),
  articleNumber('冠詞の単数・複数'),
  articleMissing('冠詞の欠落'),
  pronoun('代名詞'),
  spelling('スペル'),
  accent('アクセント記号'),
  wordOrder('語順'),
  other('その他'),
  undetermined('判定不能');

  const AnalyticsErrorCategory(this.labelJa);

  final String labelJa;
}

/// 1形態分の評価結果（文章問題内の複数形態評価に対応）。
class FormEvaluationRecord {
  const FormEvaluationRecord({
    required this.formId,
    required this.itemId,
    required this.correct,
    this.stageBefore,
    this.stageAfter,
    this.dueBefore,
    this.dueAfter,
    this.elapsedSincePrevSec,
    this.wasDue,
    this.isFirstReview,
    this.errorCategories = const [],
  });

  factory FormEvaluationRecord.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(Object? raw) =>
        raw is String ? DateTime.tryParse(raw) : null;
    final rawCats = (json['ec'] as List<dynamic>?) ?? const [];
    return FormEvaluationRecord(
      formId: json['fid'] as String,
      itemId: json['iid'] as String,
      correct: (json['ok'] as bool?) ?? false,
      stageBefore: json['sb'] as int?,
      stageAfter: json['sa'] as int?,
      dueBefore: parseDt(json['db']),
      dueAfter: parseDt(json['da']),
      elapsedSincePrevSec: json['el'] as int?,
      wasDue: json['wd'] as bool?,
      isFirstReview: json['fr'] as bool?,
      errorCategories: List.unmodifiable([
        for (final c in rawCats)
          if (c is String)
            AnalyticsErrorCategory.values.firstWhere(
              (e) => e.name == c,
              orElse: () => AnalyticsErrorCategory.undetermined,
            ),
      ]),
    );
  }

  final String formId;
  final String itemId;
  final bool correct;

  /// 回答前の定着段階（0〜14、未開始なら null）
  final int? stageBefore;

  /// 回答後の定着段階（0〜14、未計測なら null）
  final int? stageAfter;
  final DateTime? dueBefore;
  final DateTime? dueAfter;

  /// 前回回答からの実経過秒数（初回・未計測なら null）
  final int? elapsedSincePrevSec;

  /// 回答時点で復習期限に到達していたか
  final bool? wasDue;

  /// 初回復習だったか
  final bool? isFirstReview;
  final List<AnalyticsErrorCategory> errorCategories;

  Map<String, dynamic> toJson() => {
        'fid': formId,
        'iid': itemId,
        'ok': correct,
        if (stageBefore != null) 'sb': stageBefore,
        if (stageAfter != null) 'sa': stageAfter,
        if (dueBefore != null) 'db': dueBefore!.toUtc().toIso8601String(),
        if (dueAfter != null) 'da': dueAfter!.toUtc().toIso8601String(),
        if (elapsedSincePrevSec != null) 'el': elapsedSincePrevSec,
        if (wasDue != null) 'wd': wasDue,
        if (isFirstReview != null) 'fr': isFirstReview,
        if (errorCategories.isNotEmpty)
          'ec': [for (final c in errorCategories) c.name],
      };
}

/// 仕様書 19 節の全 24 項目を網羅する学習イベント。
class StudyEvent {
  const StudyEvent({
    required this.eventId,
    required this.answeredAt,
    required this.deviceId,
    required this.mode,
    required this.questionId,
    required this.anchorItemId,
    required this.answerFormat,
    required this.correct,
    this.targetFormIds = const [],
    this.formEvaluations = const [],
    this.stageBefore,
    this.stageAfter,
    this.dueBefore,
    this.elapsedSincePrevSec,
    this.dueAfter,
    this.isFirstReview,
    this.wasDue,
    this.isFirstSeenQuestion,
    this.isGeneratedQuestion,
    this.isSentenceQuestion = false,
    this.normalizedSentence,
    this.errorCategories = const [],
    this.responseTimeMs,
    this.specialCharOmitted = false,
    this.isRetry = false,
    this.contentVersion = '1.4.0-550w-1617f',
    this.learnStageNumber,
    this.learnTempStageBefore,
    this.learnDueFallbackUsed,
    this.posType,
    this.completedWordItemId,
  });

  factory StudyEvent.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(Object? raw) =>
        raw is String ? DateTime.tryParse(raw) : null;
    final rawForms = (json['tf'] as List<dynamic>?) ?? const [];
    final rawEvals = (json['fe'] as List<dynamic>?) ?? const [];
    final rawCats = (json['ec'] as List<dynamic>?) ?? const [];

    return StudyEvent(
      eventId: json['id'] as String,
      answeredAt: DateTime.parse(json['at'] as String),
      deviceId: (json['dv'] as String?) ?? 'unknown',
      mode: AnalyticsMode.values.firstWhere(
        (e) => e.name == json['md'],
        orElse: () => AnalyticsMode.retention,
      ),
      questionId: (json['qid'] as String?) ?? '',
      anchorItemId: (json['aid'] as String?) ?? '',
      targetFormIds: List.unmodifiable(rawForms.whereType<String>()),
      answerFormat: AnalyticsAnswerFormat.values.firstWhere(
        (e) => e.name == json['af'],
        orElse: () => AnalyticsAnswerFormat.wordChoice,
      ),
      correct: (json['ok'] as bool?) ?? false,
      formEvaluations: List.unmodifiable([
        for (final e in rawEvals)
          if (e is Map<String, dynamic>) FormEvaluationRecord.fromJson(e),
      ]),
      stageBefore: json['sb'] as int?,
      stageAfter: json['sa'] as int?,
      dueBefore: parseDt(json['db']),
      elapsedSincePrevSec: json['el'] as int?,
      dueAfter: parseDt(json['da']),
      isFirstReview: json['fr'] as bool?,
      wasDue: json['wd'] as bool?,
      isFirstSeenQuestion: json['fs'] as bool?,
      isGeneratedQuestion: json['gq'] as bool?,
      isSentenceQuestion: (json['sq'] as bool?) ?? false,
      normalizedSentence: json['ns'] as String?,
      errorCategories: List.unmodifiable([
        for (final c in rawCats)
          if (c is String)
            AnalyticsErrorCategory.values.firstWhere(
              (e) => e.name == c,
              orElse: () => AnalyticsErrorCategory.undetermined,
            ),
      ]),
      responseTimeMs: json['rt'] as int?,
      specialCharOmitted: (json['sc'] as bool?) ?? false,
      isRetry: (json['ry'] as bool?) ?? false,
      contentVersion: (json['cv'] as String?) ?? '1.4.0-550w-1617f',
      learnStageNumber: json['ls'] as int?,
      learnTempStageBefore: json['lt'] as int?,
      learnDueFallbackUsed: json['lf'] as bool?,
      posType: json['pt'] as String?,
      completedWordItemId: json['cw'] as String?,
    );
  }

  final String eventId;
  final DateTime answeredAt;
  final String deviceId;
  final AnalyticsMode mode;
  final String questionId;
  final String anchorItemId;
  final List<String> targetFormIds;
  final AnalyticsAnswerFormat answerFormat;
  final bool correct;
  final List<FormEvaluationRecord> formEvaluations;
  final int? stageBefore;
  final int? stageAfter;
  final DateTime? dueBefore;
  final int? elapsedSincePrevSec;
  final DateTime? dueAfter;
  final bool? isFirstReview;
  final bool? wasDue;
  final bool? isFirstSeenQuestion;
  final bool? isGeneratedQuestion;
  final bool isSentenceQuestion;
  final String? normalizedSentence;
  final List<AnalyticsErrorCategory> errorCategories;
  final int? responseTimeMs;
  final bool specialCharOmitted;
  final bool isRetry;
  final String contentVersion;

  // 学習モード専用効果分析フィールド（定着モードと明確に分離）
  final int? learnStageNumber;
  final int? learnTempStageBefore;
  final bool? learnDueFallbackUsed;
  final String? posType;
  final String? completedWordItemId;

  String get dateKey {
    final l = answeredAt.toLocal();
    return '${l.year.toString().padLeft(4, '0')}-'
        '${l.month.toString().padLeft(2, '0')}-'
        '${l.day.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        'id': eventId,
        'at': answeredAt.toUtc().toIso8601String(),
        'dv': deviceId,
        'md': mode.name,
        'qid': questionId,
        'aid': anchorItemId,
        if (targetFormIds.isNotEmpty) 'tf': targetFormIds,
        'af': answerFormat.name,
        'ok': correct,
        if (formEvaluations.isNotEmpty)
          'fe': [for (final e in formEvaluations) e.toJson()],
        if (stageBefore != null) 'sb': stageBefore,
        if (stageAfter != null) 'sa': stageAfter,
        if (dueBefore != null) 'db': dueBefore!.toUtc().toIso8601String(),
        if (elapsedSincePrevSec != null) 'el': elapsedSincePrevSec,
        if (dueAfter != null) 'da': dueAfter!.toUtc().toIso8601String(),
        if (isFirstReview != null) 'fr': isFirstReview,
        if (wasDue != null) 'wd': wasDue,
        if (isFirstSeenQuestion != null) 'fs': isFirstSeenQuestion,
        if (isGeneratedQuestion != null) 'gq': isGeneratedQuestion,
        if (isSentenceQuestion) 'sq': true,
        if (normalizedSentence != null) 'ns': normalizedSentence,
        if (errorCategories.isNotEmpty)
          'ec': [for (final c in errorCategories) c.name],
        if (responseTimeMs != null) 'rt': responseTimeMs,
        if (specialCharOmitted) 'sc': true,
        if (isRetry) 'ry': true,
        'cv': contentVersion,
        if (learnStageNumber != null) 'ls': learnStageNumber,
        if (learnTempStageBefore != null) 'lt': learnTempStageBefore,
        if (learnDueFallbackUsed != null) 'lf': learnDueFallbackUsed,
        if (posType != null) 'pt': posType,
        if (completedWordItemId != null) 'cw': completedWordItemId,
      };
}

/// アクティブ学習時間区間（複数端末の同時利用時は区間マージで二重加算を防止）。
class StudyTimeSpan {
  const StudyTimeSpan({
    required this.startAt,
    required this.endAt,
    required this.deviceId,
    required this.mode,
  });

  factory StudyTimeSpan.fromJson(Map<String, dynamic> json) {
    return StudyTimeSpan(
      startAt: DateTime.parse(json['s'] as String),
      endAt: DateTime.parse(json['e'] as String),
      deviceId: (json['d'] as String?) ?? 'unknown',
      mode: AnalyticsMode.values.firstWhere(
        (m) => m.name == json['m'],
        orElse: () => AnalyticsMode.retention,
      ),
    );
  }

  final DateTime startAt;
  final DateTime endAt;
  final String deviceId;
  final AnalyticsMode mode;

  Duration get duration => endAt.isAfter(startAt)
      ? endAt.difference(startAt)
      : Duration.zero;

  String get dateKey {
    final l = startAt.toLocal();
    return '${l.year.toString().padLeft(4, '0')}-'
        '${l.month.toString().padLeft(2, '0')}-'
        '${l.day.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        's': startAt.toUtc().toIso8601String(),
        'e': endAt.toUtc().toIso8601String(),
        'd': deviceId,
        'm': mode.name,
      };

  /// 重複区間を統合して実合計秒数を計算する（PC・スマホ同時利用の二重加算防止）。
  static Duration mergedTotalDuration(Iterable<StudyTimeSpan> spans) {
    final sorted = spans.where((s) => s.endAt.isAfter(s.startAt)).toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    if (sorted.isEmpty) return Duration.zero;

    var curStart = sorted.first.startAt;
    var curEnd = sorted.first.endAt;
    var totalMs = 0;

    for (var i = 1; i < sorted.length; i++) {
      final s = sorted[i];
      if (!s.startAt.isAfter(curEnd)) {
        if (s.endAt.isAfter(curEnd)) {
          curEnd = s.endAt;
        }
      } else {
        totalMs += curEnd.difference(curStart).inMilliseconds;
        curStart = s.startAt;
        curEnd = s.endAt;
      }
    }
    totalMs += curEnd.difference(curStart).inMilliseconds;
    return Duration(milliseconds: totalMs);
  }
}

/// 日別集計レコード。
class DailyAnalyticsBucket {
  const DailyAnalyticsBucket({
    required this.dateKey,
    this.answeredCount = 0,
    this.correctCount = 0,
    this.reviewCount = 0,
    this.newWordsCompleted = 0,
    this.newFormsCompleted = 0,
    this.longTermReachedForms = 0,
    this.studySeconds = 0,
    this.specialCharOmittedCount = 0,
  });

  factory DailyAnalyticsBucket.fromJson(
    String dateKey,
    Map<String, dynamic> json,
  ) {
    return DailyAnalyticsBucket(
      dateKey: dateKey,
      answeredCount: (json['a'] as int?) ?? 0,
      correctCount: (json['c'] as int?) ?? 0,
      reviewCount: (json['r'] as int?) ?? 0,
      newWordsCompleted: (json['nw'] as int?) ?? 0,
      newFormsCompleted: (json['nf'] as int?) ?? 0,
      longTermReachedForms: (json['lt'] as int?) ?? 0,
      studySeconds: (json['ss'] as int?) ?? 0,
      specialCharOmittedCount: (json['sc'] as int?) ?? 0,
    );
  }

  final String dateKey;
  final int answeredCount;
  final int correctCount;
  final int reviewCount;
  final int newWordsCompleted;
  final int newFormsCompleted;
  final int longTermReachedForms;
  final int studySeconds;
  final int specialCharOmittedCount;

  Map<String, dynamic> toJson() => {
        'a': answeredCount,
        'c': correctCount,
        'r': reviewCount,
        'nw': newWordsCompleted,
        'nf': newFormsCompleted,
        'lt': longTermReachedForms,
        'ss': studySeconds,
        if (specialCharOmittedCount > 0) 'sc': specialCharOmittedCount,
      };
}

/// 形態別集計レコード。
class FormAnalyticsBucket {
  const FormAnalyticsBucket({
    required this.formId,
    required this.itemId,
    this.answeredCount = 0,
    this.correctCount = 0,
    this.incorrectCount = 0,
    this.lastIncorrectAt,
  });

  factory FormAnalyticsBucket.fromJson(
    String formId,
    Map<String, dynamic> json,
  ) {
    final rawLast = json['li'];
    return FormAnalyticsBucket(
      formId: formId,
      itemId: (json['iid'] as String?) ?? formId.split('::').first,
      answeredCount: (json['a'] as int?) ?? 0,
      correctCount: (json['c'] as int?) ?? 0,
      incorrectCount: (json['x'] as int?) ?? 0,
      lastIncorrectAt: rawLast is String ? DateTime.tryParse(rawLast) : null,
    );
  }

  final String formId;
  final String itemId;
  final int answeredCount;
  final int correctCount;
  final int incorrectCount;
  final DateTime? lastIncorrectAt;

  double? get accuracy =>
      answeredCount == 0 ? null : correctCount / answeredCount;

  Map<String, dynamic> toJson() => {
        'iid': itemId,
        'a': answeredCount,
        'c': correctCount,
        'x': incorrectCount,
        if (lastIncorrectAt != null)
          'li': lastIncorrectAt!.toUtc().toIso8601String(),
      };
}

/// 分析全体の永続化コンテナ（集計済みデータ＋イベントログ＋学習時間スパン）。
class AnalyticsSnapshot {
  const AnalyticsSnapshot({
    this.schemaVersion = currentSchemaVersion,
    this.events = const [],
    this.timeSpans = const [],
    this.seenNormalizedSentences = const {},
    this.processedEventIds = const {},
    this.dailyBuckets = const {},
    this.formBuckets = const {},
  });

  static const int currentSchemaVersion = 1;

  factory AnalyticsSnapshot.fromJson(Map<String, dynamic> json) {
    final rawEvents = (json['events'] as List<dynamic>?) ?? const [];
    final rawSpans = (json['timeSpans'] as List<dynamic>?) ?? const [];
    final rawSeen =
        (json['seenNormalizedSentences'] as List<dynamic>?) ?? const [];
    final rawProc = (json['processedEventIds'] as List<dynamic>?) ?? const [];
    final rawDaily =
        (json['dailyBuckets'] as Map<String, dynamic>?) ?? const {};
    final rawForms =
        (json['formBuckets'] as Map<String, dynamic>?) ?? const {};

    return AnalyticsSnapshot(
      schemaVersion: (json['schemaVersion'] as int?) ?? 1,
      events: List.unmodifiable([
        for (final e in rawEvents)
          if (e is Map<String, dynamic>) StudyEvent.fromJson(e),
      ]),
      timeSpans: List.unmodifiable([
        for (final s in rawSpans)
          if (s is Map<String, dynamic>) StudyTimeSpan.fromJson(s),
      ]),
      seenNormalizedSentences: Set.unmodifiable(rawSeen.whereType<String>()),
      processedEventIds: Set.unmodifiable(rawProc.whereType<String>()),
      dailyBuckets: Map.unmodifiable({
        for (final e in rawDaily.entries)
          if (e.value is Map<String, dynamic>)
            e.key: DailyAnalyticsBucket.fromJson(
              e.key,
              e.value as Map<String, dynamic>,
            ),
      }),
      formBuckets: Map.unmodifiable({
        for (final e in rawForms.entries)
          if (e.value is Map<String, dynamic>)
            e.key: FormAnalyticsBucket.fromJson(
              e.key,
              e.value as Map<String, dynamic>,
            ),
      }),
    );
  }

  static const AnalyticsSnapshot empty = AnalyticsSnapshot();

  final int schemaVersion;
  final List<StudyEvent> events;
  final List<StudyTimeSpan> timeSpans;
  final Set<String> seenNormalizedSentences;
  final Set<String> processedEventIds;
  final Map<String, DailyAnalyticsBucket> dailyBuckets;
  final Map<String, FormAnalyticsBucket> formBuckets;

  AnalyticsSnapshot copyWith({
    List<StudyEvent>? events,
    List<StudyTimeSpan>? timeSpans,
    Set<String>? seenNormalizedSentences,
    Set<String>? processedEventIds,
    Map<String, DailyAnalyticsBucket>? dailyBuckets,
    Map<String, FormAnalyticsBucket>? formBuckets,
  }) {
    return AnalyticsSnapshot(
      schemaVersion: schemaVersion,
      events: events ?? this.events,
      timeSpans: timeSpans ?? this.timeSpans,
      seenNormalizedSentences:
          seenNormalizedSentences ?? this.seenNormalizedSentences,
      processedEventIds: processedEventIds ?? this.processedEventIds,
      dailyBuckets: dailyBuckets ?? this.dailyBuckets,
      formBuckets: formBuckets ?? this.formBuckets,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'events': [for (final e in events) e.toJson()],
        'timeSpans': [for (final s in timeSpans) s.toJson()],
        if (seenNormalizedSentences.isNotEmpty)
          'seenNormalizedSentences': seenNormalizedSentences.toList(),
        if (processedEventIds.isNotEmpty)
          'processedEventIds': processedEventIds.toList(),
        if (dailyBuckets.isNotEmpty)
          'dailyBuckets': {
            for (final e in dailyBuckets.entries) e.key: e.value.toJson(),
          },
        if (formBuckets.isNotEmpty)
          'formBuckets': {
            for (final e in formBuckets.entries) e.key: e.value.toJson(),
          },
      };
}
