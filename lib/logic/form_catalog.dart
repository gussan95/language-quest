import '../data/content_repository.dart';
import '../models/learning_item.dart';
import '../models/memory_state.dart';
import '../models/morphology.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import '../models/word_form.dart';
import 'answer_checker.dart';
import 'morphology_engine.dart';

/// 単語マスターから形態ID付きの形態一覧を安定的に構築し、
/// 問題内の対象形態の特定・親単語の集計状態算出を提供するカタログ。
///
/// - `vosotros` は含めない。
/// - `él / ella / usted` は `present_3sg`、`ellos / ellas / ustedes` は `present_3pl` に共通化。
/// - 不変化語（副詞・前置詞・接続詞・挨拶・熟語・不変化代名詞/疑問詞）は `::base` 1形態のみ。
/// - 配列順ではなく文法タグでIDを生成し、将来の時制追加にも対応する。
class FormCatalog {
  FormCatalog._(this._byItem, this._byFormId, this._itemCount);

  static final Expando<FormCatalog> _cache = Expando<FormCatalog>('FormCatalog');

  static FormCatalog of(ContentRepository content) {
    final existing = _cache[content];
    if (existing != null) return existing;
    final built = _build(content);
    _cache[content] = built;
    return built;
  }

  final Map<String, List<WordFormEntry>> _byItem;
  final Map<String, WordFormEntry> _byFormId;
  final int _itemCount;

  /// 管理している親単語数
  int get parentItemCount => _itemCount;

  /// 管理している総形態数
  int get totalFormCount => _byFormId.length;

  /// 全形態一覧
  Iterable<WordFormEntry> get allForms => _byFormId.values;

  /// 親単語 [itemId] に属する形態一覧
  List<WordFormEntry> formsFor(String itemId) => _byItem[itemId] ?? const [];

  /// 形態IDからエントリを取得
  WordFormEntry? formById(String formId) => _byFormId[formId];

  /// 単語表示・単語復習・文字選択式・詳細画面用の表層表記を返す。
  /// 既存の形態データ（[WordFormEntry.formId] / [WordFormEntry.surface]）は変更せず、
  /// 定冠詞が必要な名詞にのみ性・数・例外規則に基づいた定冠詞を付与する。
  String displaySurfaceFor(WordFormEntry form, ContentRepository content) {
    if (form.posType == 'noun') {
      final item = content.itemById(form.itemId);
      if (item != null && MorphologyEngine.requiresDefiniteArticle(item)) {
        final inf = MorphologyEngine.nounInflectionFor(item);
        if (inf != null) {
          final article = (inf.isAlwaysPlural || form.formTag == 'plural')
              ? inf.defArticlePl
              : inf.defArticleSg;
          return '$article ${form.surface}';
        }
      }
    }
    return form.surface;
  }

  /// 親単語の必須学習形態一覧
  List<WordFormEntry> requiredFormsFor(String itemId) {
    final list = _byItem[itemId] ?? const [];
    return list.where((f) => f.isRequired).toList(growable: false);
  }

  /// 品詞別の形態数集計（レポート・検証用）
  Map<String, int> formCountsByPos() {
    final counts = <String, int>{};
    for (final form in _byFormId.values) {
      counts[form.posType] = (counts[form.posType] ?? 0) + 1;
    }
    return counts;
  }

  /// 単語 [itemId] と表層形 [surface] から対応する形態を厳密に特定する。
  /// 同形異義などで複数候補に曖昧に一致する場合や未登録の場合は null を返す。
  WordFormEntry? matchForm(String itemId, String surface) {
    final entries = _byItem[itemId];
    if (entries == null || entries.isEmpty) return null;

    final normalized = _normStrict(surface);
    if (normalized.isEmpty) return null;

    // 1. 完全一致（アクセント記号を区別）
    final exactMatches =
        entries.where((e) => _normStrict(e.surface) == normalized).toList();
    if (exactMatches.length == 1) return exactMatches.first;
    if (exactMatches.length > 1) return null;

    // 2. 名詞などで冠詞がついている場合（例："la leche" → "leche"）
    final tokens = normalized.split(' ');
    if (tokens.length == 2 && NounInfo.isArticle(tokens.first)) {
      final bare = tokens[1];
      final bareMatches =
          entries.where((e) => _normStrict(e.surface) == bare).toList();
      if (bareMatches.length == 1) return bareMatches.first;
    }

    // 3. 1形態しか持たない不変化語は、表層がアクセントなし一致なら許容
    if (entries.length == 1) {
      final single = entries.first;
      if (_normLoose(single.surface) == _normLoose(normalized)) {
        return single;
      }
      return null;
    }

    // 4. 動詞などでアクセント省略表記のみが問題データにある場合は一意一致のみ許可
    final looseMatches = entries
        .where((e) => _normLoose(e.surface) == _normLoose(normalized))
        .toList();
    if (looseMatches.length == 1) {
      // ただしアクセントの有無で別の時制/語と衝突しやすい語（está/esta 等）を避けるため、
      // 同じ親単語内で一意な場合のみ許可する。
      return looseMatches.first;
    }

    return null;
  }

