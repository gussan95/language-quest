import 'answer_checker.dart';
import '../models/memory_state.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import 'progress_service.dart';
import 'review_level.dart';
import 'session_builder.dart';
import 'srs_rules.dart';

enum ConfirmStatus {
  /// 採点結果を保存した
  saved,

  /// 採点したが保存に失敗した
  saveFailed,

  /// 解答確認前・処理中・終了後などのため無視した
  ignored,

  /// 他の操作やデータ復元により状態が古くなっていたため保存せず再取得した
  stale,
}

class SessionResult {
  const SessionResult({
    required this.correctCount,
    required this.incorrectCount,
    required this.wordCorrectCount,
    required this.wordIncorrectCount,
    this.levelChanges = const [],
  });

  /// 問題単位の正解数・不正解数
  final int correctCount;
  final int incorrectCount;

  /// 単語単位（記憶状態を更新した単語）の正解数・不正解数
  final int wordCorrectCount;
  final int wordIncorrectCount;

  /// 記録した単語ごとの定着段階の変化
  final List<LevelChange> levelChanges;

  int get answeredCount => correctCount + incorrectCount;

  /// 正答率（%、四捨五入）。回答0問なら0。
  int get accuracyPercent {
    if (answeredCount == 0) {
      return 0;
    }
    return (correctCount * 100 / answeredCount).round();
  }
}

typedef DynamicEntryProvider = SessionEntry? Function(
  DateTime now,
  String? lastQuestionId,
);

typedef DynamicEntryWithContextProvider = SessionEntry? Function(
  DateTime now,
  SessionEntry? lastEntry,
);

/// 1回の定着・学習セッションの進行を管理する。
///
/// 固定リスト版（[StudySession]）に加え、定着モード用の動的版（[StudySession.dynamic]）では
/// 次の問題を選ぶタイミングで毎回現在時刻を基準に出題対象を再判定し、
/// セッション中に新たに復習期限に到達した単語も漏らさず出題する。
class StudySession {
  StudySession({
    required List<SessionEntry> entries,
    required ProgressService progressService,
    this.nouns = const {},
  })  : entries = List.unmodifiable(entries),
        _progressService = progressService,
        _nextEntryProvider = null,
        _nextEntryWithContextProvider = null,
        _entryRevision = progressService.revision;

  /// 定着モード用の動的セッション：毎回プロバイダーで次の 1 問を決定する。
  StudySession.dynamic({
    DynamicEntryProvider? nextEntryProvider,
    DynamicEntryWithContextProvider? nextEntryWithContextProvider,
    required ProgressService progressService,
    this.nouns = const {},
  })  : assert(
          nextEntryProvider != null || nextEntryWithContextProvider != null,
          'nextEntryProvider または nextEntryWithContextProvider のいずれかが必要です',
        ),
        entries = const [],
        _progressService = progressService,
        _nextEntryProvider = nextEntryProvider,
        _nextEntryWithContextProvider = nextEntryWithContextProvider,
        _entryRevision = progressService.revision {
    _currentDynamicEntry = _fetchNextDynamicEntry();
  }

  /// 名詞の性と冠詞（冠詞の誤りの判定に使う）
  final Map<String, NounInfo> nouns;

  final List<SessionEntry> entries;
  final ProgressService _progressService;
  final DynamicEntryProvider? _nextEntryProvider;
  final DynamicEntryWithContextProvider? _nextEntryWithContextProvider;

  SessionEntry? _currentDynamicEntry;
  SessionEntry? _lastDynamicEntry;
  String? _lastDynamicQuestionId;
  int _entryRevision;
  int _index = 0;
  AnswerCheckResult? _check;
  Map<String, bool> _judgments = {};
  Map<String, bool> _formJudgments = {};
  bool _sentenceAccepted = false;

  /// 「覚えてる」を押した単語と、押す前の判定（取り消したときに戻す）
  final Map<String, bool> _known = {};

  /// 「出題しない」を押した単語（確定すると今後は出題しない）
  final Set<String> _excluded = {};
  bool _busy = false;
  int _correctCount = 0;
  int _incorrectCount = 0;
  int _wordCorrect = 0;
  int _wordIncorrect = 0;
  final List<LevelChange> _levelChanges = [];

