import 'dart:math';

import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../models/choice_question.dart';
import '../models/learning_item.dart';
import '../models/morphology.dart';
import '../models/noun_gender.dart';
import '../models/progress.dart';
import '../models/question.dart';
import 'answer_checker.dart';
import 'distractor_generator.dart';
import 'morphology_engine.dart';

class _RawToken {
  const _RawToken(this.text, this.start, this.end);

  final String text;
  final int start;
  final int end;

  String get lower => AnswerChecker.normalizeUnicode(text).toLowerCase();
}

class _Span {
  _Span({
    required this.startToken,
    required this.endToken,
    required this.text,
    required this.itemIds,
    required this.kind,
  });

  final int startToken;
  final int endToken;
  final String text;
  final List<String> itemIds;
  final ChoiceSlotKind kind;
}

/// 選択式問題における直近の正解ボタン位置（スロット添字ごと）を記録し、
/// 再出題ややり直し時に連続して同じ位置に正解が配置されるのを防ぐ。
class ChoicePositionHistory {
  final Map<String, Map<int, int>> _lastCorrectIndexByKey = {};

  static String _key(String questionId, ChoiceDirection direction) =>
      '$questionId|${direction.name}';

  /// 指定の問題・方向・スロットにおける直近の正解位置（なければ null）を返す。
  int? lastCorrectIndex(
    String questionId,
    ChoiceDirection direction,
    int slotIndex,
  ) {
    return _lastCorrectIndexByKey[_key(questionId, direction)]?[slotIndex];
  }

  /// 出題された [ChoiceQuestion] の各選択スロットの正解位置を記録する。
  void record(ChoiceQuestion choiceQuestion) {
    final k =
        _key(choiceQuestion.question.questionId, choiceQuestion.direction);
    final slotMap = _lastCorrectIndexByKey.putIfAbsent(k, () => {});
    for (final slot in choiceQuestion.slots) {
      if (slot.isFixed || slot.options.length < 2) {
        continue;
      }
      final idx = slot.options.indexOf(slot.correctOption);
      if (idx >= 0) {
        slotMap[slot.index] = idx;
      }
    }
  }

  /// 記録済み位置履歴をすべて消去する。
  void clear() {
    _lastCorrectIndexByKey.clear();
  }

  /// [options] をシャッフルし、可能なら [avoidCorrectIndex] と異なる位置に正解を配置する。
  static List<String> shuffleOptionsAvoidingIndex({
    required List<String> options,
    required bool Function(String option) isCorrect,
    required Random random,
    int? avoidCorrectIndex,
  }) {
    final shuffled = List<String>.of(options)..shuffle(random);
    final adjusted = repositionAwayFrom(
      shuffled: shuffled,
      isCorrect: isCorrect,
      random: random,
      avoidCorrectIndex: avoidCorrectIndex,
    );
    return List<String>.unmodifiable(adjusted);
  }

  /// すでにシャッフル済みの [shuffled] について、正解が [avoidCorrectIndex] と一致した場合のみ
  /// 他の位置（一様ランダム）と入れ替えて返す。
  static List<String> repositionAwayFrom({
    required List<String> shuffled,
    required bool Function(String option) isCorrect,
    required Random random,
    int? avoidCorrectIndex,
  }) {
    if (avoidCorrectIndex == null ||
        shuffled.length < 2 ||
        avoidCorrectIndex < 0 ||
        avoidCorrectIndex >= shuffled.length) {
      return shuffled;
    }
    final correctIdx = shuffled.indexWhere(isCorrect);
    if (correctIdx < 0 || correctIdx != avoidCorrectIndex) {
      return shuffled;
    }
    final copy = List<String>.of(shuffled);
    final pick = random.nextInt(copy.length - 1);
    final swapIdx = pick >= avoidCorrectIndex ? pick + 1 : pick;
    final tmp = copy[correctIdx];
    copy[correctIdx] = copy[swapIdx];
    copy[swapIdx] = tmp;
    return copy;
  }
}