  /// 質問 [q] の回答に必要な形態出現リストを返す。
  /// 特定できない `itemId` がある場合は空ではなく、特定できた形態のみ返す。
  /// 網羅性チェックは [unresolvedItemIds] を併用する。
  List<FormTargetOccurrence> resolveQuestionForms(
    Question q, {
    String? preferredAnchorFormId,
  }) {
    final result = <FormTargetOccurrence>[];
    final answerTokens = AnswerChecker.tokenize(q.answerEs, foldAccents: false);

    for (final itemId in q.targetItemIds) {
      final entries = _byItem[itemId];
      if (entries == null || entries.isEmpty) continue;

      WordFormEntry? matched;
      String? matchedSurface;

      // アンカー形態が明示されていて対象単語が一致し、問題文にも該当すれば優先
      if (preferredAnchorFormId != null &&
          WordFormEntry.parentItemIdOf(preferredAnchorFormId) == itemId) {
        final anchorEntry = _byFormId[preferredAnchorFormId];
        if (anchorEntry != null) {
          final forms = q.targetWordForms[itemId] ?? const [];
          if (forms.isEmpty ||
              forms.any((f) =>
                  _normStrict(f) == _normStrict(anchorEntry.surface) ||
                  _normLoose(f) == _normLoose(anchorEntry.surface))) {
            matched = anchorEntry;
            matchedSurface = anchorEntry.surface;
          }
        }
      }

      if (matched == null) {
        final forms = q.targetWordForms[itemId] ?? const [];
        // 1. targetWordForms のうち正解文に実際に現れる形を優先
        for (final form in forms) {
          final fTokens = AnswerChecker.tokenize(form, foldAccents: false);
          if (fTokens.isNotEmpty && _containsSeq(answerTokens, fTokens)) {
            final m = matchForm(itemId, form);
            if (m != null) {
              matched = m;
              matchedSurface = form;
              break;
            }
          }
        }
        // 2. なければ targetWordForms の先頭からマッチを探す
        if (matched == null) {
          for (final form in forms) {
            final m = matchForm(itemId, form);
            if (m != null) {
              matched = m;
              matchedSurface = form;
              break;
            }
          }
        }
        // 3. 1形態だけの単語はそれを使用（ただし targetWordForms が空でないときは既に上で失敗）
        if (matched == null && entries.length == 1 && forms.isEmpty) {
          matched = entries.first;
          matchedSurface = entries.first.surface;
        }
      }

      if (matched != null) {
        final surface = matchedSurface ?? matched.surface;
        final sTokens = AnswerChecker.tokenize(surface, foldAccents: false);
        final idx = sTokens.isEmpty ? -1 : _indexOfSeq(answerTokens, sTokens);
        result.add(FormTargetOccurrence(
          formId: matched.formId,
          itemId: itemId,
          surface: surface,
          tokenIndex: idx >= 0 ? idx : null,
        ));
      }
    }
    return List.unmodifiable(result);
  }

  /// 質問 [q] の `targetItemIds` のうち、形態IDを一意に特定できなかった親単語ID。
  List<String> unresolvedItemIds(Question q) {
    final resolved = {for (final o in resolveQuestionForms(q)) o.itemId};
    return [
      for (final id in q.targetItemIds)
        if (!resolved.contains(id)) id,
    ];
  }

