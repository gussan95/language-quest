import 'dart:math' as math;

import '../data/content_repository.dart';
import '../logic/form_catalog.dart';
import '../logic/srs_rules.dart';
import 'learn_session_progress.dart';
import 'memory_state.dart';
import 'sentence_record.dart';

/// 保存対象の学習状況全体（各学習対象の記憶状態・形態別SRS・即復習キュー・
/// 文章ごとの学習履歴・解放済みのプレイヤーレベル・冠詞の誤り・学習モード進捗）。
/// 1つの値としてまとめて保存することで、一部だけ保存された状態にならないようにする。
/// （以前のバージョンの累計EXPや習熟度％は読み込み時に安全に無視・移行する）
class Progress {
  const Progress({
    required this.states,
    this.formStates = const {},
    this.questionLastSeen = const {},
    this.questionSeenCounts = const {},
    this.recentQuestionIds = const [],
    this.recentPatterns = const [],
    this.sentenceRecords = const {},
    this.unlockedLevel = 1,
    this.genderErrorCounts = const {},
    this.genderReviewPending = const {},
    this.excludedItemIds = const {},
    this.activeLearnSession,
    this.lastFormByItem = const {},
  });

  static const int currentVersion = 6;
  static const int maxRecentQuestionIds = 20;
  static const int maxRecentPatterns = 12;

  /// 将来やむを得ず単語IDを変更する場合の「旧ID → 新ID」対応表。
  /// 変更がない通常時は空のままとする。
  static const Map<String, String> itemIdAliases = {};

  /// 旧8段階SRS（v2〜v4）から新15段階SRS（v5）への復習間隔対応表。
  /// 旧: [1分(0), 3分(1), 10分(2), 30分(3), 1時間(4), 1日(5), 3日(6), 7日(7)]
  /// 新: [15秒(0), 30秒(1), 1分(2), 3分(3), 10分(4), 30分(5), 1時間(6), 3時間(7), 8時間(8), 1日(9), 3日(10), 7日(11), 14日(12), 30日(13), 90日(14)]
  static const List<int> v4ToV5StageMap = [2, 3, 4, 5, 6, 9, 10, 11];

  static const Progress empty = Progress(states: {});

  factory Progress.fromJson(Map<String, dynamic> json) {
    final version = (json['version'] as int?) ?? 1;
    final rawStates = (json['states'] as Map<String, dynamic>?) ?? const {};
    final states = <String, MemoryState>{
      for (final entry in rawStates.entries)
        entry.key: _readState(entry.value as Map<String, dynamic>, version),
    };
    final rawFormStates =
        (json['formStates'] as Map<String, dynamic>?) ?? const {};
    final formStates = <String, MemoryState>{
      for (final entry in rawFormStates.entries)
        entry.key: _readState(entry.value as Map<String, dynamic>, version),
    };
    final rawSeen =
        (json['questionLastSeen'] as Map<String, dynamic>?) ?? const {};
    final rawSeenCounts =
        (json['questionSeenCounts'] as Map<String, dynamic>?) ?? const {};
    final rawRecentIds =
        (json['recentQuestionIds'] as List<dynamic>?) ?? const [];
    final rawRecentPatterns =
        (json['recentPatterns'] as List<dynamic>?) ?? const [];
    final rawSentences =
        (json['sentenceRecords'] as Map<String, dynamic>?) ?? const {};
    final rawLearn = json['activeLearnSession'];
    final rawLastForms =
        (json['lastFormByItem'] as Map<String, dynamic>?) ?? const {};
    return Progress(
      states: Map.unmodifiable(states),
      formStates: Map.unmodifiable(formStates),
      questionLastSeen: Map.unmodifiable({
        for (final entry in rawSeen.entries)
          entry.key: DateTime.parse(entry.value as String),
      }),
      questionSeenCounts: Map.unmodifiable({
        for (final entry in rawSeenCounts.entries)
          if (entry.value is int) entry.key: entry.value as int,
      }),
      recentQuestionIds: List.unmodifiable(
        rawRecentIds.whereType<String>(),
      ),
      recentPatterns: List.unmodifiable(
        rawRecentPatterns.whereType<String>(),
      ),
      // v2以前は文章ごとの履歴がないため、すべて未習得から始める
      // （出題日時だけでは正解したか分からないので推測しない）。
      sentenceRecords: Map.unmodifiable({
        for (final entry in rawSentences.entries)
          entry.key:
              SentenceRecord.fromJson(entry.value as Map<String, dynamic>),
      }),
      // v2以前はプレイヤーLv.1から始める。
      unlockedLevel: (json['unlockedLevel'] as int?) ?? 1,
      genderErrorCounts: Map.unmodifiable({
        for (final entry
            in ((json['genderErrorCounts'] as Map<String, dynamic>?) ??
                    const {})
                .entries)
          entry.key: entry.value as int,
      }),
      genderReviewPending: Set.unmodifiable(
        ((json['genderReviewPending'] as List<dynamic>?) ?? const [])
            .cast<String>(),
      ),
      // v3以前は「出題しない」単語なし
      excludedItemIds: Set.unmodifiable(
        ((json['excludedItemIds'] as List<dynamic>?) ?? const [])
            .cast<String>(),
      ),
      activeLearnSession: rawLearn is Map<String, dynamic>
          ? LearnSessionProgress.fromJson(rawLearn)
          : null,
      lastFormByItem: Map.unmodifiable({
        for (final entry in rawLastForms.entries)
          if (entry.value is String) entry.key: entry.value as String,
      }),
    );
  }