/// 既存の [Question] から選択式問題（[ChoiceQuestion]）を動的に組み立てる。
class ChoiceQuestionBuilder {
  ChoiceQuestionBuilder._();

  static final RegExp _wordPattern = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// 日本語からスペイン語を組み立てるときに固定表示とする固有名詞。
  static const Set<String> properNounTokens = {
    'maría',
    'carlos',
    'ryota',
    'pochi',
    'tokio',
    'españa',
    'colombia',
    'japón',
    'méxico',
    'argentina',
    'perú',
    'chile',
    'madrid',
    'lima',
    'bogotá',
    'ana',
    'luis',
    'pedro',
    'elena',
    'sofía',
    'juan',
    'mateo',
    'lucía',
    'carmen',
    'diego',
  };

  static ChoiceQuestion build({
    required Question question,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    ChoiceDirection direction = ChoiceDirection.jaToEs,
    ChoicePositionHistory? positionHistory,
  }) {
    final built = _buildInternal(
      question: question,
      content: content,
      progress: progress,
      random: random,
      direction: direction,
    );
    if (positionHistory == null) {
      return built;
    }
    final adjusted = _avoidPreviousCorrectPositions(
      built,
      positionHistory: positionHistory,
      random: random,
    );
    positionHistory.record(adjusted);
    return adjusted;
  }

  static ChoiceQuestion _avoidPreviousCorrectPositions(
    ChoiceQuestion built, {
    required ChoicePositionHistory positionHistory,
    required Random random,
  }) {
    var changed = false;
    final updatedSlots = <ChoiceSlot>[];
    for (final slot in built.slots) {
      if (slot.isFixed || slot.options.length < 2) {
        updatedSlots.add(slot);
        continue;
      }
      final prevIdx = positionHistory.lastCorrectIndex(
        built.question.questionId,
        built.direction,
        slot.index,
      );
      final adjustedOptions = ChoicePositionHistory.repositionAwayFrom(
        shuffled: slot.options,
        isCorrect: (o) => o == slot.correctOption,
        random: random,
        avoidCorrectIndex: prevIdx,
      );
      if (!identical(adjustedOptions, slot.options)) {
        changed = true;
        updatedSlots.add(slot.copyWith(options: adjustedOptions));
      } else {
        updatedSlots.add(slot);
      }
    }
    if (!changed) {
      return built;
    }
    return ChoiceQuestion(
      question: built.question,
      direction: built.direction,
      slots: List<ChoiceSlot>.unmodifiable(updatedSlots),
    );
  }

  static ChoiceQuestion _buildInternal({
    required Question question,
    required ContentRepository content,
    required Progress progress,
    required Random random,
    required ChoiceDirection direction,
  }) {
    if ((WordQuestionGenerator.isConjugationId(question.questionId) ||
            WordQuestionGenerator.isInflectionId(question.questionId)) &&
        question.targetItemIds.length == 1) {
      final built = _buildGeneratedFormQuestion(
        question: question,
        content: content,
        progress: progress,
        random: random,
      );
      if (built != null) {
        return built;
      }
    }

    if (direction == ChoiceDirection.esToJa) {
      return _buildEsToJaWordQuestion(
        question: question,
        content: content,
        progress: progress,
        random: random,
      );
    }

    // 名詞の単体単語問題（自動生成・登録済み問わず）および冠詞誤り復習待ちの名詞は定冠詞付きに統一
    if (question.questionType == QuestionType.word &&
        question.targetItemIds.length == 1 &&
        !WordQuestionGenerator.isConjugationId(question.questionId) &&
        !WordQuestionGenerator.isInflectionId(question.questionId)) {
      final itemId = question.targetItemIds.first;
      final item = content.itemById(itemId);
      final noun = item?.noun;
      if (item != null &&
          noun != null &&
          MorphologyEngine.requiresDefiniteArticle(item)) {
        if (progress.genderReviewPending.contains(itemId)) {
          return _buildArticleNounWordQuestion(
            question: question,
            item: item,
            noun: noun,
            content: content,
            progress: progress,
            random: random,
          );
        }
        return _buildSingleJaToEsWordQuestion(
          question: question,
          item: item,
          content: content,
          progress: progress,
          random: random,
        );
      }
      if (WordQuestionGenerator.isGeneratedId(question.questionId) &&
          item != null &&
          !item.word.contains(' ')) {
        return _buildSingleJaToEsWordQuestion(
          question: question,
          item: item,
          content: content,
          progress: progress,
          random: random,
        );
      }
    }

    return _buildSlotQuestion(
      question: question,
      content: content,
      progress: progress,
      random: random,
    );
  }

