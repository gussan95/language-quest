/// 単語の学習状態（SRS の定着段階とは明確に区別する）。
enum WordLearningStatus {
  /// まだ学習モードに入っていない
  unlearned,

  /// 学習モードで学習中（未完了）
  inProgress,

  /// 学習モードを完了済み（定着モードの初回復習待ち・SRS 未開始）
  readyForReview,

  /// 定着モードで初回回答を終え、SRS が開始されている
  inSrs,
}

/// 学習対象ごとの記憶状態（保存データ）。
class MemoryState {
  const MemoryState({
    required this.itemId,
    required this.level,
    required this.lastAnsweredAt,
    required this.nextReviewAt,
    required this.correctCount,
    required this.incorrectCount,
    required this.learned,
    this.reviewStage = noStage,
    this.inImmediateQueue = false,
    this.queuedAt,
    this.consecutiveCorrect = 0,
    bool? srsStarted,
  }) : srsStarted =
            srsStarted ?? (learned && (reviewStage >= 0 || inImmediateQueue));

  /// 定着段階がまだない（未学習・学習完了SRS未開始・旧即復習）ことを表す。
  static const int noStage = -1;

  /// 未学習の状態。Lv.1として扱うが、復習期限は設定しない。
  factory MemoryState.initial(String itemId) {
    return MemoryState(
      itemId: itemId,
      level: 1,
      lastAnsweredAt: null,
      nextReviewAt: null,
      correctCount: 0,
      incorrectCount: 0,
      learned: false,
      srsStarted: false,
    );
  }

  /// 学習モードを完了し、定着モードの初回復習を待っている状態。
  /// この時点では SRS（定着段階・復習期限・復習タイマー）を開始しない。
  factory MemoryState.readyForReview(String itemId) {
    return MemoryState(
      itemId: itemId,
      level: 1,
      lastAnsweredAt: null,
      nextReviewAt: null,
      correctCount: 0,
      incorrectCount: 0,
      learned: true,
      reviewStage: noStage,
      inImmediateQueue: false,
      queuedAt: null,
      consecutiveCorrect: 0,
      srsStarted: false,
    );
  }

  factory MemoryState.fromJson(Map<String, dynamic> json) {
    final learned = json['learned'] as bool;
    final reviewStage = (json['reviewStage'] as int?) ?? noStage;
    final inImmediateQueue = (json['inImmediateQueue'] as bool?) ?? false;
    // v1〜v4 の旧保存データには srsStarted がないため、
    // 既存の learned == true は「学習完了済み・SRS開始済み」として移行する。
    final srsStarted = (json['srsStarted'] as bool?) ?? learned;
    return MemoryState(
      itemId: json['itemId'] as String,
      level: json['level'] as int,
      lastAnsweredAt: _parseDate(json['lastAnsweredAt']),
      nextReviewAt: _parseDate(json['nextReviewAt']),
      correctCount: json['correctCount'] as int,
      incorrectCount: json['incorrectCount'] as int,
      learned: learned,
      reviewStage: reviewStage,
      inImmediateQueue: inImmediateQueue,
      queuedAt: _parseDate(json['queuedAt']),
      consecutiveCorrect: (json['consecutiveCorrect'] as int?) ?? 0,
      srsStarted: srsStarted,
    );
  }

  final String itemId;

  /// 内部補助レベル（1〜7）
  final int level;
  final DateTime? lastAnsweredAt;

  /// 次回復習可能日時（即復習キューや SRS 未開始の間は null）
  final DateTime? nextReviewAt;
  final int correctCount;
  final int incorrectCount;
  final bool learned;

  /// 定着段階（SrsRules.stageIntervals の添字 0〜14）。
  /// SRS 未開始の場合は [noStage]。
  final int reviewStage;

  /// 即復習キューに登録されているか
  final bool inImmediateQueue;

  /// 即復習キューに登録された日時（古いものから出題する）
  final DateTime? queuedAt;
  final int consecutiveCorrect;

  /// 定着モードで初回回答を行い SRS が開始されているか
  final bool srsStarted;

  /// 学習モードを完了しているが、定着モードの初回回答前（SRS 未開始）か
  bool get isReadyForFirstReview => learned && !srsStarted && !inImmediateQueue;

  /// 定着モードで SRS が開始されているか
  bool get isSrsStarted =>
      learned && srsStarted && (reviewStage >= 0 || inImmediateQueue);

  /// SRS 開始済みで即復習キューになく、復習可能日時を過ぎている（ちょうどを含む）か。
  bool isDue(DateTime now) {
    final next = nextReviewAt;
    return learned &&
        srsStarted &&
        !inImmediateQueue &&
        next != null &&
        !next.isAfter(now);
  }

  MemoryState copyWith({
    int? level,
    DateTime? lastAnsweredAt,
    DateTime? Function()? nextReviewAt,
    int? correctCount,
    int? incorrectCount,
    bool? learned,
    int? reviewStage,
    bool? inImmediateQueue,
    DateTime? Function()? queuedAt,
    int? consecutiveCorrect,
    bool? srsStarted,
  }) {
    return MemoryState(
      itemId: itemId,
      level: level ?? this.level,
      lastAnsweredAt: lastAnsweredAt ?? this.lastAnsweredAt,
      nextReviewAt: nextReviewAt != null ? nextReviewAt() : this.nextReviewAt,
      correctCount: correctCount ?? this.correctCount,
      incorrectCount: incorrectCount ?? this.incorrectCount,
      learned: learned ?? this.learned,
      reviewStage: reviewStage ?? this.reviewStage,
      inImmediateQueue: inImmediateQueue ?? this.inImmediateQueue,
      queuedAt: queuedAt != null ? queuedAt() : this.queuedAt,
      consecutiveCorrect: consecutiveCorrect ?? this.consecutiveCorrect,
      srsStarted: srsStarted ?? this.srsStarted,
    );
  }

  /// 単語IDのみを新しいIDへ差し替えた記憶状態を返す（ID移行用）。
  MemoryState withItemId(String newItemId) {
    return MemoryState(
      itemId: newItemId,
      level: level,
      lastAnsweredAt: lastAnsweredAt,
      nextReviewAt: nextReviewAt,
      correctCount: correctCount,
      incorrectCount: incorrectCount,
      learned: learned,
      reviewStage: reviewStage,
      inImmediateQueue: inImmediateQueue,
      queuedAt: queuedAt,
      consecutiveCorrect: consecutiveCorrect,
      srsStarted: srsStarted,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'itemId': itemId,
      'level': level,
      'lastAnsweredAt': lastAnsweredAt?.toUtc().toIso8601String(),
      'nextReviewAt': nextReviewAt?.toUtc().toIso8601String(),
      'correctCount': correctCount,
      'incorrectCount': incorrectCount,
      'learned': learned,
      'reviewStage': reviewStage,
      'inImmediateQueue': inImmediateQueue,
      'queuedAt': queuedAt?.toUtc().toIso8601String(),
      'consecutiveCorrect': consecutiveCorrect,
      'srsStarted': srsStarted,
    };
  }

  static DateTime? _parseDate(Object? value) {
    return value == null ? null : DateTime.parse(value as String);
  }
}
