/// 学習モード専用の1単語あたり一時記憶状態。
/// 正式な形態別SRS（[Progress.formStates]）とは完全に分離して管理する。
class LearnWordTempState {
  LearnWordTempState({
    required this.itemId,
    this.stage = 1,
    List<String> completedStepIds = const [],
    this.tempMemoryStage = 0,
    this.correctCount = 0,
    this.incorrectCount = 0,
    this.consecutiveCorrect = 0,
    this.lastShownAt,
    this.lastAnsweredAt,
    this.nextDueAt,
    this.lastAttemptIncorrect = false,
    this.completed = false,
  }) : completedStepIds = List.unmodifiable(completedStepIds);

  factory LearnWordTempState.initial(String itemId) =>
      LearnWordTempState(itemId: itemId);

  factory LearnWordTempState.fromJson(
    String fallbackItemId,
    Map<String, dynamic> json,
  ) {
    DateTime? parseTime(Object? raw) {
      if (raw is String && raw.isNotEmpty) {
        return DateTime.tryParse(raw);
      }
      return null;
    }

    final rawCompleted = json['completedStepIds'];
    return LearnWordTempState(
      itemId: (json['itemId'] as String?) ?? fallbackItemId,
      stage: ((json['stage'] as int?) ?? 1).clamp(1, 6),
      completedStepIds: rawCompleted is List
          ? rawCompleted.whereType<String>().toList(growable: false)
          : const [],
      tempMemoryStage: ((json['tempMemoryStage'] as int?) ?? 0).clamp(0, 4),
      correctCount: (json['correctCount'] as int?) ?? 0,
      incorrectCount: (json['incorrectCount'] as int?) ?? 0,
      consecutiveCorrect: (json['consecutiveCorrect'] as int?) ?? 0,
      lastShownAt: parseTime(json['lastShownAt']),
      lastAnsweredAt: parseTime(json['lastAnsweredAt']),
      nextDueAt: parseTime(json['nextDueAt']),
      lastAttemptIncorrect: (json['lastAttemptIncorrect'] as bool?) ?? false,
      completed: (json['completed'] as bool?) ?? false,
    );
  }

  final String itemId;

  /// 現在進行中の学習段階（1〜6）
  final int stage;

  /// この単語で完了済みのステップID一覧
  final List<String> completedStepIds;

  /// 学習モード内の一時的な記憶段階（0〜4）
  final int tempMemoryStage;

  /// 学習モード内での正解回数
  final int correctCount;

  /// 学習モード内での不正解回数
  final int incorrectCount;

  /// 連続正解回数
  final int consecutiveCorrect;

  /// 前回出題日時
  final DateTime? lastShownAt;

  /// 前回回答日時
  final DateTime? lastAnsweredAt;

  /// 次回出題目安日時
  final DateTime? nextDueAt;

  /// 直近の回答が不正解だったか
  final bool lastAttemptIncorrect;

  /// 全必須ステップを完了したか
  final bool completed;

  bool hasCompletedStep(String stepId) => completedStepIds.contains(stepId);

  LearnWordTempState copyWith({
    int? stage,
    List<String>? completedStepIds,
    int? tempMemoryStage,
    int? correctCount,
    int? incorrectCount,
    int? consecutiveCorrect,
    DateTime? Function()? lastShownAt,
    DateTime? Function()? lastAnsweredAt,
    DateTime? Function()? nextDueAt,
    bool? lastAttemptIncorrect,
    bool? completed,
  }) {
    return LearnWordTempState(
      itemId: itemId,
      stage: stage ?? this.stage,
      completedStepIds: completedStepIds ?? this.completedStepIds,
      tempMemoryStage: tempMemoryStage ?? this.tempMemoryStage,
      correctCount: correctCount ?? this.correctCount,
      incorrectCount: incorrectCount ?? this.incorrectCount,
      consecutiveCorrect: consecutiveCorrect ?? this.consecutiveCorrect,
      lastShownAt: lastShownAt != null ? lastShownAt() : this.lastShownAt,
      lastAnsweredAt:
          lastAnsweredAt != null ? lastAnsweredAt() : this.lastAnsweredAt,
      nextDueAt: nextDueAt != null ? nextDueAt() : this.nextDueAt,
      lastAttemptIncorrect: lastAttemptIncorrect ?? this.lastAttemptIncorrect,
      completed: completed ?? this.completed,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'itemId': itemId,
      'stage': stage,
      'completedStepIds': completedStepIds,
      'tempMemoryStage': tempMemoryStage,
      'correctCount': correctCount,
      'incorrectCount': incorrectCount,
      'consecutiveCorrect': consecutiveCorrect,
      if (lastShownAt != null) 'lastShownAt': lastShownAt!.toIso8601String(),
      if (lastAnsweredAt != null)
        'lastAnsweredAt': lastAnsweredAt!.toIso8601String(),
      if (nextDueAt != null) 'nextDueAt': nextDueAt!.toIso8601String(),
      'lastAttemptIncorrect': lastAttemptIncorrect,
      'completed': completed,
    };
  }
}