  static ChoiceQuestion? _buildGeneratedFormQuestion({
    required Question question,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final item = content.itemById(question.targetItemIds.first);
    if (item == null) {
      return null;
    }
    final forms = MorphologyEngine.retentionFormQuestionsFor(item);
    GeneratedFormQuestion? gf;
    for (final candidate in forms) {
      if (candidate.question.questionId == question.questionId) {
        gf = candidate;
        break;
      }
    }
    if (gf == null) {
      return null;
    }

    if (gf.formKey == 'noun_def_sg' || gf.formKey == 'noun_def_pl') {
      final nounInf = MorphologyEngine.nounInflectionFor(item);
      if (nounInf == null) {
        return null;
      }
      final isPl = gf.formKey == 'noun_def_pl';
      final correctArt = isPl ? nounInf.defArticlePl : nounInf.defArticleSg;
      final correctWord = isPl ? nounInf.plural! : nounInf.singular;
      final articleOptions = ['el', 'la', 'los', 'las']..shuffle(random);
      final wordDistractors = <String>[];
      if (isPl) {
        final plPool = content.items
            .where((c) =>
                c.itemId != item.itemId &&
                !progress.isExcluded(c.itemId) &&
                c.difficultyLevel <= progress.unlockedLevel &&
                c.type == 'noun')
            .toList()
          ..shuffle(random);
        plPool.sort((a, b) => progress
            .stateFor(a.itemId)
            .reviewStage
            .compareTo(progress.stateFor(b.itemId).reviewStage));
        for (final cand in plPool) {
          final pl = MorphologyEngine.nounInflectionFor(cand)?.plural;
          if (pl != null &&
              pl.toLowerCase() != correctWord.toLowerCase() &&
              !wordDistractors.contains(pl)) {
            wordDistractors.add(pl);
            if (wordDistractors.length >= 3) break;
          }
        }
      } else {
        final opts = DistractorGenerator.generateWordOptions(
          target: item,
          correctText: correctWord,
          esToJa: false,
          content: content,
          progress: progress,
          random: random,
        );
        for (final o in opts) {
          if (o.toLowerCase() != correctWord.toLowerCase() &&
              !wordDistractors.contains(o)) {
            wordDistractors.add(o);
          }
        }
      }
      final nounOptions = [correctWord, ...wordDistractors.take(3)]
        ..shuffle(random);
      return ChoiceQuestion(
        question: question,
        direction: ChoiceDirection.jaToEs,
        slots: List.unmodifiable([
          ChoiceSlot(
            index: 0,
            leadingText: '',
            trailingText: '',
            correctOption: correctArt,
            options: List.unmodifiable(articleOptions),
            itemIds: List.unmodifiable([item.itemId]),
            kind: ChoiceSlotKind.article,
          ),
          ChoiceSlot(
            index: 1,
            leadingText: ' ',
            trailingText: '.',
            correctOption: correctWord,
            options: List.unmodifiable(nounOptions),
            itemIds: List.unmodifiable([item.itemId]),
            kind: ChoiceSlotKind.target,
          ),
        ]),
      );
    }

    final correctOptionText =
        gf.isReverseEsToJa ? question.promptJa : question.answerEs;
    final options = DistractorGenerator.generateFormOptions(
      target: item,
      correctText: correctOptionText,
      preferredSameWordForms: gf.customDistractors ?? const [],
      content: content,
      progress: progress,
      random: random,
      reverseEsToJa: gf.isReverseEsToJa,
    );
    return ChoiceQuestion(
      question: question,
      direction:
          gf.isReverseEsToJa ? ChoiceDirection.esToJa : ChoiceDirection.jaToEs,
      slots: List.unmodifiable([
        ChoiceSlot(
          index: 0,
          leadingText: '',
          trailingText: '',
          correctOption: correctOptionText,
          options: options,
          itemIds: List.unmodifiable([item.itemId]),
          kind: ChoiceSlotKind.target,
        ),
      ]),
    );
  }

  static ChoiceQuestion _buildEsToJaWordQuestion({
    required Question question,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final targetId = question.targetItemIds.first;
    final item = content.itemById(targetId)!;
    final options = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: item.quizMeaningJa,
      esToJa: true,
      content: content,
      progress: progress,
      random: random,
    );
    return ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.esToJa,
      slots: List.unmodifiable([
        ChoiceSlot(
          index: 0,
          leadingText: '',
          trailingText: '',
          correctOption: item.quizMeaningJa,
          options: options,
          itemIds: List.unmodifiable([targetId]),
          kind: ChoiceSlotKind.target,
        ),
      ]),
    );
  }