  /// 単語一覧などで表示するための「親単語の集約状態」。
  /// 独立した集約SRSは持たず、必須学習形態の状態からその都度算出する。
  ///
  /// 優先順位：
  /// 1. 必須形態に未学習がある → 未学習
  /// 2. 必須形態に初回復習待ちがある → 初回復習待ち
  /// 3. すべてSRS開始済み → 最低定着段階（同段階なら最も期限が早い形態）
  MemoryState summarizeItemState(String itemId, Progress progress) {
    final forms = requiredFormsFor(itemId);
    if (forms.isEmpty) {
      return progress.stateFor(itemId);
    }
    // まだ形態別状態が1つも存在しない（旧データ移行前）場合は親状態にフォールバック
    final hasAnyFormState =
        forms.any((f) => progress.formStates.containsKey(f.formId));
    if (!hasAnyFormState) {
      return progress.stateFor(itemId);
    }

    MemoryState? lowestStarted;
    var hasUnlearned = false;
    var hasReady = false;
    var totalCorrect = 0;
    var totalIncorrect = 0;
    DateTime? latestAnswered;

    for (final form in forms) {
      final s = progress.formStateFor(form.formId);
      totalCorrect += s.correctCount;
      totalIncorrect += s.incorrectCount;
      if (s.lastAnsweredAt != null &&
          (latestAnswered == null ||
              s.lastAnsweredAt!.isAfter(latestAnswered))) {
        latestAnswered = s.lastAnsweredAt;
      }
      if (!s.learned) {
        hasUnlearned = true;
      } else if (s.isReadyForFirstReview) {
        hasReady = true;
      } else if (s.isSrsStarted || s.inImmediateQueue) {
        if (lowestStarted == null || _compareLowest(s, lowestStarted) < 0) {
          lowestStarted = s;
        }
      }
    }

    if (hasUnlearned) {
      return MemoryState.initial(itemId);
    }
    if (hasReady) {
      return MemoryState.readyForReview(itemId).copyWith(
        correctCount: totalCorrect,
        incorrectCount: totalIncorrect,
        lastAnsweredAt: latestAnswered,
      );
    }
    if (lowestStarted != null) {
      return lowestStarted.withItemId(itemId).copyWith(
            correctCount: totalCorrect,
            incorrectCount: totalIncorrect,
            lastAnsweredAt: latestAnswered,
          );
    }
    return progress.stateFor(itemId);
  }

  /// 単語全体の学習状態（未学習 / 学習途中 / 初回復習待ち / SRS開始済み）
  WordLearningStatus summarizeLearningStatus(
    String itemId,
    Progress progress,
  ) {
    final forms = requiredFormsFor(itemId);
    if (forms.isEmpty ||
        !forms.any((f) => progress.formStates.containsKey(f.formId))) {
      return progress.learningStatusOf(itemId);
    }
    if (progress.activeLearnSession?.containsUnfinished(itemId) == true) {
      return WordLearningStatus.inProgress;
    }
    var hasUnlearned = false;
    var hasReady = false;
    var hasStarted = false;
    for (final form in forms) {
      final s = progress.formStateFor(form.formId);
      if (s.isSrsStarted || s.inImmediateQueue) {
        hasStarted = true;
      } else if (s.isReadyForFirstReview) {
        hasReady = true;
      } else {
        hasUnlearned = true;
      }
    }
    if (hasUnlearned && !hasStarted && !hasReady) {
      return WordLearningStatus.unlearned;
    }
    if (hasUnlearned) {
      return WordLearningStatus.inProgress;
    }
    if (hasReady) {
      return WordLearningStatus.readyForReview;
    }
    return WordLearningStatus.inSrs;
  }

  static int _compareLowest(MemoryState a, MemoryState b) {
    final stageCmp = a.reviewStage.compareTo(b.reviewStage);
    if (stageCmp != 0) return stageCmp;
    final na = a.nextReviewAt;
    final nb = b.nextReviewAt;
    if (na == null && nb == null) return 0;
    if (na == null) return -1;
    if (nb == null) return 1;
    return na.compareTo(nb);
  }

  static FormCatalog _build(ContentRepository content) {
    final byItem = <String, List<WordFormEntry>>{};
    final byFormId = <String, WordFormEntry>{};

    for (final item in content.items) {
      final entries = _buildEntriesForItem(item);
      byItem[item.itemId] = List.unmodifiable(entries);
      for (final e in entries) {
        byFormId[e.formId] = e;
      }
    }
    return FormCatalog._(
      Map.unmodifiable(byItem),
      Map.unmodifiable(byFormId),
      content.items.length,
    );
  }

