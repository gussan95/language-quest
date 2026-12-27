import 'dart:math';

import '../data/content_repository.dart';
import '../models/memory_state.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import '../models/word_form.dart';
import 'answer_checker.dart';
import 'form_catalog.dart';
import 'level_rules.dart';
import 'morphology_engine.dart';
import 'sentence_selector.dart';
import 'sentence_template_generator.dart';
import 'srs_rules.dart';

/// 定着復習の対象スコープ。
enum RetentionScope {
  /// 通常の定着モード（初回復習待ち・段階1〜8の短期/中期記憶）
  shortAndMid,

  /// 長期記憶チャレンジ（段階9〜15の長期記憶・文章入力強制）
  longTermChallenge,

  /// 全段階（クイック復習・通知・ウィジェット集計）
  all,
}

/// 単語数と形態数を区別した復習待ち集計結果。
class RetentionBreakdown {
  const RetentionBreakdown({
    required this.shortAndMidWords,
    required this.shortAndMidForms,
    required this.firstReviewForms,
    required this.shortDueForms,
    required this.midDueForms,
    required this.longTermTotalWords,
    required this.longTermTotalForms,
    required this.longTermDueWords,
    required this.longTermDueForms,
    required this.allDueWords,
    required this.allDueForms,
  });

  final int shortAndMidWords;
  final int shortAndMidForms;
  final int firstReviewForms;
  final int shortDueForms;
  final int midDueForms;
  final int longTermTotalWords;
  final int longTermTotalForms;
  final int longTermDueWords;
  final int longTermDueForms;
  final int allDueWords;
  final int allDueForms;
}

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
    this.primaryItemIds = const [],
    this.anchorFormId,
    this.evaluatedFormIds = const [],
    this.forceTyping = false,
    this.answerFormat = AnswerFormat.wordChoice,
    this.formKey,
    this.patternTag,
    this.formOccurrences,
  });

  final Question question;
  final EntryReason reason;

  /// この問題を選ぶきっかけになった学習対象（親単語ID）
  final String anchorItemId;

  /// この問題を選ぶきっかけになった形態ID（形態別SRS有効時）
  final String? anchorFormId;

  /// この問題で記憶状態を更新する学習対象（親単語ID）。
  final List<String> evaluatedItemIds;

  /// 連続出題防止の判定に使う主要学習対象の親単語ID（冠詞・前置詞・接続詞等の付随語を除く）。
  final List<String> primaryItemIds;

  /// 連続出題防止で参照する有効な主要学習対象ID一覧。
  List<String> get effectivePrimaryItemIds =>
      primaryItemIds.isNotEmpty ? primaryItemIds : [anchorItemId];

  /// この問題で形態別SRSを更新する形態ID。
  final List<String> evaluatedFormIds;

  /// 長期定着段階（段階9〜15）のため入力式を強制し、選択式への切替を禁止するか
  final bool forceTyping;

  /// 推奨・強制する回答形式
  final AnswerFormat answerFormat;

  /// 定着モードで出題された語形キー（直前と同じ活用形の連続出題を避けるため）
  final String? formKey;

  /// 出題多様化で直近回避に使うパターンタグ
  final String? patternTag;

  /// 文章問題で回答必須の形態出現リスト
  final List<FormTargetOccurrence>? formOccurrences;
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
    String? lastAnchorItemId,
    Set<String>? lastPrimaryItemIds,
    int? level,
    RetentionScope scope = RetentionScope.all,
  }) {
    final playerLevel = level ?? progress.unlockedLevel;
    final effectiveLastPrimary = lastPrimaryItemIds ??
        (lastAnchorItemId != null ? {lastAnchorItemId} : const <String>{});

    // 形態別SRSデータが存在する場合は形態単位で出題候補を選定する
    if (progress.formStates.isNotEmpty) {
      final formEntry = _pickNextFormRetentionEntry(
        content: content,
        progress: progress,
        now: now,
        random: random,
        userPrefersTyping: userPrefersTyping,
        lastQuestionId: lastQuestionId,
        lastAnchorItemId: lastAnchorItemId,
        lastPrimaryItemIds: effectiveLastPrimary,
        playerLevel: playerLevel,
        scope: scope,
      );
      if (formEntry != null) {
        return formEntry;
      }
      // 該当スコープに対象形態がなければそのまま終了（他スコープを混ぜない）
      return null;
    }

    final immediate = <MemoryState>[];
    final due = <MemoryState>[];
    final firstReview = <String>[];

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) continue;
      if (!_hasEligibleQuestion(content, progress, item.itemId, playerLevel)) {
        continue;
      }
      final state = progress.stateFor(item.itemId);
      if (!_matchesScope(state, scope)) continue;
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

    final orderedAnchors = lastAnchorItemId == null
        ? anchors
        : [
            for (final a in anchors)
              if (a.$1 != lastAnchorItemId) a,
            for (final a in anchors)
              if (a.$1 == lastAnchorItemId) a,
          ];

    final reviewablePriority = <String>{
      for (final s in immediate) s.itemId,
      for (final s in due) s.itemId,
      for (final id in firstReview) id,
    };

    final effectiveLastId =
        lastQuestionId ?? SentenceSelector.lastQuestionId(progress);

    for (final (anchor, reason) in orderedAnchors) {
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
        lastPrimaryItemIds: effectiveLastPrimary,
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
    Set<String> lastPrimaryItemIds = const {},
    required bool allowCoveredOverlap,
  }) {
    final anchorState = progress.stateFor(anchor);
    final forceTyping = SrsRules.requiresTyping(anchorState);
    final canUseSentence = SentenceSelector.prefersSentence(anchorState);
    final standardFormat = anchorState.isSrsStarted
        ? SrsRules.standardFormatForStage(
            anchorState.reviewStage < 0 ? 0 : anchorState.reviewStage,
          )
        : AnswerFormat.wordChoice;
    final effectiveFormat = (forceTyping || userPrefersTyping)
        ? AnswerFormat.typing
        : standardFormat;
    final effectiveTyping = forceTyping || userPrefersTyping;

    final candidates = content
        .questionsFor(anchor)
        .where((q) =>
            !usedQuestions.contains(q.questionId) &&
            LevelRules.isEligible(content, progress, q, playerLevel))
        .toList()
      ..shuffle(random);

    final shouldPreferSentence = canUseSentence &&
        (effectiveFormat == AnswerFormat.sentenceChoice ||
            effectiveFormat == AnswerFormat.typing);
    final sentences = shouldPreferSentence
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

    if (shouldPreferSentence && sentences.isNotEmpty) {
      final needsArticle = progress.genderReviewPending.contains(anchor) &&
          sentences.any((q) => _hasArticleBefore(q, anchor));
      final lastForm = progress.lastFormByItem[anchor];
      final best = SentenceSelector.pickSentence(
        sentences,
        reviewable: reviewablePriority,
        covered: covered,
        lastQuestionId: lastQuestionId,
        lastPrimaryItemIds: lastPrimaryItemIds,
        content: content,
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
      final evalIds = best.targetItemIds
          .where((id) =>
              (allowCoveredOverlap || !covered.contains(id)) &&
              !progress.isExcluded(id))
          .toList(growable: false);
      final primaryIds = _primaryItemIdsForSentence(
        anchorItemId: anchor,
        candidateItemIds: evalIds,
        content: content,
        progress: progress,
      );
      return SessionEntry(
        question: best,
        reason: reason,
        anchorItemId: anchor,
        evaluatedItemIds: List.unmodifiable(evalIds),
        primaryItemIds: primaryIds,
        forceTyping: forceTyping,
        answerFormat: forceTyping
            ? AnswerFormat.typing
            : (effectiveTyping
                ? AnswerFormat.typing
                : AnswerFormat.sentenceChoice),
        formKey: formTag,
      );
    }

    // 単語・活用・品詞変化問題の候補を集める（段階1〜4・初回復習待ち・文字選択・文章フォールバック）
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
          typingOnly: effectiveTyping ||
              effectiveFormat == AnswerFormat.letterChoice,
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

    final fallbackFormat = forceTyping || effectiveTyping
        ? AnswerFormat.typing
        : (effectiveFormat == AnswerFormat.sentenceChoice
            ? AnswerFormat.letterChoice
            : effectiveFormat);

    return SessionEntry(
      question: picked.q,
      reason: reason,
      anchorItemId: anchor,
      evaluatedItemIds: List.unmodifiable(
        picked.q.targetItemIds.where((id) =>
            (allowCoveredOverlap || !covered.contains(id)) &&
            !progress.isExcluded(id)),
      ),
      primaryItemIds: List.unmodifiable([anchor]),
      forceTyping: forceTyping,
      answerFormat: fallbackFormat,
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

  /// ホーム画面・通知・ウィジェット用の単語数・形態数内訳集計。
  static RetentionBreakdown retentionBreakdown({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
  }) {
    final catalog = FormCatalog.of(content);
    final shortMidWords = <String>{};
    var shortMidForms = 0;
    var firstReviewForms = 0;
    var shortDueForms = 0;
    var midDueForms = 0;
    final longTotalWords = <String>{};
    var longTotalForms = 0;
    final longDueWords = <String>{};
    var longDueForms = 0;
    final allDueWords = <String>{};
    var allDueForms = 0;

    final useFormStates = progress.formStates.isNotEmpty;
    for (final item in content.items) {
      if (!_reviewable(content, progress, item.itemId)) continue;
      if (useFormStates) {
        final forms = catalog.formsFor(item.itemId);
        for (final form in forms) {
          final fs = progress.formStateFor(form.formId);
          if (!fs.learned) continue;
          final isLong = fs.isSrsStarted &&
              fs.reviewStage >= SrsRules.typingRequiredMinStage;
          if (isLong) {
            longTotalWords.add(item.itemId);
            longTotalForms++;
          }
          final isImm = fs.inImmediateQueue;
          final isDue = fs.isDue(now);
          final isFirst = fs.isReadyForFirstReview;
          if (!isImm && !isDue && !isFirst) continue;

          allDueWords.add(item.itemId);
          allDueForms++;
          if (isLong) {
            longDueWords.add(item.itemId);
            longDueForms++;
          } else {
            shortMidWords.add(item.itemId);
            shortMidForms++;
            if (isFirst) {
              firstReviewForms++;
            } else if (fs.reviewStage < SrsRules.sentenceMinStage) {
              shortDueForms++;
            } else {
              midDueForms++;
            }
          }
        }
      } else {
        final s = progress.stateFor(item.itemId);
        if (!s.learned) continue;
        final isLong =
            s.isSrsStarted && s.reviewStage >= SrsRules.typingRequiredMinStage;
        if (isLong) {
          longTotalWords.add(item.itemId);
          longTotalForms++;
        }
        final isImm = s.inImmediateQueue;
        final isDue = s.isDue(now);
        final isFirst = s.isReadyForFirstReview;
        if (!isImm && !isDue && !isFirst) continue;

        allDueWords.add(item.itemId);
        allDueForms++;
        if (isLong) {
          longDueWords.add(item.itemId);
          longDueForms++;
        } else {
          shortMidWords.add(item.itemId);
          shortMidForms++;
          if (isFirst) {
            firstReviewForms++;
          } else if (s.reviewStage < SrsRules.sentenceMinStage) {
            shortDueForms++;
          } else {
            midDueForms++;
          }
        }
      }
    }

    return RetentionBreakdown(
      shortAndMidWords: shortMidWords.length,
      shortAndMidForms: shortMidForms,
      firstReviewForms: firstReviewForms,
      shortDueForms: shortDueForms,
      midDueForms: midDueForms,
      longTermTotalWords: longTotalWords.length,
      longTermTotalForms: longTotalForms,
      longTermDueWords: longDueWords.length,
      longTermDueForms: longDueForms,
      allDueWords: allDueWords.length,
      allDueForms: allDueForms,
    );
  }

  /// 出題できる単語・形態がないとき、次にSRS復習できるようになる日時（なければ null）
  static DateTime? nextAvailableAt({
    required ContentRepository content,
    required Progress progress,
    RetentionScope scope = RetentionScope.all,
  }) {
    final catalog = FormCatalog.of(content);
    final useFormStates = progress.formStates.isNotEmpty;
    DateTime? earliest;
    for (final item in content.items) {
      if (!_reviewable(content, progress, item.itemId)) continue;
      if (useFormStates) {
        for (final form in catalog.formsFor(item.itemId)) {
          final state = progress.formStateFor(form.formId);
          if (!_matchesScope(state, scope)) continue;
          final next = state.nextReviewAt;
          if (!state.isSrsStarted || state.inImmediateQueue || next == null) {
            continue;
          }
          if (earliest == null || next.isBefore(earliest)) {
            earliest = next;
          }
        }
      } else {
        final state = progress.stateFor(item.itemId);
        if (!_matchesScope(state, scope)) continue;
        final next = state.nextReviewAt;
        if (!state.isSrsStarted || state.inImmediateQueue || next == null) {
          continue;
        }
        if (earliest == null || next.isBefore(earliest)) {
          earliest = next;
        }
      }
    }
    return earliest;
  }

  static bool _matchesScope(MemoryState state, RetentionScope scope) {
    final isLong = state.isSrsStarted &&
        state.reviewStage >= SrsRules.typingRequiredMinStage;
    return switch (scope) {
      RetentionScope.all => true,
      RetentionScope.shortAndMid => !isLong,
      RetentionScope.longTermChallenge => isLong,
    };
  }

  static SessionEntry? _pickNextFormRetentionEntry({
    required ContentRepository content,
    required Progress progress,
    required DateTime now,
    required Random random,
    required bool userPrefersTyping,
    required String? lastQuestionId,
    String? lastAnchorItemId,
    Set<String> lastPrimaryItemIds = const {},
    required int playerLevel,
    required RetentionScope scope,
  }) {
    final catalog = FormCatalog.of(content);
    final immediate = <WordFormEntry>[];
    final due = <WordFormEntry>[];
    final firstReview = <WordFormEntry>[];

    for (final item in content.items) {
      if (progress.isExcluded(item.itemId)) continue;
      if (!_hasEligibleQuestion(content, progress, item.itemId, playerLevel)) {
        continue;
      }
      for (final form in catalog.formsFor(item.itemId)) {
        final state = progress.formStateFor(form.formId);
        if (!_matchesScope(state, scope)) continue;
        if (state.learned && state.inImmediateQueue) {
          immediate.add(form);
        } else if (state.isDue(now)) {
          due.add(form);
        } else if (state.isReadyForFirstReview) {
          firstReview.add(form);
        }
      }
    }

    int compareFormByDate(
      WordFormEntry a,
      WordFormEntry b,
      DateTime? Function(MemoryState) dateOf,
    ) {
      final ga = progress.genderReviewPending.contains(a.itemId) ? 0 : 1;
      final gb = progress.genderReviewPending.contains(b.itemId) ? 0 : 1;
      if (ga != gb) return ga - gb;
      return _compareDates(
        dateOf(progress.formStateFor(a.formId)),
        dateOf(progress.formStateFor(b.formId)),
      );
    }

    immediate.shuffle(random);
    immediate.sort((a, b) => compareFormByDate(a, b, (s) => s.queuedAt));
    due.shuffle(random);
    due.sort((a, b) => compareFormByDate(a, b, (s) => s.nextReviewAt));
    firstReview.shuffle(random);
    firstReview.sort((a, b) => content
        .itemById(a.itemId)!
        .difficultyLevel
        .compareTo(content.itemById(b.itemId)!.difficultyLevel));

    final anchors = <(WordFormEntry, EntryReason)>[
      for (final f in immediate) (f, EntryReason.immediate),
      for (final f in due) (f, EntryReason.due),
      for (final f in firstReview) (f, EntryReason.firstReview),
    ];
    if (anchors.isEmpty) return null;

    // 他に出題可能な親単語が存在する場合は直前と同じ親単語を一時除外し、
    // 残りの候補から既存のSRS優先順位を維持して選出する。
    // 同一原形の形態しか残っていない（または構築不可）場合のみ連続出題へフォールバックする。
    final orderedAnchors = lastAnchorItemId == null
        ? anchors
        : [
            for (final a in anchors)
              if (a.$1.itemId != lastAnchorItemId) a,
            for (final a in anchors)
              if (a.$1.itemId == lastAnchorItemId) a,
          ];

    final reviewableFormIds = {
      for (final f in immediate) f.formId,
      for (final f in due) f.formId,
      for (final f in firstReview) f.formId,
    };
    final effectiveLastId =
        lastQuestionId ?? SentenceSelector.lastQuestionId(progress);

    for (final (anchor, reason) in orderedAnchors) {
      final entry = _buildEntryForFormAnchor(
        anchor: anchor,
        reason: reason,
        content: content,
        catalog: catalog,
        progress: progress,
        playerLevel: playerLevel,
        random: random,
        userPrefersTyping: userPrefersTyping,
        reviewableFormIds: reviewableFormIds,
        lastQuestionId: effectiveLastId,
        lastPrimaryItemIds: lastPrimaryItemIds,
        scope: scope,
      );
      if (entry != null) return entry;
    }
    return null;
  }

  static SessionEntry? _buildEntryForFormAnchor({
    required WordFormEntry anchor,
    required EntryReason reason,
    required ContentRepository content,
    required FormCatalog catalog,
    required Progress progress,
    required int playerLevel,
    required Random random,
    required bool userPrefersTyping,
    required Set<String> reviewableFormIds,
    required String? lastQuestionId,
    Set<String> lastPrimaryItemIds = const {},
    required RetentionScope scope,
  }) {
    final fState = progress.formStateFor(anchor.formId);
    final forceTyping = SrsRules.requiresTyping(fState) ||
        scope == RetentionScope.longTermChallenge;
    final minSentenceStage = forceTyping
        ? SrsRules.typingRequiredMinStage
        : SrsRules.sentenceMinStage;
    final standardFormat = fState.isSrsStarted
        ? SrsRules.standardFormatForStage(
            fState.reviewStage < 0 ? 0 : fState.reviewStage,
          )
        : AnswerFormat.wordChoice;
    final targetFormat = (forceTyping || userPrefersTyping)
        ? AnswerFormat.typing
        : standardFormat;

    final trySentence = fState.isSrsStarted &&
        fState.reviewStage >= SrsRules.sentenceMinStage &&
        (targetFormat == AnswerFormat.sentenceChoice ||
            targetFormat == AnswerFormat.typing);

    if (trySentence) {
      final sentenceCandidates = <({
        Question q,
        String? patternTag,
        List<FormTargetOccurrence>? formOccurrences,
      })>[];

      // 1. 固定文章問題
      for (final q in content.questionsFor(anchor.itemId)) {
        if (q.questionType != QuestionType.sentence) continue;
        if (!LevelRules.isEligible(content, progress, q, playerLevel)) continue;
        if (!SentenceSelector.isSentenceEligibleForForms(
          q,
          content: content,
          progress: progress,
          minStage: minSentenceStage,
        )) {
          continue;
        }
        final occs = catalog.resolveQuestionForms(
          q,
          preferredAnchorFormId: anchor.formId,
        );
        if (!occs.any((o) => o.formId == anchor.formId)) continue;
        sentenceCandidates.add((
          q: q,
          patternTag: 'fixed_${q.sentenceLevel}',
          formOccurrences: occs,
        ));
      }

      // 2. ルールベース生成テンプレート文章
      final tier = _difficultyTierForStage(fState.reviewStage);
      final generated = SentenceTemplateGenerator.candidatesForForm(
        anchorFormId: anchor.formId,
        content: content,
        targetDifficulty: tier,
        isFormEligible: (fid) => SentenceSelector.isFormReadyForSentence(
          fid,
          progress,
          minStage: minSentenceStage,
        ),
      );
      for (final g in generated) {
        sentenceCandidates.add((
          q: g.question,
          patternTag: g.patternTag,
          formOccurrences: g.formOccurrences,
        ));
      }

      if (sentenceCandidates.isNotEmpty) {
        final picked = SentenceSelector.pickDiverseSentence(
          sentenceCandidates,
          reviewableFormIds: reviewableFormIds,
          catalog: catalog,
          progress: progress,
          lastQuestionId: lastQuestionId,
          lastPrimaryItemIds: lastPrimaryItemIds,
          content: content,
          random: random,
          prefer: progress.genderReviewPending.contains(anchor.itemId)
              ? (q) => _hasArticleBefore(q, anchor.itemId)
              : null,
        );
        final occs = picked.formOccurrences ??
            catalog.resolveQuestionForms(
              picked.q,
              preferredAnchorFormId: anchor.formId,
            );
        final evalFormIds = occs
            .map((o) => o.formId)
            .where((fid) =>
                !progress.isExcluded(WordFormEntry.parentItemIdOf(fid)))
            .toSet()
            .toList(growable: false);
        final evalItemIds = occs
            .map((o) => o.itemId)
            .where((id) => !progress.isExcluded(id))
            .toSet()
            .toList(growable: false);
        final dueItemIds = occs
            .where((o) => reviewableFormIds.contains(o.formId))
            .map((o) => o.itemId)
            .where((id) => !progress.isExcluded(id))
            .toSet();
        final primaryIds = _primaryItemIdsForSentence(
          anchorItemId: anchor.itemId,
          candidateItemIds: dueItemIds.isNotEmpty ? dueItemIds : evalItemIds,
          content: content,
          progress: progress,
        );
        return SessionEntry(
          question: picked.q,
          reason: reason,
          anchorItemId: anchor.itemId,
          anchorFormId: anchor.formId,
          evaluatedItemIds: List.unmodifiable(evalItemIds),
          primaryItemIds: primaryIds,
          evaluatedFormIds: List.unmodifiable(evalFormIds),
          forceTyping: forceTyping,
          answerFormat:
              forceTyping || userPrefersTyping
                  ? AnswerFormat.typing
                  : AnswerFormat.sentenceChoice,
          formKey: 'form_${anchor.formTag}',
          patternTag: picked.patternTag,
          formOccurrences: List.unmodifiable(occs),
        );
      }
    }

    // 単語・活用・変化問題（短期：単語選択 / 中期：文字選択 / 長期フォールバック：単語入力）
    final item = content.itemById(anchor.itemId);
    if (item == null) return null;

    final effectiveFallbackFormat = forceTyping || userPrefersTyping
        ? AnswerFormat.typing
        : (targetFormat == AnswerFormat.sentenceChoice
            ? AnswerFormat.letterChoice
            : targetFormat);

    final matchedQuestions = <({Question q, String formKey})>[];

    // 形態IDに一致する自動活用・変化問題を優先
    for (final fq in MorphologyEngine.retentionFormQuestionsFor(
      item,
      typingOnly: effectiveFallbackFormat == AnswerFormat.typing ||
          effectiveFallbackFormat == AnswerFormat.letterChoice,
    )) {
      final occs = catalog.resolveQuestionForms(
        fq.question,
        preferredAnchorFormId: anchor.formId,
      );
      if (occs.any((o) => o.formId == anchor.formId)) {
        matchedQuestions.add((q: fq.question, formKey: fq.formKey));
      }
    }

    // 原形・単数形・男性単数・基本形なら登録済み単語問題も候補に
    for (final w in content.wordQuestionsFor(anchor.itemId)) {
      if (!LevelRules.isEligible(content, progress, w, playerLevel)) continue;
      if (!SentenceSelector.isEligibleForRetention(
        w,
        content: content,
        progress: progress,
      )) {
        continue;
      }
      final occs = catalog.resolveQuestionForms(
        w,
        preferredAnchorFormId: anchor.formId,
      );
      if (occs.any((o) => o.formId == anchor.formId)) {
        matchedQuestions.add((q: w, formKey: 'word_${anchor.formTag}'));
      }
    }

    // それでも一致問題がなければ当該形態から安全な単体問題を生成（放置防止）
    if (matchedQuestions.isEmpty) {
      final displaySurface = catalog.displaySurfaceFor(anchor, content);
      final needsDefinite = MorphologyEngine.requiresDefiniteArticle(item);
      final String prompt;
      if (needsDefinite) {
        if (anchor.formTag == 'plural') {
          prompt = MorphologyEngine.formatDefiniteArticlePrompt(
            item,
            detailLabel: '複数',
          );
        } else if (anchor.formTag == 'singular' ||
            anchor.isInfinitive ||
            anchor.formTag == 'base') {
          prompt = MorphologyEngine.formatDefiniteArticlePrompt(item);
        } else {
          prompt = MorphologyEngine.formatDefiniteArticlePrompt(
            item,
            detailLabel: anchor.labelJa,
          );
        }
      } else {
        prompt = anchor.isInfinitive || anchor.formTag == 'base'
            ? item.quizMeaningJa
            : '${item.quizMeaningJa}（${anchor.labelJa}）';
      }
      final explanationSurface = displaySurface;
      final fallbackQ = Question(
        questionId: 'auto_form_${anchor.itemId}_${anchor.formTag}',
        promptJa: prompt,
        answerEs: '$displaySurface.',
        explanationJa:
            '$explanationSurface（${anchor.labelJa}）= ${item.meaningJa}（原形：${item.word}）',
        targetItemIds: List.unmodifiable([item.itemId]),
        targetWordForms: Map.unmodifiable({
          item.itemId: List<String>.unmodifiable([displaySurface]),
        }),
        sentenceLevel: item.difficultyLevel,
        questionType: QuestionType.word,
      );
      matchedQuestions.add((q: fallbackQ, formKey: 'auto_${anchor.formTag}'));
    }

    final picked = _pickWordOrFormQuestion(
      matchedQuestions,
      anchor: anchor.itemId,
      progress: progress,
      lastQuestionId: lastQuestionId,
      random: random,
      preferArticle: progress.genderReviewPending.contains(anchor.itemId),
    );
    final occ = FormTargetOccurrence(
      formId: anchor.formId,
      itemId: anchor.itemId,
      surface: anchor.surface,
    );
    return SessionEntry(
      question: picked.q,
      reason: reason,
      anchorItemId: anchor.itemId,
      anchorFormId: anchor.formId,
      evaluatedItemIds: List.unmodifiable([anchor.itemId]),
      primaryItemIds: List.unmodifiable([anchor.itemId]),
      evaluatedFormIds: List.unmodifiable([anchor.formId]),
      forceTyping: forceTyping,
      answerFormat: effectiveFallbackFormat,
      formKey: picked.formKey,
      patternTag: 'word_${anchor.formTag}',
      formOccurrences: List.unmodifiable([occ]),
    );
  }

  /// 文章問題における主要学習対象の親単語ID一覧を返す。
  /// 冠詞・決定詞・前置詞・接続詞など付随的に含まれやすい語は、
  /// それ自体が [anchorItemId] でない限り連続出題防止の対象に含めない。
  static List<String> _primaryItemIdsForSentence({
    required String anchorItemId,
    required Iterable<String> candidateItemIds,
    required ContentRepository content,
    required Progress progress,
  }) {
    final result = <String>[anchorItemId];
    for (final id in candidateItemIds) {
      if (id == anchorItemId || progress.isExcluded(id)) continue;
      final type = content.itemById(id)?.type;
      if (SentenceSelector.isIncidentalPosType(type)) continue;
      if (!result.contains(id)) {
        result.add(id);
      }
    }
    return List.unmodifiable(result);
  }

  static int _difficultyTierForStage(int stage) {
    if (stage >= 14) return 4; // 段階15
    if (stage >= 12) return 3; // 段階13〜14
    if (stage >= 10) return 2; // 段階11〜12
    return 1; // 段階9〜10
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