  bool get isDynamic =>
      _nextEntryProvider != null || _nextEntryWithContextProvider != null;

  SessionEntry? get lastDynamicEntry => _lastDynamicEntry;

  SessionEntry? _fetchNextDynamicEntry() {
    final now = _progressService.now();
    if (_nextEntryWithContextProvider != null) {
      return _nextEntryWithContextProvider(now, _lastDynamicEntry);
    }
    return _nextEntryProvider!(now, _lastDynamicQuestionId);
  }

  bool get isStale => _entryRevision != _progressService.revision;

  int get currentIndex => _index;

  /// 固定セッションでは総問題数、動的セッションでは現在までに完了した問題＋1（終了時は総回答数）
  int get totalCount => isDynamic
      ? (_correctCount + _incorrectCount + (isFinished ? 0 : 1))
      : entries.length;

  int get answeredCount => _correctCount + _incorrectCount;

  Progress get progress => _progressService.progress;

  ProgressService get progressService => _progressService;

  bool get isFinished =>
      isDynamic ? _currentDynamicEntry == null : _index >= entries.length;

  /// 解答を確認済み（正解文を表示してよい）か
  bool get isChecked => _check != null;

  bool get isBusy => _busy;

  SessionEntry get current =>
      isDynamic ? _currentDynamicEntry! : entries[_index];

  AnswerCheckResult? get checkResult => _check;

  /// 現在の単語ごとの判定（ユーザーの修正を反映したもの）
  Map<String, bool> get judgments => Map.unmodifiable(_judgments);

  /// 現在の形態ごとの判定（形態別SRS用）
  Map<String, bool> get formJudgments => Map.unmodifiable(_formJudgments);

  /// 「覚えてる」を押した単語か
  bool isKnown(String itemId) => _known.containsKey(itemId);

  /// この問題で「出題しない」を押した単語か
  bool isExcluded(String itemId) => _excluded.contains(itemId);

  /// すでに「出題しない」に入っている単語か（例文に含まれても記録しない）
  bool isAlreadyExcluded(String itemId) =>
      _progressService.progress.isExcluded(itemId);

  /// 文全体を正解として扱うか（正解文・別解と一致した場合は常にtrue）
  bool get sentenceAccepted => _sentenceAccepted;

  /// この問題を（文全体として）正解として扱うか
  bool get questionCorrect =>
      _judgments.values.every((v) => v) && _sentenceAccepted;

  SessionResult get result => SessionResult(
        correctCount: _correctCount,
        incorrectCount: _incorrectCount,
        wordCorrectCount: _wordCorrect,
        wordIncorrectCount: _wordIncorrect,
        levelChanges: List.unmodifiable(_levelChanges),
      );

  /// 単語の現在の記憶状態
  MemoryState stateFor(String itemId) => _progressService.stateFor(itemId);

  /// 外部で学習データが変更されていた場合、未確定の現在問題を破棄して最新状態から再取得する。
  /// 再取得が発生した場合は true を返す。
  bool refreshCurrentIfStale() {
    if (_busy || !isStale) {
      return false;
    }
    _resetPendingState();
    _entryRevision = _progressService.revision;
    if (isDynamic) {
      _currentDynamicEntry = _fetchNextDynamicEntry();
    }
    return true;
  }

  void _resetPendingState() {
    _check = null;
    _judgments = {};
    _formJudgments = {};
    _known.clear();
    _excluded.clear();
    _sentenceAccepted = false;
  }

  /// 現在の判定で確定した場合の、単語の定着段階の変化（解答確認後のみ）
  LevelChange? previewChange(
    String itemId, {
    bool answeredByChoice = false,
  }) {
    final correct = _judgments[itemId];
    if (!isChecked || correct == null) {
      return null;
    }
    final before = _progressService.stateFor(itemId);
    final now = _progressService.now();
    final answered = SrsRules.applyAnswer(
      before,
      correct: correct,
      answeredAt: now,
      answeredByChoice: answeredByChoice,
    );
    final known = isKnown(itemId);
    return LevelChange(
      itemId: itemId,
      before: before,
      after: known ? SrsRules.markKnown(answered, now) : answered,
      correct: correct,
      known: known,
      excluded: isExcluded(itemId),
      answeredByChoice: answeredByChoice,
    );
  }