  final Map<String, MemoryState> states;

  /// 形態ID（`<itemId>::<formTag>`）ごとの独立したSRS記憶状態
  final Map<String, MemoryState> formStates;

  /// 問題ごとの最終出題日時（同じ学習対象の例文を順に使うため）
  final Map<String, DateTime> questionLastSeen;

  /// 問題ごとの累計出題回数（出題多様化で未出題・低頻度問題を優先するため）
  final Map<String, int> questionSeenCounts;

  /// 直近に出題した問題IDの履歴（新しい順ではなく末尾が最新、最大 [maxRecentQuestionIds] 件）
  final List<String> recentQuestionIds;

  /// 直近に使用した文法パターンタグの履歴（末尾が最新、最大 [maxRecentPatterns] 件）
  final List<String> recentPatterns;

  /// 文章（問題ID）ごとの学習履歴
  final Map<String, SentenceRecord> sentenceRecords;

  /// 解放済みのプレイヤーレベル（出題できる単語・文章のレベルの上限）。
  /// 一度解放したレベルは下がらない。
  final int unlockedLevel;

  /// 名詞ごとの冠詞（性）の誤りの回数
  final Map<String, int> genderErrorCounts;

  /// 冠詞（性）を間違えたあと、まだ正しく答えていない名詞（優先して復習する）
  final Set<String> genderReviewPending;

  /// 「出題しない」に入れた単語。出題のきっかけにせず、例文に含まれても記録しない。
  /// 記憶状態はそのまま残し、「出題に戻す」と続きから復習できる。
  final Set<String> excludedItemIds;

  /// 学習モードの途中経過（中断・再起動後に続きから再開する）
  final LearnSessionProgress? activeLearnSession;

  /// 定着モードで直前に出題した活用形・変化形のキー（同じ形ばかり出題しないため）
  final Map<String, String> lastFormByItem;

  bool isExcluded(String itemId) => excludedItemIds.contains(itemId);

  MemoryState stateFor(String itemId) {
    return states[itemId] ?? MemoryState.initial(itemId);
  }

  MemoryState formStateFor(String formId) {
    return formStates[formId] ?? MemoryState.initial(formId);
  }

  /// v5以前の親単語単位 `states` から、欠落している形態別 `formStates` を冪等に移行する。
  ///
  /// - 既存の `formStates[formId]` は絶対に上書きしない。
  /// - 過去の履歴から形態別成績を推測せず、原形の定着段階・復習期限を初期値として引き継ぐ。
  /// - 復習期限の延期や `unlockedLevel` の低下は一切行わない。
  Progress migrateToFormStates(ContentRepository content) {
    if (states.isEmpty) {
      return this;
    }
    final catalog = FormCatalog.of(content);
    Map<String, MemoryState>? nextForms;
    for (final entry in states.entries) {
      final parent = entry.value;
      if (!parent.learned && !parent.isSrsStarted && !parent.inImmediateQueue) {
        continue;
      }
      final forms = catalog.formsFor(entry.key);
      if (forms.isEmpty) continue;
      for (final form in forms) {
        if (formStates.containsKey(form.formId)) continue;
        nextForms ??= Map<String, MemoryState>.of(formStates);
        nextForms[form.formId] = parent.withItemId(form.formId);
      }
    }
    if (nextForms == null) {
      return this;
    }
    return copyWith(formStates: Map.unmodifiable(nextForms));
  }

