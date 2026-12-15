import 'dart:math';

import '../data/content_repository.dart';
import '../models/memory_state.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'level_rules.dart';
import 'morphology_engine.dart';
import 'sentence_selector.dart';
import 'srs_rules.dart';

/// 出題理由（その問題を選ぶきっかけになった学習対象の状態）
enum EntryReason {
  /// 即復習キューの学習対象
  immediate,

  /// 復習可能日時を過ぎた学習対象
  due,

  /// 学習モード完了済み・SRS未開始（初回復習待ち）
  firstReview,

  /// 未学習の学習対象（学習モードまたは後方互換ビルド用）
  newItem,
}

class SessionEntry {
  const SessionEntry({
    required this.question,
    required this.reason,
    required this.anchorItemId,
    required this.evaluatedItemIds,
    this.forceTyping = false,
    this.formKey,
  });

  final Question question;
  final EntryReason reason;

  /// この問題を選ぶきっかけになった学習対象
  final String anchorItemId;

  /// この問題で記憶状態を更新する学習対象。
  final List<String> evaluatedItemIds;

  /// 長期定着段階（段階9〜15）のため入力式を強制し、選択式への切替を禁止するか
  final bool forceTyping;

  /// 定着モードで出題された語形キー（直前と同じ活用形の連続出題を避けるため）
  final String? formKey;
}

/// 定着モードの出題ロジック（優先順位・定着段階別の形式決定・文章解放判定）と集計。
///
/// 出題優先順位：①即復習キュー → ②SRS復習期限到来 → ③学習完了・SRS未開始（初回復習待ち）。
/// 未学習・学習途中の単語は定着モードでは一切出題しない。
class SessionBuilder {
  SessionBuilder._();

  static const int defaultSessionSize = 10;