/// 学習モードの途中状態（アプリ終了後も続きから再開するために保存する）。
///
/// `schedulingVersion == 1` は旧線形学習データ、
/// `schedulingVersion == 2` は SRS ベース優先順位付きランダム並行学習データ。
class LearnSessionProgress {
  LearnSessionProgress({
    required List<String> itemIds,
    this.currentWordIndex = 0,
    this.currentStepIndex = 0,
    List<String> completedItemIds = const [],
    this.schedulingVersion = currentSchedulingVersion,
    Map<String, LearnWordTempState> wordStates = const {},
    this.activeItemId,
    this.activeStepId,
    this.sessionId,
    this.updatedAt,
  })  : itemIds = List.unmodifiable(itemIds),
        completedItemIds = List.unmodifiable(completedItemIds),
        wordStates = Map.unmodifiable(wordStates);

  static const int currentSchedulingVersion = 2;

  factory LearnSessionProgress.fromJson(Map<String, dynamic> json) {
    final version = (json['schedulingVersion'] as int?) ?? 1;
    final rawWordStates = json['wordStates'];
    final wordStates = <String, LearnWordTempState>{};
    if (rawWordStates is Map<String, dynamic>) {
      for (final entry in rawWordStates.entries) {
        if (entry.value is Map<String, dynamic>) {
          wordStates[entry.key] = LearnWordTempState.fromJson(
            entry.key,
            entry.value as Map<String, dynamic>,
          );
        }
      }
    }
    final rawUpdatedAt = json['updatedAt'];
    return LearnSessionProgress(
      itemIds: ((json['itemIds'] as List<dynamic>?) ?? const []).cast<String>(),
      currentWordIndex: (json['currentWordIndex'] as int?) ?? 0,
      currentStepIndex: (json['currentStepIndex'] as int?) ?? 0,
      completedItemIds:
          ((json['completedItemIds'] as List<dynamic>?) ?? const [])
              .cast<String>(),
      schedulingVersion: version,
      wordStates: wordStates,
      activeItemId: json['activeItemId'] as String?,
      activeStepId: json['activeStepId'] as String?,
      sessionId: json['sessionId'] as String?,
      updatedAt:
          rawUpdatedAt is String ? DateTime.tryParse(rawUpdatedAt) : null,
    );
  }

  /// このセッションで学習する新規単語（最大5語）
  final List<String> itemIds;

  /// 旧線形データ互換用：現在学習中の単語添字
  final int currentWordIndex;

  /// 旧線形データ互換用：現在の単語内で進んでいるステップ番号
  final int currentStepIndex;

  /// このセッション内で学習完了済みの単語 ID
  final List<String> completedItemIds;

  /// スケジューリング形式バージョン（1: 旧線形 / 2: SRS重み付き並行）
  final int schedulingVersion;

  /// 各単語の個別進捗・一時記憶状態
  final Map<String, LearnWordTempState> wordStates;

  /// 現在表示中の単語 ID
  final String? activeItemId;

  /// 現在表示中のステップ ID
  final String? activeStepId;

  /// 端末間同期で同一セッションかを識別する ID（旧データ互換のため null 可）
  final String? sessionId;

  /// 最終更新日時（UTC 保存）
  final DateTime? updatedAt;

  /// [sessionId] が未付与の旧セッション向けの決定的なフォールバック識別子
  String get effectiveSessionId {
    if (sessionId != null && sessionId!.isNotEmpty) {
      return sessionId!;
    }
    final sorted = List<String>.of(itemIds)..sort();
    return 'legacy_${sorted.join('_')}';
  }

  String? get currentItemId {
    if (activeItemId != null && itemIds.contains(activeItemId)) {
      return activeItemId;
    }
    if (currentWordIndex >= 0 && currentWordIndex < itemIds.length) {
      return itemIds[currentWordIndex];
    }
    return null;
  }