  /// 単語の現在の学習状態（未学習 / 学習途中 / 学習完了・SRS未開始 / SRS開始済み）
  WordLearningStatus learningStatusOf(String itemId) {
    final s = stateFor(itemId);
    if (s.isSrsStarted || s.inImmediateQueue) {
      return WordLearningStatus.inSrs;
    }
    if (s.isReadyForFirstReview) {
      return WordLearningStatus.readyForReview;
    }
    if (activeLearnSession?.containsUnfinished(itemId) == true) {
      return WordLearningStatus.inProgress;
    }
    return WordLearningStatus.unlearned;
  }

  /// [aliases] に従って旧単語IDの学習履歴を新単語IDへ安全に移行する。
  Progress migrateItemIds([Map<String, String> aliases = itemIdAliases]) {
    if (aliases.isEmpty) {
      return this;
    }
    var changed = false;
    final nextStates = <String, MemoryState>{};
    for (final entry in states.entries) {
      final targetId = _resolveAlias(entry.key, aliases);
      if (targetId != entry.key || entry.value.itemId != targetId) {
        changed = true;
      }
      final migrated = entry.value.itemId == targetId
          ? entry.value
          : entry.value.withItemId(targetId);
      final existing = nextStates[targetId];
      nextStates[targetId] =
          existing == null ? migrated : _preferNewerState(existing, migrated);
    }

    final nextCounts = <String, int>{};
    for (final entry in genderErrorCounts.entries) {
      final targetId = _resolveAlias(entry.key, aliases);
      if (targetId != entry.key) {
        changed = true;
      }
      nextCounts[targetId] = (nextCounts[targetId] ?? 0) + entry.value;
    }

    final nextPending = <String>{};
    for (final id in genderReviewPending) {
      final targetId = _resolveAlias(id, aliases);
      if (targetId != id) {
        changed = true;
      }
      nextPending.add(targetId);
    }

    final nextExcluded = <String>{};
    for (final id in excludedItemIds) {
      final targetId = _resolveAlias(id, aliases);
      if (targetId != id) {
        changed = true;
      }
      nextExcluded.add(targetId);
    }

    LearnSessionProgress? nextLearn = activeLearnSession;
    if (nextLearn != null) {
      final mappedItems =
          nextLearn.itemIds.map((id) => _resolveAlias(id, aliases)).toList();
      final mappedCompleted = nextLearn.completedItemIds
          .map((id) => _resolveAlias(id, aliases))
          .toList();
      if (!_listEquals(mappedItems, nextLearn.itemIds) ||
          !_listEquals(mappedCompleted, nextLearn.completedItemIds)) {
        changed = true;
        nextLearn = nextLearn.copyWith(
          itemIds: mappedItems,
          completedItemIds: mappedCompleted,
        );
      }
    }

    final nextLastForms = <String, String>{};
    for (final entry in lastFormByItem.entries) {
      final targetId = _resolveAlias(entry.key, aliases);
      if (targetId != entry.key) {
        changed = true;
      }
      nextLastForms[targetId] = entry.value;
    }

    if (!changed) {
      return this;
    }
    return copyWith(
      states: Map.unmodifiable(nextStates),
      genderErrorCounts: Map.unmodifiable(nextCounts),
      genderReviewPending: Set.unmodifiable(nextPending),
      excludedItemIds: Set.unmodifiable(nextExcluded),
      activeLearnSession: () => nextLearn,
      lastFormByItem: Map.unmodifiable(nextLastForms),
    );
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String _resolveAlias(String id, Map<String, String> aliases) {
    var current = id;
    final visited = <String>{current};
    while (aliases.containsKey(current)) {
      final next = aliases[current]!;
      if (!visited.add(next)) {
        break;
      }
      current = next;
    }
    return current;
  }

  static MemoryState _preferNewerState(MemoryState a, MemoryState b) {
    if (a.learned != b.learned) {
      return a.learned ? a : b;
    }
    final ta = a.lastAnsweredAt;
    final tb = b.lastAnsweredAt;
    if (ta != null && tb != null) {
      final cmp = ta.compareTo(tb);
      if (cmp != 0) {
        return cmp > 0 ? a : b;
      }
    } else if (ta != null || tb != null) {
      return ta != null ? a : b;
    }
    final countA = a.correctCount + a.incorrectCount;
    final countB = b.correctCount + b.incorrectCount;
    return countA >= countB ? a : b;
  }

  Progress copyWith({
    Map<String, MemoryState>? states,
    Map<String, MemoryState>? formStates,
    Map<String, DateTime>? questionLastSeen,
    Map<String, int>? questionSeenCounts,
    List<String>? recentQuestionIds,
    List<String>? recentPatterns,
    Map<String, SentenceRecord>? sentenceRecords,
    int? unlockedLevel,
    Map<String, int>? genderErrorCounts,
    Set<String>? genderReviewPending,
    Set<String>? excludedItemIds,
    LearnSessionProgress? Function()? activeLearnSession,
    Map<String, String>? lastFormByItem,
  }) {
    return Progress(
      states: states ?? this.states,
      formStates: formStates ?? this.formStates,
      questionLastSeen: questionLastSeen ?? this.questionLastSeen,
      questionSeenCounts: questionSeenCounts ?? this.questionSeenCounts,
      recentQuestionIds: recentQuestionIds ?? this.recentQuestionIds,
      recentPatterns: recentPatterns ?? this.recentPatterns,
      sentenceRecords: sentenceRecords ?? this.sentenceRecords,
      unlockedLevel: unlockedLevel ?? this.unlockedLevel,
      genderErrorCounts: genderErrorCounts ?? this.genderErrorCounts,
      genderReviewPending: genderReviewPending ?? this.genderReviewPending,
      excludedItemIds: excludedItemIds ?? this.excludedItemIds,
      activeLearnSession: activeLearnSession != null
          ? activeLearnSession()
          : this.activeLearnSession,
      lastFormByItem: lastFormByItem ?? this.lastFormByItem,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'version': currentVersion,
      'unlockedLevel': unlockedLevel,
      'states': {
        for (final entry in states.entries) entry.key: entry.value.toJson(),
      },
      if (formStates.isNotEmpty)
        'formStates': {
          for (final entry in formStates.entries)
            entry.key: entry.value.toJson(),
        },
      'questionLastSeen': {
        for (final entry in questionLastSeen.entries)
          entry.key: entry.value.toUtc().toIso8601String(),
      },
      if (questionSeenCounts.isNotEmpty)
        'questionSeenCounts': questionSeenCounts,
      if (recentQuestionIds.isNotEmpty) 'recentQuestionIds': recentQuestionIds,
      if (recentPatterns.isNotEmpty) 'recentPatterns': recentPatterns,
      'sentenceRecords': {
        for (final entry in sentenceRecords.entries)
          entry.key: entry.value.toJson(),
      },
      'genderErrorCounts': genderErrorCounts,
      'genderReviewPending': genderReviewPending.toList(),
      'excludedItemIds': excludedItemIds.toList(),
      if (activeLearnSession != null)
        'activeLearnSession': activeLearnSession!.toJson(),
      if (lastFormByItem.isNotEmpty) 'lastFormByItem': lastFormByItem,
    };
  }

  static MemoryState _readState(Map<String, dynamic> json, int version) {
    var state = MemoryState.fromJson(json);
    if (!state.learned) {
      return state.copyWith(srsStarted: false);
    }
    // v1（固定間隔：Lv.1=1分 … Lv.7=7日）から旧8段階相当へ補完
    if (version < 2 && !state.inImmediateQueue && state.reviewStage < 0) {
      state = state.copyWith(
        reviewStage: _v1StageForLevel(state.level),
        consecutiveCorrect: 0,
      );
    }
    // v1〜v4（旧8段階SRS）から v5（15段階SRS）へ、復習間隔の意味を基準に1回だけ移行する。
    // v5以降は変換しないことで、マイグレーションの重複適用を防ぐ。
    if (version < 5) {
      final oldStage = state.reviewStage < 0 ? 0 : state.reviewStage;
      final newStage = oldStage < v4ToV5StageMap.length
          ? v4ToV5StageMap[oldStage]
          : math.min(oldStage, SrsRules.lastStage);
      state = state.copyWith(
        reviewStage: newStage,
        srsStarted: true,
      );
    }
    // 旧データに即復習キュー（inImmediateQueue == true）が残っていた場合は、
    // 15秒後の通常復習（due）へ安全に移行して対象から欠落させない。
    if (state.inImmediateQueue) {
      final baseAt = state.queuedAt ??
          state.lastAnsweredAt ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      state = state.copyWith(
        inImmediateQueue: false,
        queuedAt: () => null,
        nextReviewAt: () =>
            state.nextReviewAt ?? baseAt.add(SrsRules.mistakeRetryInterval),
        reviewStage: state.reviewStage < 0 ? 0 : state.reviewStage,
        srsStarted: true,
        consecutiveCorrect: 0,
      );
    }
    return state;
  }

  /// v1の記憶レベル → 旧8段階の添字
  /// （Lv.1:1分, Lv.2:3分, Lv.3:10分, Lv.4:1時間, Lv.5:1日, Lv.6:3日, Lv.7:7日）
  static int _v1StageForLevel(int level) {
    const map = {1: 0, 2: 1, 3: 2, 4: 4, 5: 5, 6: 6, 7: 7};
    return map[level] ?? 0;
  }
}