  static ChoiceQuestion _buildSingleJaToEsWordQuestion({
    required Question question,
    required LearningItem item,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final answer = question.answerEs;
    final trailingDot = answer.endsWith('.') ? '.' : '';
    final needsDefinite = MorphologyEngine.requiresDefiniteArticle(item);
    final correctWord = needsDefinite
        ? MorphologyEngine.definiteNounDisplay(item)
        : item.word.trim();
    final capWord = _matchCase(
      answer.replaceAll(RegExp(r'[^a-zA-ZáéíóúüñÁÉÍÓÚÜÑ\s].*'), ''),
      correctWord,
    );
    final options = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: capWord,
      esToJa: false,
      content: content,
      progress: progress,
      random: random,
      includeDefiniteArticleForNouns: needsDefinite,
    );
    return ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.jaToEs,
      slots: List.unmodifiable([
        ChoiceSlot(
          index: 0,
          leadingText: '',
          trailingText: trailingDot,
          correctOption: capWord,
          options: options,
          itemIds: List.unmodifiable([item.itemId]),
          kind: ChoiceSlotKind.target,
        ),
      ]),
    );
  }

  static ChoiceQuestion _buildArticleNounWordQuestion({
    required Question question,
    required LearningItem item,
    required NounInfo noun,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final capArticle = _capitalize(noun.article);
    final word = item.word.trim();
    final articleOptions = ['El', 'La', 'Los', 'Las']..shuffle(random);
    final nounOptions = DistractorGenerator.generateWordOptions(
      target: item,
      correctText: word,
      esToJa: false,
      content: content,
      progress: progress,
      random: random,
    );
    return ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.jaToEs,
      slots: List.unmodifiable([
        ChoiceSlot(
          index: 0,
          leadingText: '',
          trailingText: '',
          correctOption: capArticle,
          options: List.unmodifiable(articleOptions),
          itemIds: const [],
          kind: ChoiceSlotKind.article,
        ),
        ChoiceSlot(
          index: 1,
          leadingText: ' ',
          trailingText: '.',
          correctOption: word,
          options: nounOptions,
          itemIds: List.unmodifiable([item.itemId]),
          kind: ChoiceSlotKind.target,
        ),
      ]),
    );
  }

  static ChoiceQuestion _buildSlotQuestion({
    required Question question,
    required ContentRepository content,
    required Progress progress,
    required Random random,
  }) {
    final answer = question.answerEs;
    final rawTokens = [
      for (final m in _wordPattern.allMatches(answer))
        _RawToken(m.group(0)!, m.start, m.end),
    ];
    if (rawTokens.isEmpty) {
      return _fallbackSingleSlot(question);
    }

    // 1. targetWordForms から（語数・長さ降順）で文中の学習対象スパンを特定
    final spanSpecs = <({List<String> formTokens, String itemId})>[];
    for (final itemId in question.targetItemIds) {
      final forms = question.targetWordForms[itemId] ?? const [];
      for (final form in forms) {
        final fTokens = AnswerChecker.tokenize(form, foldAccents: false);
        if (fTokens.isNotEmpty) {
          spanSpecs.add((formTokens: fTokens, itemId: itemId));
        }
      }
    }
    spanSpecs
        .sort((a, b) => b.formTokens.length.compareTo(a.formTokens.length));

    final tokenToItemIds = <int, List<String>>{};
    final spans = <_Span>[];
    final assignedTokens = <int>{};

    // 複数箇所に同じフレーズ/単語が出る場合もすべて拾う
    for (final spec in spanSpecs) {
      final len = spec.formTokens.length;
      for (var i = 0; i <= rawTokens.length - len; i++) {
        var matches = true;
        for (var j = 0; j < len; j++) {
          if (rawTokens[i + j].lower != spec.formTokens[j]) {
            matches = false;
            break;
          }
        }
        if (!matches) {
          continue;
        }
        for (var j = 0; j < len; j++) {
          tokenToItemIds.putIfAbsent(i + j, () => []).add(spec.itemId);
        }
        final anyAssigned =
            List.generate(len, (j) => i + j).any(assignedTokens.contains);
        if (anyAssigned) {
          // 既に大きなフレーズ（例：soy de, por favor, lo siento）に割り当てられている場合は
          // 既存の包含スパンに itemId を追加（例：Soy de の intro_ser と prep_de）
          if (len == 1) {
            // 例えば Un momento, por favor, necesito otro favor では
            // fav_1 は既に por favor に入っているが、ここには到達しないはず
            // （por favor と同じ位置の別単語のみここに入る）
          }
          continue;
        }
        for (var j = 0; j < len; j++) {
          assignedTokens.add(i + j);
        }
        spans.add(_Span(
          startToken: i,
          endToken: i + len,
          text:
              answer.substring(rawTokens[i].start, rawTokens[i + len - 1].end),
          itemIds: [spec.itemId],
          kind: ChoiceSlotKind.target,
        ));
      }
    }

    // 同じ対象スパンに包含される他 itemId（例：soy de に含まれる intro_ser, prep_de）を統合
    for (var sIdx = 0; sIdx < spans.length; sIdx++) {
      final sp = spans[sIdx];
      final combined = <String>{...sp.itemIds};
      for (var t = sp.startToken; t < sp.endToken; t++) {
        combined.addAll(tokenToItemIds[t] ?? const []);
      }
      // ただし por favor の中の por や favor を別扱いにしてしまった場合、
      // targetWordForms に複数回出現しているかを防ぐため、
      // question の同じ箇所に実際にオーバーラップした別 target のみ統合する
      if (combined.length > sp.itemIds.length) {
        final merged = List<String>.from(sp.itemIds);
        for (final id in combined) {
          if (!merged.contains(id)) {
            // 挨拶・イディオム保護スパンにたまたま同名語（por favor の中の別の favor 等）
            // が別の場所から重複しないよう、その id の形式が実際に sp 内に部分一致するか確認
            final forms = question.targetWordForms[id] ?? const [];
            final spanLower = List.generate(
              sp.endToken - sp.startToken,
              (k) => rawTokens[sp.startToken + k].lower,
            );
            final inside = forms.any((f) {
              final ft = AnswerChecker.tokenize(f, foldAccents: false);
              if (ft.isEmpty || ft.length > spanLower.length) return false;
              for (var k = 0; k <= spanLower.length - ft.length; k++) {
                var ok = true;
                for (var m = 0; m < ft.length; m++) {
                  if (spanLower[k + m] != ft[m]) {
                    ok = false;
                    break;
                  }
                }
                if (ok) return true;
              }
              return false;
            });
            if (inside) {
              merged.add(id);
            }
          }
        }
        spans[sIdx] = _Span(
          startToken: sp.startToken,
          endToken: sp.endToken,
          text: sp.text,
          itemIds: merged,
          kind: sp.kind,
        );
      }
    }

    // 2. 未割当のトークンを冠詞・補助語・固定（固有名詞）としてスパン化
    var i = 0;
    while (i < rawTokens.length) {
      if (assignedTokens.contains(i)) {
        i++;
        continue;
      }
      final tok = rawTokens[i];
      final lower = tok.lower;
      final isProper = _isProperNounToken(tok);
      final isArticle = NounInfo.isArticle(lower);
      spans.add(_Span(
        startToken: i,
        endToken: i + 1,
        text: tok.text,
        itemIds: const [],
        kind: isProper
            ? ChoiceSlotKind.fixed
            : (isArticle ? ChoiceSlotKind.article : ChoiceSlotKind.helper),
      ));
      i++;
    }

    spans.sort((a, b) => a.startToken.compareTo(b.startToken));

    // 3. 区切り文字（leadingText / trailingText）を正確に割り当て、初期スロット原型を作る
    final rawSlots = <ChoiceSlot>[];
    for (var sIdx = 0; sIdx < spans.length; sIdx++) {
      final sp = spans[sIdx];
      final leadingStart =
          sIdx == 0 ? 0 : rawTokens[spans[sIdx - 1].endToken - 1].end;
      final leadingEnd = rawTokens[sp.startToken].start;
      final leading = answer.substring(leadingStart, leadingEnd);
      final trailing = sIdx == spans.length - 1
          ? answer.substring(rawTokens[sp.endToken - 1].end)
          : '';
      rawSlots.add(ChoiceSlot(
        index: sIdx,
        leadingText: leading,
        trailingText: trailing,
        correctOption: sp.text,
        options: [sp.text],
        itemIds: List.unmodifiable(sp.itemIds),
        kind: sp.kind,
      ));
    }

    final baseQuestion = ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.jaToEs,
      slots: rawSlots,
    );
    final sentenceTokenLowers = rawTokens.map((t) => t.lower).toList();

    // 4. 別解との1スロット違いを収集し、各スロットで誤答になり得る正当語を除外
    final forbiddenBySlot = _singleSlotAlternativeDiffs(
      question: question,
      slots: rawSlots,
      rawTokens: rawTokens,
    );

    // 5. 各スロットの選択肢を生成
    final finalizedSlots = <ChoiceSlot>[];
    for (var sIdx = 0; sIdx < rawSlots.length; sIdx++) {
      final slot = rawSlots[sIdx];
      if (slot.isFixed) {
        finalizedSlots.add(slot);
        continue;
      }

      bool makesExactAnswer(String candidateText) {
        final simulated = [
          for (var k = 0; k < rawSlots.length; k++)
            k == sIdx ? candidateText : rawSlots[k].correctOption,
        ];
        final assembled = baseQuestion.assemble(simulated);
        final res = AnswerChecker.check(
          question,
          assembled,
          nouns: content.nouns,
        );
        if (!res.exactMatch) {
          return false;
        }
        // スロット候補と正解がアクセント違いのみの場合、もし完全同一許容（例: acceptされた別解）でなければ
        // exactMatch を理由に誤って弾かれる必要はないが、混同を防ぐため通常どおり弾く
        return true;
      }

      final forbidden = forbiddenBySlot[sIdx] ?? const <String>{};
      final List<String> options;
      if (slot.kind == ChoiceSlotKind.target && slot.itemIds.isNotEmpty) {
        final primaryId = slot.itemIds.first;
        final item = content.itemById(primaryId);
        if (item == null) {
          options = [slot.correctOption];
        } else {
          // 直前の冠詞情報（名詞スロット用）
          int? prevArticleIsMasc;
          if (item.type == 'noun' && sIdx > 0) {
            final prevTok = rawSlots[sIdx - 1].correctOption.toLowerCase();
            if (NounInfo.masculineArticles.contains(prevTok) &&
                item.noun?.article != 'el') {
              prevArticleIsMasc = 1;
            } else if (NounInfo.feminineArticles.contains(prevTok)) {
              prevArticleIsMasc = 0;
            } else if (prevTok == 'el' || prevTok == 'un') {
              prevArticleIsMasc = 1;
            }
          }
          options = DistractorGenerator.generateTargetSlotOptions(
            question: question,
            target: item,
            correctForm: slot.correctOption,
            sentenceTokens: sentenceTokenLowers,
            content: content,
            progress: progress,
            random: random,
            forbiddenTexts: forbidden,
            precedingNounArticleIsMasc: prevArticleIsMasc,
            makesExactAnswer: makesExactAnswer,
          );
        }
      } else {
        options = DistractorGenerator.generateHelperSlotOptions(
          correctToken: slot.correctOption,
          content: content,
          progress: progress,
          random: random,
          forbiddenTexts: forbidden,
          makesExactAnswer: makesExactAnswer,
        );
      }
      finalizedSlots.add(slot.copyWith(options: options));
    }

    return ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.jaToEs,
      slots: List.unmodifiable(finalizedSlots),
    );
  }

  static bool _isProperNounToken(_RawToken tok) {
    final lower = tok.lower;
    if (!properNounTokens.contains(lower)) {
      return false;
    }
    return true;
  }

  /// 別解の中で、単一スロット語だけが異なるケースの語を抽出する。
  static Map<int, Set<String>> _singleSlotAlternativeDiffs({
    required Question question,
    required List<ChoiceSlot> slots,
    required List<_RawToken> rawTokens,
  }) {
    final result = <int, Set<String>>{};
    final singleTokenSlotCount =
        slots.where((s) => !s.correctOption.contains(' ')).length;
    if (singleTokenSlotCount != slots.length) {
      // 複数語スロットを含む場合も makesExactAnswer が最終防衛線を担う
      return result;
    }
    final baseLowers = rawTokens.map((t) => t.lower).toList();
    for (final alt in question.acceptedAnswers) {
      final altTokens = AnswerChecker.tokenize(alt, foldAccents: false);
      if (altTokens.length != baseLowers.length) {
        continue;
      }
      var diffIndex = -1;
      var diffCount = 0;
      for (var k = 0; k < baseLowers.length; k++) {
        if (altTokens[k] != baseLowers[k]) {
          diffIndex = k;
          diffCount++;
          if (diffCount > 1) break;
        }
      }
      if (diffCount == 1 && diffIndex >= 0) {
        result.putIfAbsent(diffIndex, () => {}).add(altTokens[diffIndex]);
      }
    }
    return result;
  }

  static ChoiceQuestion _fallbackSingleSlot(Question question) {
    return ChoiceQuestion(
      question: question,
      direction: ChoiceDirection.jaToEs,
      slots: List.unmodifiable([
        ChoiceSlot(
          index: 0,
          leadingText: '',
          trailingText: '',
          correctOption: question.answerEs,
          options: List.unmodifiable([question.answerEs]),
          itemIds: question.targetItemIds,
          kind: ChoiceSlotKind.target,
        ),
      ]),
    );
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _matchCase(String template, String word) {
    if (template.isEmpty || word.isEmpty) {
      return word;
    }
    final first = template[0];
    if (first == first.toUpperCase() && first != first.toLowerCase()) {
      return _capitalize(word);
    }
    return word[0].toLowerCase() + word.substring(1);
  }
}