  bool get isComplete {
    if (itemIds.isEmpty) return true;
    if (schedulingVersion >= 2 && wordStates.isNotEmpty) {
      return itemIds.every(
        (id) =>
            completedItemIds.contains(id) ||
            (wordStates[id]?.completed ?? false),
      );
    }
    return currentWordIndex >= itemIds.length ||
        itemIds.every((id) => completedItemIds.contains(id));
  }

  /// 未完了の単語としてこの学習セッションに含まれているか
  bool containsUnfinished(String itemId) {
    if (!itemIds.contains(itemId)) return false;
    if (completedItemIds.contains(itemId)) return false;
    return !(wordStates[itemId]?.completed ?? false);
  }

  /// 残り単語数
  int get remainingWordCount {
    var count = 0;
    for (final id in itemIds) {
      if (!completedItemIds.contains(id) &&
          !(wordStates[id]?.completed ?? false)) {
        count++;
      }
    }
    return count;
  }

  LearnSessionProgress copyWith({
    List<String>? itemIds,
    int? currentWordIndex,
    int? currentStepIndex,
    List<String>? completedItemIds,
    int? schedulingVersion,
    Map<String, LearnWordTempState>? wordStates,
    String? Function()? activeItemId,
    String? Function()? activeStepId,
    String? Function()? sessionId,
    DateTime? Function()? updatedAt,
  }) {
    return LearnSessionProgress(
      itemIds: itemIds ?? this.itemIds,
      currentWordIndex: currentWordIndex ?? this.currentWordIndex,
      currentStepIndex: currentStepIndex ?? this.currentStepIndex,
      completedItemIds: completedItemIds ?? this.completedItemIds,
      schedulingVersion: schedulingVersion ?? this.schedulingVersion,
      wordStates: wordStates ?? this.wordStates,
      activeItemId: activeItemId != null ? activeItemId() : this.activeItemId,
      activeStepId: activeStepId != null ? activeStepId() : this.activeStepId,
      sessionId: sessionId != null ? sessionId() : this.sessionId,
      updatedAt: updatedAt != null ? updatedAt() : this.updatedAt,
    );
  }

  /// 指定した単語 ID を途中状態から取り除き、残りの状態を調整する。
  /// 未完了の単語がもう残らない場合は null を返す。
  LearnSessionProgress? withoutItem(String itemId) {
    final removedIndex = itemIds.indexOf(itemId);
    if (removedIndex < 0) return this;
    final nextItemIds = [
      for (final id in itemIds)
        if (id != itemId) id,
    ];
    final nextCompleted = [
      for (final id in completedItemIds)
        if (id != itemId) id,
    ];
    final nextWordStates = <String, LearnWordTempState>{
      for (final entry in wordStates.entries)
        if (entry.key != itemId) entry.key: entry.value,
    };

    final hasRemaining = nextItemIds.any(
      (id) =>
          !nextCompleted.contains(id) &&
          !(nextWordStates[id]?.completed ?? false),
    );
    if (!hasRemaining || nextItemIds.isEmpty) {
      return null;
    }

    final int nextWordIndex;
    final int nextStepIndex;
    if (removedIndex < currentWordIndex) {
      nextWordIndex = currentWordIndex - 1;
      nextStepIndex = currentStepIndex;
    } else if (removedIndex == currentWordIndex) {
      nextWordIndex = currentWordIndex.clamp(0, nextItemIds.length - 1);
      nextStepIndex = 0;
    } else {
      nextWordIndex = currentWordIndex.clamp(0, nextItemIds.length - 1);
      nextStepIndex = currentStepIndex;
    }

    final nextActiveItemId = activeItemId == itemId ? null : activeItemId;
    final nextActiveStepId = activeItemId == itemId ? null : activeStepId;

    return LearnSessionProgress(
      itemIds: nextItemIds,
      currentWordIndex: nextWordIndex,
      currentStepIndex: nextStepIndex,
      completedItemIds: nextCompleted,
      schedulingVersion: schedulingVersion,
      wordStates: nextWordStates,
      activeItemId: nextActiveItemId,
      activeStepId: nextActiveStepId,
      sessionId: sessionId,
      updatedAt: updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schedulingVersion': schedulingVersion,
      'itemIds': itemIds,
      'currentWordIndex': currentWordIndex,
      'currentStepIndex': currentStepIndex,
      'completedItemIds': completedItemIds,
      'wordStates': {
        for (final entry in wordStates.entries) entry.key: entry.value.toJson(),
      },
      if (activeItemId != null) 'activeItemId': activeItemId,
      if (activeStepId != null) 'activeStepId': activeStepId,
      if (sessionId != null) 'sessionId': sessionId,
      if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    };
  }
}