  static List<WordFormEntry> _buildEntriesForItem(LearningItem item) {
    final id = item.itemId;
    final pos = item.type;

    if (pos == 'verb') {
      final paradigm = MorphologyEngine.verbParadigmFor(item);
      if (paradigm != null) {
        final entries = <WordFormEntry>[
          WordFormEntry(
            formId: WordFormEntry.makeId(id, 'infinitive'),
            itemId: id,
            formTag: 'infinitive',
            surface: paradigm.infinitive,
            labelJa: '原形',
            posType: pos,
            isInfinitive: true,
            tense: paradigm.tense,
          ),
        ];
        if (paradigm.kind == VerbConjugationKind.impersonal) {
          entries.add(WordFormEntry(
            formId: WordFormEntry.makeId(id, 'present_impersonal'),
            itemId: id,
            formTag: 'present_impersonal',
            surface: 'hay',
            labelJa: '非人称現在形（存在）',
            posType: pos,
            tense: paradigm.tense,
          ));
          return entries;
        }
        if (paradigm.kind == VerbConjugationKind.gustarType &&
            paradigm.specialForms.length >= 2) {
          entries.add(WordFormEntry(
            formId: WordFormEntry.makeId(id, 'present_3sg'),
            itemId: id,
            formTag: 'present_3sg',
            surface: paradigm.specialForms[0].formEs,
            labelJa: '三人称単数・現在形（対象が単数）',
            posType: pos,
            subject: VerbSubject.elEllaUsted,
            tense: paradigm.tense,
          ));
          entries.add(WordFormEntry(
            formId: WordFormEntry.makeId(id, 'present_3pl'),
            itemId: id,
            formTag: 'present_3pl',
            surface: paradigm.specialForms[1].formEs,
            labelJa: '三人称複数・現在形（対象が複数）',
            posType: pos,
            subject: VerbSubject.ellosUstedes,
            tense: paradigm.tense,
          ));
          return entries;
        }
        if (paradigm.rows.isNotEmpty) {
          for (final row in paradigm.rows) {
            final tag = _verbSubjectTag(row.subject);
            entries.add(WordFormEntry(
              formId: WordFormEntry.makeId(id, tag),
              itemId: id,
              formTag: tag,
              surface: row.form,
              labelJa: _verbSubjectLabelJa(row.subject),
              posType: pos,
              subject: row.subject,
              tense: paradigm.tense,
            ));
          }
          return entries;
        }
      }
      return [_baseEntry(item)];
    }

    if (pos == 'noun') {
      final noun = MorphologyEngine.nounInflectionFor(item);
      if (noun != null) {
        if (noun.isAlwaysPlural) {
          return [
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'plural'),
              itemId: id,
              formTag: 'plural',
              surface: noun.singular,
              labelJa: '複数形（常時複数）',
              posType: pos,
              extraNoteJa: noun.noteJa,
            ),
          ];
        }
        if (noun.isInvariablePlural) {
          return [
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'base'),
              itemId: id,
              formTag: 'base',
              surface: noun.singular,
              labelJa: '単複同形',
              posType: pos,
              extraNoteJa: noun.noteJa,
            ),
          ];
        }
        final entries = <WordFormEntry>[
          WordFormEntry(
            formId: WordFormEntry.makeId(id, 'singular'),
            itemId: id,
            formTag: 'singular',
            surface: noun.singular,
            labelJa: '単数形',
            posType: pos,
            extraNoteJa: noun.noteJa,
          ),
        ];
        if (noun.plural != null && noun.plural != noun.singular) {
          entries.add(WordFormEntry(
            formId: WordFormEntry.makeId(id, 'plural'),
            itemId: id,
            formTag: 'plural',
            surface: noun.plural!,
            labelJa: '複数形',
            posType: pos,
            extraNoteJa: noun.noteJa,
          ));
        }
        return entries;
      }
      return [_baseEntry(item)];
    }

    if (pos == 'adjective') {
      final adj = MorphologyEngine.adjectiveInflectionFor(item);
      if (adj != null) {
        if (!adj.isGenderInvariable && adj.femSg != null && adj.femPl != null) {
          return [
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'masc_sg'),
              itemId: id,
              formTag: 'masc_sg',
              surface: adj.mascSg,
              labelJa: '男性単数',
              posType: pos,
            ),
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'fem_sg'),
              itemId: id,
              formTag: 'fem_sg',
              surface: adj.femSg!,
              labelJa: '女性単数',
              posType: pos,
            ),
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'masc_pl'),
              itemId: id,
              formTag: 'masc_pl',
              surface: adj.mascPl,
              labelJa: '男性複数',
              posType: pos,
            ),
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'fem_pl'),
              itemId: id,
              formTag: 'fem_pl',
              surface: adj.femPl!,
              labelJa: '女性複数',
              posType: pos,
            ),
          ];
        }
        if (adj.mascPl != adj.mascSg) {
          return [
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'sg'),
              itemId: id,
              formTag: 'sg',
              surface: adj.mascSg,
              labelJa: '単数（男女共通）',
              posType: pos,
            ),
            WordFormEntry(
              formId: WordFormEntry.makeId(id, 'pl'),
              itemId: id,
              formTag: 'pl',
              surface: adj.mascPl,
              labelJa: '複数（男女共通）',
              posType: pos,
            ),
          ];
        }
      }
      return [_baseEntry(item)];
    }

    final simple = MorphologyEngine.simpleInflectionFor(item);
    if (simple != null && simple.entries.isNotEmpty) {
      final result = <WordFormEntry>[];
      final usedTags = <String>{};
      for (final e in simple.entries) {
        final tag = _specialFormTag(e.labelJa, e.formEs);
        if (!usedTags.add(tag)) continue;
        result.add(WordFormEntry(
          formId: WordFormEntry.makeId(id, tag),
          itemId: id,
          formTag: tag,
          surface: e.formEs,
          labelJa: e.labelJa,
          posType: pos,
          extraNoteJa: simple.noteJa,
        ));
      }
      if (result.isNotEmpty) return result;
    }

    return [_baseEntry(item)];
  }

  static WordFormEntry _baseEntry(LearningItem item) => WordFormEntry(
        formId: WordFormEntry.makeId(item.itemId, 'base'),
        itemId: item.itemId,
        formTag: 'base',
        surface: item.word.trim(),
        labelJa: '基本形',
        posType: item.type,
      );

  static String _verbSubjectTag(VerbSubject subject) {
    return switch (subject) {
      VerbSubject.yo => 'present_1sg',
      VerbSubject.tu => 'present_2sg',
      VerbSubject.elEllaUsted => 'present_3sg',
      VerbSubject.nosotros => 'present_1pl',
      VerbSubject.ellosUstedes => 'present_3pl',
    };
  }

  static String _verbSubjectLabelJa(VerbSubject subject) {
    return switch (subject) {
      VerbSubject.yo => '一人称単数・現在形（yo）',
      VerbSubject.tu => '二人称単数・現在形（tú）',
      VerbSubject.elEllaUsted => '三人称単数・現在形（él/ella/ud.）',
      VerbSubject.nosotros => '一人称複数・現在形（nosotros）',
      VerbSubject.ellosUstedes => '三人称複数・現在形（ellos/uds.）',
    };
  }

  static String _specialFormTag(String labelJa, String formEs) {
    if (labelJa.contains('中性')) return 'neuter';
    if (labelJa.contains('女性のみ')) return 'fem';
    if (labelJa.contains('男性・男女混合')) return 'masc';
    if (labelJa.contains('男性単数')) return 'masc_sg';
    if (labelJa.contains('女性単数')) return 'fem_sg';
    if (labelJa.contains('男性複数')) return 'masc_pl';
    if (labelJa.contains('女性複数')) return 'fem_pl';
    if (labelJa.contains('単数')) return 'sg';
    if (labelJa.contains('複数')) return 'pl';
    return _normLoose(formEs).replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  }

  static String _normStrict(String s) {
    final tokens = AnswerChecker.tokenize(s, foldAccents: false);
    return tokens.join(' ');
  }

  static String _normLoose(String s) {
    final tokens = AnswerChecker.tokenize(s, foldAccents: true);
    return tokens.join(' ').replaceAll('ñ', 'n');
  }

  static bool _containsSeq(List<String> haystack, List<String> needle) =>
      _indexOfSeq(haystack, needle) >= 0;

  static int _indexOfSeq(List<String> haystack, List<String> needle) {
    if (needle.isEmpty || needle.length > haystack.length) return -1;
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      var ok = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    return -1;
  }
}