  /// 動的定着モード用：呼び出し時点の [now] と [progress] から次の 1 問を選ぶ。
  /// 出題対象がなくなったら null を返す（復習完了画面へ遷移）。
  static SessionEntry? pickNextRetentionEntry({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
    required Random random,
    required bool userPrefersTyping,
    String? lastQuestionId,
    int? level,
  }) {
    final playerLevel = level ?? progress.unlockedLevel;

    final immediate = <MemoryState>[];
    final due = <MemoryState>[];
    final firstReview = <String>[];

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) continue;
      if (!_hasEligibleQuestion(content, progress, item.itemId, playerLevel)) {
        continue;
      }
      final state = progress.stateFor(item.itemId);
      if (state.learned && state.inImmediateQueue) {
        immediate.add(state);
      } else if (state.isDue(now)) {
        due.add(state);
      } else if (state.isReadyForFirstReview) {
        firstReview.add(item.itemId);
      }
    }

    final genderPending = progress.genderReviewPending;
    immediate.shuffle(random);
    immediate.sort((a, b) =>
        _compareWithGenderPriority(a, b, genderPending, (s) => s.queuedAt));
    due.shuffle(random);
    due.sort((a, b) =>
        _compareWithGenderPriority(a, b, genderPending, (s) => s.nextReviewAt));
    firstReview.shuffle(random);
    firstReview.sort((a, b) => content
        .itemById(a)!
        .difficultyLevel
        .compareTo(content.itemById(b)!.difficultyLevel));

    final anchors = <(String, EntryReason)>[
      for (final s in immediate) (s.itemId, EntryReason.immediate),
      for (final s in due) (s.itemId, EntryReason.due),
      for (final id in firstReview) (id, EntryReason.firstReview),
    ];

    if (anchors.isEmpty) {
      return null;
    }

    final reviewablePriority = <String>{
      for (final s in immediate) s.itemId,
      for (final s in due) s.itemId,
      for (final id in firstReview) id,
    };

    final effectiveLastId =
        lastQuestionId ?? SentenceSelector.lastQuestionId(progress);

    for (final (anchor, reason) in anchors) {
      final entry = _buildEntryForAnchor(
        anchor: anchor,
        reason: reason,
        content: content,
        progress: progress,
        playerLevel: playerLevel,
        random: random,
        userPrefersTyping: userPrefersTyping,
        reviewablePriority: reviewablePriority,
        covered: const {},
        usedQuestions: const {},
        lastQuestionId: effectiveLastId,
        allowCoveredOverlap: true,
      );
      if (entry != null) {
        return entry;
      }
    }
    return null;
  }

  /// 一括出題リスト構築（既存テスト互換・セッションプレビュー用）。
  /// 初期値は復習＋初回復習待ち＋（任意で）未学習から最大 [size] 問を組む。
  static List<SessionEntry> build({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
    required Random random,
    int size = defaultSessionSize,
    int? level,
    bool includeReview = true,
    bool includeNew = true,
    bool userPrefersTyping = false,
  }) {
    final playerLevel = level ?? progress.unlockedLevel;

    final immediate = <MemoryState>[];
    final due = <MemoryState>[];
    final firstReview = <String>[];
    final newItems = <String>[];

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) continue;
      if (!_hasEligibleQuestion(content, progress, item.itemId, playerLevel)) {
        continue;
      }
      final state = progress.stateFor(item.itemId);
      if (state.learned && state.inImmediateQueue) {
        immediate.add(state);
      } else if (state.isReadyForFirstReview) {
        firstReview.add(item.itemId);
      } else if (!state.learned) {
        newItems.add(item.itemId);
      } else if (state.isDue(now)) {
        due.add(state);
      }
    }

    final genderPending = progress.genderReviewPending;
    immediate.shuffle(random);
    immediate.sort((a, b) =>
        _compareWithGenderPriority(a, b, genderPending, (s) => s.queuedAt));
    due.shuffle(random);
    due.sort((a, b) =>
        _compareWithGenderPriority(a, b, genderPending, (s) => s.nextReviewAt));
    firstReview.shuffle(random);
    firstReview.sort((a, b) => content
        .itemById(a)!
        .difficultyLevel
        .compareTo(content.itemById(b)!.difficultyLevel));
    newItems.shuffle(random);
    newItems.sort((a, b) => content
        .itemById(a)!
        .difficultyLevel
        .compareTo(content.itemById(b)!.difficultyLevel));

    final anchors = <(String, EntryReason)>[
      if (includeReview) ...[
        for (final s in immediate) (s.itemId, EntryReason.immediate),
        for (final s in due) (s.itemId, EntryReason.due),
        for (final id in firstReview) (id, EntryReason.firstReview),
      ],
      if (includeNew)
        for (final id in newItems) (id, EntryReason.newItem),
    ];
    final priority = {
      for (final s in immediate) s.itemId,
      for (final s in due) s.itemId,
      for (final id in firstReview) id,
    };

    final lastQuestionId = SentenceSelector.lastQuestionId(progress);
    final covered = <String>{};
    final usedQuestions = <String>{};
    final entries = <SessionEntry>[];

    for (final (anchor, reason) in anchors) {
      if (entries.length >= size) break;
      if (covered.contains(anchor)) continue;

      final entry = _buildEntryForAnchor(
        anchor: anchor,
        reason: reason,
        content: content,
        progress: progress,
        playerLevel: playerLevel,
        random: random,
        userPrefersTyping: userPrefersTyping,
        reviewablePriority: priority,
        covered: covered,
        usedQuestions: usedQuestions,
        lastQuestionId: lastQuestionId,
        allowCoveredOverlap: false,
      );
      if (entry == null) continue;
      entries.add(entry);
      covered.addAll(entry.question.targetItemIds);
      usedQuestions.add(entry.question.questionId);
    }
    return List.unmodifiable(entries);
  }

  static SessionEntry? _buildEntryForAnchor({
    required String anchor,
    required EntryReason reason,
    required ContentRepository content,
    required Progress progress,
    required int playerLevel,
    required Random random,
    required bool userPrefersTyping,
    required Set<String> reviewablePriority,
    required Set<String> covered,
    required Set<String> usedQuestions,
    required String? lastQuestionId,
    required bool allowCoveredOverlap,
  }) {
    final anchorState = progress.stateFor(anchor);
    final forceTyping = SrsRules.requiresTyping(anchorState);
    final canUseSentence = SentenceSelector.prefersSentence(anchorState);
    final effectiveTyping = forceTyping || userPrefersTyping;

    final candidates = content
        .questionsFor(anchor)
        .where((q) =>
            !usedQuestions.contains(q.questionId) &&
            LevelRules.isEligible(content, progress, q, playerLevel))
        .toList()
      ..shuffle(random);

    final sentences = canUseSentence
        ? candidates
            .where((q) =>
                q.questionType == QuestionType.sentence &&
                SentenceSelector.isEligibleForRetention(
                  q,
                  content: content,
                  progress: progress,
                ))
            .toList()
        : const <Question>[];

    if (canUseSentence && sentences.isNotEmpty) {
      final needsArticle = progress.genderReviewPending.contains(anchor) &&
          sentences.any((q) => _hasArticleBefore(q, anchor));
      final lastForm = progress.lastFormByItem[anchor];
      final best = SentenceSelector.pickSentence(
        sentences,
        reviewable: reviewablePriority,
        covered: covered,
        lastQuestionId: lastQuestionId,
        random: random,
        prefer: needsArticle
            ? (q) => _hasArticleBefore(q, anchor)
            : (q) =>
                _differsFromLastForm(content, q, anchor, lastForm) &&
                LevelRules.questionLevel(content, q) == playerLevel &&
                !LevelRules.sentenceMastered(progress, q),
      );
      final formTag = (best.targetWordForms[anchor] ?? const []).isNotEmpty
          ? 'sentence_${best.targetWordForms[anchor]!.first.toLowerCase()}'
          : null;
      return SessionEntry(
        question: best,
        reason: reason,
        anchorItemId: anchor,
        evaluatedItemIds: List.unmodifiable(
          best.targetItemIds.where((id) =>
              (allowCoveredOverlap || !covered.contains(id)) &&
              !progress.isExcluded(id)),
        ),
        forceTyping: forceTyping,
        formKey: formTag,
      );
    }

    // 単語・活用・品詞変化問題の候補を集める（段階1〜4・初回復習待ち・文章フォールバック）
    final words = content
        .wordQuestionsFor(anchor)
        .where((q) =>
            !usedQuestions.contains(q.questionId) &&
            LevelRules.isEligible(content, progress, q, playerLevel) &&
            SentenceSelector.isEligibleForRetention(
              q,
              content: content,
              progress: progress,
            ))
        .toList();

    final item = content.itemById(anchor);
    final formCandidates = <({Question q, String formKey})>[
      for (final w in words) (q: w, formKey: 'base'),
      if (item != null && reason != EntryReason.newItem)
        for (final fq in MorphologyEngine.retentionFormQuestionsFor(
          item,
          typingOnly: effectiveTyping,
        ))
          if (!usedQuestions.contains(fq.question.questionId))
            (q: fq.question, formKey: fq.formKey),
    ];

    if (formCandidates.isEmpty) {
      return null;
    }

    final picked = _pickWordOrFormQuestion(
      formCandidates,
      anchor: anchor,
      progress: progress,
      lastQuestionId: lastQuestionId,
      random: random,
      preferArticle: progress.genderReviewPending.contains(anchor),
    );

    return SessionEntry(
      question: picked.q,
      reason: reason,
      anchorItemId: anchor,
      evaluatedItemIds: List.unmodifiable(
        picked.q.targetItemIds.where((id) =>
            (allowCoveredOverlap || !covered.contains(id)) &&
            !progress.isExcluded(id)),
      ),
      forceTyping: forceTyping,
      formKey: picked.formKey,
    );
  }

  static bool _differsFromLastForm(
    ContentRepository content,
    Question q,
    String anchor,
    String? lastForm,
  ) {
    if (lastForm == null) return true;
    final forms = q.targetWordForms[anchor] ?? const [];
    if (forms.isEmpty) return true;
    return !lastForm.endsWith(forms.first.toLowerCase());
  }

  static ({Question q, String formKey}) _pickWordOrFormQuestion(
    List<({Question q, String formKey})> pool, {
    required String anchor,
    required Progress progress,
    required String? lastQuestionId,
    required Random random,
    required bool preferArticle,
  }) {
    if (preferArticle) {
      final articlePool =
          pool.where((e) => e.formKey.startsWith('noun_def_')).toList();
      if (articlePool.isNotEmpty) {
        return articlePool[random.nextInt(articlePool.length)];
      }
    }

    final lastForm = progress.lastFormByItem[anchor];
    var candidates = pool;

    // 同じ活用形・変化形ばかり連続しないよう、直前と異なる formKey を優先
    if (lastForm != null) {
      final varied = pool.where((e) => e.formKey != lastForm).toList();
      if (varied.isNotEmpty) {
        candidates = varied;
      }
    }
    if (lastQuestionId != null && candidates.length > 1) {
      final withoutLast =
          candidates.where((e) => e.q.questionId != lastQuestionId).toList();
      if (withoutLast.isNotEmpty) {
        candidates = withoutLast;
      }
    }

    // 登録済み単語問題 vs 自動活用問題の偏りを抑えつつランダム選択
    final shuffled = List<({Question q, String formKey})>.of(candidates)
      ..shuffle(random);
    return shuffled.first;
  }

  /// ホーム画面用：学習済み単語数（初回復習待ち＋SRS開始済み）
  static int learnedCount({
    required ContentRepository content,
    required Progress progress,
  }) {
    return content.items
        .where((item) => progress.stateFor(item.itemId).learned)
        .where((item) => _reviewable(content, progress, item.itemId))
        .length;
  }

  /// ホーム画面用：現在のプレイヤーレベルで学習可能な未学習単語数（学習途中を除く）
  static int unlearnedCount({
    required ContentRepository content,
    required Progress progress,
  }) {
    final unlocked = progress.unlockedLevel;
    return content.items.where((item) {
      if (progress.isExcluded(item.itemId)) return false;
      if (progress.learningStatusOf(item.itemId) !=
          WordLearningStatus.unlearned) {
        return false;
      }
      return item.difficultyLevel <= unlocked;
    }).length;
  }

  /// 後方互換エイリアス：[unlearnedCount] と同値。
  static int newCount({
    required ContentRepository content,
    required Progress progress,
  }) =>
      unlearnedCount(content: content, progress: progress);

  /// ホーム画面用：学習完了済み・SRS未開始（初回復習待ち）の単語数
  static int firstReviewWaitingCount({
    required ContentRepository content,
    required Progress progress,
  }) {
    return content.items
        .where((item) => progress.stateFor(item.itemId).isReadyForFirstReview)
        .where((item) => _reviewable(content, progress, item.itemId))
        .length;
  }

  /// ホーム画面用：即復習キューの件数
  static int immediateCount({
    required ContentRepository content,
    required Progress progress,
  }) {
    return content.items
        .where((item) {
          final s = progress.stateFor(item.itemId);
          return s.learned && s.inImmediateQueue;
        })
        .where((item) => _reviewable(content, progress, item.itemId))
        .length;
  }

  /// ホーム画面用：SRS復習期限に到達している単語数（即復習除く）
  static int dueCount({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    return content.items
        .where((item) => progress.stateFor(item.itemId).isDue(now))
        .where((item) => _reviewable(content, progress, item.itemId))
        .length;
  }

  /// ホーム画面用：定着モード出題対象総数（初回復習待ち・期限到達・即復習を重複なく集計）
  static int totalRetentionCount({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    final ids = <String>{};
    for (final item in content.items) {
      if (!_reviewable(content, progress, item.itemId)) continue;
      final s = progress.stateFor(item.itemId);
      if ((s.learned && s.inImmediateQueue) ||
          s.isDue(now) ||
          s.isReadyForFirstReview) {
        ids.add(item.itemId);
      }
    }
    return ids.length;
  }

  /// 出題できる単語がないとき、次にSRS復習できるようになる日時（なければ null）
  static DateTime? nextAvailableAt({
    required ContentRepository content,
    required Progress progress,
  }) {
    DateTime? earliest;
    for (final item in content.items) {
      final state = progress.stateFor(item.itemId);
      final next = state.nextReviewAt;
      if (!state.isSrsStarted ||
          state.inImmediateQueue ||
          next == null ||
          !_reviewable(content, progress, item.itemId)) {
        continue;
      }
      if (earliest == null || next.isBefore(earliest)) {
        earliest = next;
      }
    }
    return earliest;
  }

  static bool _hasEligibleQuestion(
    ContentRepository content,
    Progress progress,
    String itemId,
    int playerLevel,
  ) {
    return content.questionsFor(itemId).any((q) =>
            LevelRules.isEligible(content, progress, q, playerLevel) &&
            (q.questionType == QuestionType.sentence
                ? SentenceSelector.analyzeQuestion(q, content).isComplete
                : SentenceSelector.isEligibleForRetention(
                    q,
                    content: content,
                    progress: progress,
                  ))) ||
        content.wordQuestionsFor(itemId).any((q) =>
            LevelRules.isEligible(content, progress, q, playerLevel) &&
            SentenceSelector.isEligibleForRetention(
              q,
              content: content,
              progress: progress,
            ));
  }

  /// 単語 [itemId] が現在のプレイヤーレベル・除外設定のもとで出題可能か（共通判定）。
  static bool isItemReviewable({
    required ContentRepository content,
    required Progress progress,
    required String itemId,
  }) =>
      _reviewable(content, progress, itemId);

  static bool _reviewable(
    ContentRepository content,
    Progress progress,
    String itemId,
  ) {
    if (progress.isExcluded(itemId)) {
      return false;
    }
    return _hasEligibleQuestion(
      content,
      progress,
      itemId,
      progress.unlockedLevel,
    );
  }

  /// 正解文で、学習対象 [itemId] の語の直前に冠詞があるか
  static bool _hasArticleBefore(Question q, String itemId) {
    final tokens = AnswerChecker.tokenize(q.answerEs, foldAccents: false);
    for (final form in q.targetWordForms[itemId] ?? const <String>[]) {
      final i = tokens.indexOf(form.toLowerCase());
      if (i > 0 && NounInfo.isArticle(tokens[i - 1])) {
        return true;
      }
    }
    return false;
  }

  static int _compareWithGenderPriority(
    MemoryState a,
    MemoryState b,
    Set<String> genderPending,
    DateTime? Function(MemoryState) dateOf,
  ) {
    final ga = genderPending.contains(a.itemId) ? 0 : 1;
    final gb = genderPending.contains(b.itemId) ? 0 : 1;
    return ga != gb ? ga - gb : _compareDates(dateOf(a), dateOf(b));
  }

  static int _compareDates(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return -1;
    if (b == null) return 1;
    return a.compareTo(b);
  }
}