  /// 入力を判定する。確認済み・終了後は無視する。
  AnswerCheckResult? check(
    String input, {
    bool allowSpecialCharOmission = true,
  }) {
    if (isFinished || isChecked || _busy) {
      return null;
    }
    final result = AnswerChecker.check(
      current.question,
      input,
      nouns: nouns,
      allowSpecialCharOmission: allowSpecialCharOmission,
    );
    return checkWithResult(
      result,
      allowSpecialCharOmission: allowSpecialCharOmission,
    );
  }

  /// 外部（選択式など）で採点済みの [AnswerCheckResult] をセッションに反映する。
  AnswerCheckResult? checkWithResult(
    AnswerCheckResult result, {
    bool allowSpecialCharOmission = true,
  }) {
    if (isFinished || isChecked || _busy) {
      return null;
    }
    _check = result;
    _judgments = Map.of(result.itemResults);
    _formJudgments = _computeFormJudgments(
      current,
      result,
      allowSpecialCharOmission: allowSpecialCharOmission,
    );
    _sentenceAccepted = result.exactMatch;
    return result;
  }

  Map<String, bool> _computeFormJudgments(
    SessionEntry entry,
    AnswerCheckResult result, {
    required bool allowSpecialCharOmission,
  }) {
    final occs = entry.formOccurrences;
    if (occs == null || occs.isEmpty) {
      return const {};
    }
    if (result.exactMatch) {
      return {for (final o in occs) o.formId: true};
    }
    final inputTokens = AnswerChecker.tokenize(
      result.input,
      foldAccents: false,
    );
    final out = <String, bool>{};
    for (final occ in occs) {
      final surfaceTokens =
          AnswerChecker.tokenize(occ.surface, foldAccents: false);
      final matched = result.genderErrors.containsKey(occ.itemId)
          ? false
          : _containsFormToken(
              inputTokens,
              surfaceTokens,
              allowOmission: allowSpecialCharOmission,
            );
      // 同一形態が1問に複数回ある場合は不正解を優先
      final prev = out[occ.formId];
      out[occ.formId] = prev == null ? matched : (prev && matched);
    }
    return out;
  }

