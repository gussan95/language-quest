/// 学習モードの途中状態（アプリ終了後も続きから再開するために保存する）。
class LearnSessionProgress {
  LearnSessionProgress({
    required List<String> itemIds,
    this.currentWordIndex = 0,
    this.currentStepIndex = 0,
    List<String> completedItemIds = const [],
  })  : itemIds = List.unmodifiable(itemIds),
        completedItemIds = List.unmodifiable(completedItemIds);

  factory LearnSessionProgress.fromJson(Map<String, dynamic> json) {
    return LearnSessionProgress(
      itemIds: ((json['itemIds'] as List<dynamic>?) ?? const []).cast<String>(),
      currentWordIndex: (json['currentWordIndex'] as int?) ?? 0,
      currentStepIndex: (json['currentStepIndex'] as int?) ?? 0,
      completedItemIds:
          ((json['completedItemIds'] as List<dynamic>?) ?? const [])
              .cast<String>(),
    );
  }

  /// このセッションで学習する新規単語（最大5語）
  final List<String> itemIds;

  /// 現在学習中の単語の添字（0 .. itemIds.length - 1）
  final int currentWordIndex;

  /// 現在の単語内で進んでいるステップ番号
  final int currentStepIndex;

  /// このセッション内で学習完了済みの単語 ID
  final List<String> completedItemIds;

  String? get currentItemId =>
      currentWordIndex >= 0 && currentWordIndex < itemIds.length
          ? itemIds[currentWordIndex]
          : null;

  bool get isComplete => itemIds.isEmpty || currentWordIndex >= itemIds.length;

  /// 未完了の単語としてこの学習セッションに含まれているか
  bool containsUnfinished(String itemId) =>
      itemIds.contains(itemId) && !completedItemIds.contains(itemId);

  /// 残り単語数
  int get remainingWordCount => itemIds.length - completedItemIds.length;

  LearnSessionProgress copyWith({
    List<String>? itemIds,
    int? currentWordIndex,
    int? currentStepIndex,
    List<String>? completedItemIds,
  }) {
    return LearnSessionProgress(
      itemIds: itemIds ?? this.itemIds,
      currentWordIndex: currentWordIndex ?? this.currentWordIndex,
      currentStepIndex: currentStepIndex ?? this.currentStepIndex,
      completedItemIds: completedItemIds ?? this.completedItemIds,
    );
  }

  /// 指定した単語 ID を途中状態から取り除き、現在の単語位置とステップを再調整する。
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
    final int nextWordIndex;
    final int nextStepIndex;
    if (removedIndex < currentWordIndex) {
      nextWordIndex = currentWordIndex - 1;
      nextStepIndex = currentStepIndex;
    } else if (removedIndex == currentWordIndex) {
      nextWordIndex = currentWordIndex;
      nextStepIndex = 0;
    } else {
      nextWordIndex = currentWordIndex;
      nextStepIndex = currentStepIndex;
    }
    if (nextItemIds.isEmpty || nextWordIndex >= nextItemIds.length) {
      return null;
    }
    return LearnSessionProgress(
      itemIds: nextItemIds,
      currentWordIndex: nextWordIndex,
      currentStepIndex: nextStepIndex,
      completedItemIds: nextCompleted,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'itemIds': itemIds,
      'currentWordIndex': currentWordIndex,
      'currentStepIndex': currentStepIndex,
      'completedItemIds': completedItemIds,
    };
  }
}