  static bool _containsFormToken(
    List<String> haystack,
    List<String> needle, {
    required bool allowOmission,
  }) {
    if (needle.isEmpty || needle.length > haystack.length) return false;
    final looseNeedle = allowOmission
        ? needle.map(_foldSpecial).toList(growable: false)
        : needle;
    final looseHaystack = allowOmission
        ? haystack.map(_foldSpecial).toList(growable: false)
        : haystack;
    for (var i = 0; i <= looseHaystack.length - looseNeedle.length; i++) {
      var ok = true;
      for (var j = 0; j < looseNeedle.length; j++) {
        if (looseHaystack[i + j] != looseNeedle[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }

  static String _foldSpecial(String s) {
    const map = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    final buf = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  /// 単語の判定を切り替える（自動判定が誤っている場合の修正）。
  void toggleItem(String itemId) {
    if (!isChecked || _busy || !_judgments.containsKey(itemId)) {
      return;
    }
    _judgments[itemId] = !_judgments[itemId]!;
    if (_judgments[itemId] == false) {
      _known.remove(itemId);
    }
  }

  /// 「覚えてる」の切り替え（解答確認後）。確定すると最大段階（段階15・90日間隔）になる。
  void toggleKnown(String itemId) {
    if (!isChecked || _busy || !_judgments.containsKey(itemId)) {
      return;
    }
    if (!current.evaluatedItemIds.contains(itemId)) {
      return;
    }
    final previous = _known.remove(itemId);
    if (previous != null) {
      _judgments[itemId] = previous;
    } else {
      _excluded.remove(itemId);
      _known[itemId] = _judgments[itemId]!;
      _judgments[itemId] = true;
    }
  }

  /// 「出題しない」の切り替え（解答確認後）。
  void toggleExcluded(String itemId) {
    if (!isChecked || _busy || !_judgments.containsKey(itemId)) {
      return;
    }
    if (!current.evaluatedItemIds.contains(itemId)) {
      return;
    }
    if (!_excluded.remove(itemId)) {
      final previous = _known.remove(itemId);
      if (previous != null) {
        _judgments[itemId] = previous;
      }
      _excluded.add(itemId);
    }
  }

  /// 文全体が正解例と異なる場合に、正しい別解として扱うかを設定する。
  void setSentenceAccepted(bool value) {
    if (!isChecked || _busy || _check!.exactMatch) {
      return;
    }
    _sentenceAccepted = value;
  }

  /// 判定を確定して保存し、次の問題へ進む。
  /// [answeredByChoice] が true の場合、段階9以上の長期定着単語は正解しても昇格しない。
  Future<ConfirmStatus> confirm({bool answeredByChoice = false}) async {
    if (isFinished || !isChecked || _busy) {
      return ConfirmStatus.ignored;
    }
    _busy = true;
    try {
      // 他経路での回答やバックアップ復元によってデータが既に進んでいた場合は二重更新を防ぐ
      if (_entryRevision != _progressService.revision) {
        _resetPendingState();
        _entryRevision = _progressService.revision;
        if (isDynamic) {
          _currentDynamicEntry = _fetchNextDynamicEntry();
        }
        return ConfirmStatus.stale;
      }
      final entry = current;
      final correct = questionCorrect;
      final judgments = Map<String, bool>.of(_judgments);
      // ユーザーの「正解/不正解」手動修正を形態別判定にも反映する
      final formJudgments = Map<String, bool>.of(_formJudgments);
      final occs = entry.formOccurrences;
      if (occs != null && occs.isNotEmpty) {
        for (final o in occs) {
          final itemManual = judgments[o.itemId];
          if (itemManual != null &&
              _check!.itemResults[o.itemId] != itemManual) {
            formJudgments[o.formId] = itemManual;
          }
        }
      }
      final before = {
        for (final id in entry.evaluatedItemIds)
          id: _progressService.stateFor(id),
      };
      final saved = await _progressService.recordAnswer(
        entry,
        itemJudgments: judgments,
        formJudgments: formJudgments.isEmpty ? null : formJudgments,
        evaluatedFormIds:
            entry.evaluatedFormIds.isEmpty ? null : entry.evaluatedFormIds,
        patternTag: entry.patternTag,
        questionCorrect: correct,
        genderErrorItemIds: _check!.genderErrors.keys.toSet(),
        knownItemIds: _known.keys.toSet(),
        excludeItemIds: Set.of(_excluded),
        answeredByChoice: answeredByChoice,
        formKey: entry.formKey,
      );
      if (!saved) {
        return ConfirmStatus.saveFailed;
      }
      _entryRevision = _progressService.revision;
      if (correct) {
        _correctCount++;
      } else {
        _incorrectCount++;
      }
      for (final itemId in entry.evaluatedItemIds) {
        final itemCorrect = judgments[itemId];
        if (itemCorrect == null) {
          continue;
        }
        if (itemCorrect) {
          _wordCorrect++;
        } else {
          _wordIncorrect++;
        }
        _levelChanges.add(LevelChange(
          itemId: itemId,
          before: before[itemId]!,
          after: _progressService.stateFor(itemId),
          correct: itemCorrect,
          known: itemCorrect && _known.containsKey(itemId),
          excluded: _excluded.contains(itemId),
          answeredByChoice: answeredByChoice,
        ));
      }
      _index++;
      _resetPendingState();

      if (isDynamic) {
        _lastDynamicEntry = entry;
        _lastDynamicQuestionId = entry.question.questionId;
        // 完了判定・次問決定の前に現在時刻を再取得し、セッション中に期限到達した単語も拾う
        _currentDynamicEntry = _fetchNextDynamicEntry();
      }
      return ConfirmStatus.saved;
    } finally {
      _busy = false;
    }
  }
}
