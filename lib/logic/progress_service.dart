import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/content_repository.dart';
import '../data/progress_store.dart';
import '../data/word_question_generator.dart';
import '../models/learn_session_progress.dart';
import '../models/memory_state.dart';
import '../models/progress.dart';
import '../models/progress_backup.dart';
import '../models/sentence_record.dart';
import '../models/word_form.dart';
import 'form_catalog.dart';
import 'level_rules.dart';
import 'session_builder.dart';
import 'srs_rules.dart';

typedef Clock = DateTime Function();

enum ImportStatus { saved, invalidFormat, saveFailed }

enum ProgressMutationKind {
  answer,
  learnSession,
  completeLearnWord,
  markKnown,
  restoreItem,
  setExcluded,
  importBackup,
  reset,
  remoteSync,
}

class ProgressMutation {
  const ProgressMutation({
    required this.kind,
    this.affectedFormIds = const [],
    this.affectedItemIds = const [],
    this.affectedQuestionIds = const [],
  });

  final ProgressMutationKind kind;
  final List<String> affectedFormIds;
  final List<String> affectedItemIds;
  final List<String> affectedQuestionIds;
}

/// 学習状況を保持し、採点ごとに即時保存する。
///
/// ウィジェット・通知・自動ポップアップ・アプリ内学習が同一正本を共有するため、
/// すべての書き込みは直列化し、変更のたびに [revision] を更新して通知する。
class ProgressService extends ChangeNotifier {
  ProgressService._(
    this._store,
    this._clock,
    this._content,
    this._progress, {
    bool recoveredFromCorruptedData = false,
  }) : _recoveredFromCorruptedData = recoveredFromCorruptedData;

  /// [content] を渡すと、採点のたびにプレイヤーレベルの解放条件を判定する。
  static Future<ProgressService> load(
    ProgressStore store, {
    Clock? clock,
    ContentRepository? content,
  }) async {
    Progress progress;
    var recovered = false;
    try {
      progress = (await store.load()).migrateItemIds();
    } catch (_) {
      progress = Progress.empty;
      recovered = true;
    }
    if (content != null) {
      progress = progress.migrateToFormStates(content);
      progress = progress.copyWith(
        unlockedLevel: LevelRules.resolveUnlockedLevel(content, progress),
      );
    }
    return ProgressService._(
      store,
      clock ?? DateTime.now,
      content,
      progress,
      recoveredFromCorruptedData: recovered,
    );
  }

  final ProgressStore _store;
  final Clock _clock;
  final ContentRepository? _content;
  Progress _progress;
  bool _recoveredFromCorruptedData;
  int _revision = 0;
  Future<void> _writeTail = Future<void>.value();

  /// ローカル保存完了時に同期コーディネーター等へ変更差分を通知するフック。
  void Function(ProgressMutation mutation)? onMutationRecorded;

  Progress get progress => _progress;

  /// 書き込み成功ごとにインクリメントされるリビジョン番号。
  int get revision => _revision;

  bool get recoveredFromCorruptedData => _recoveredFromCorruptedData;

  void acknowledgeRecovery() {
    _recoveredFromCorruptedData = false;
  }

  /// 解放済みのプレイヤーレベル（出題範囲）
  int get playerLevel => _progress.unlockedLevel;

  DateTime now() => _clock();

  MemoryState stateFor(String itemId) => _progress.stateFor(itemId);

  MemoryState formStateFor(String formId) => _progress.formStateFor(formId);

  Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _writeTail = _writeTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _commitProgress(Progress next) {
    _progress = next;
    _revision++;
    notifyListeners();
  }

  /// 保存先から最新の学習データを再読み込みする（失敗時は false を返し既存状態を維持）。
  Future<bool> reloadFromStore() {
    return _enqueueWrite(() async {
      try {
        var loaded = (await _store.load()).migrateItemIds();
        final content = _content;
        if (content != null) {
          loaded = loaded.migrateToFormStates(content);
          loaded = loaded.copyWith(
            unlockedLevel: LevelRules.resolveUnlockedLevel(content, loaded),
          );
        }
        _recoveredFromCorruptedData = false;
        _commitProgress(loaded);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  /// 1問分の採点結果を反映して保存する。
  ///
  /// - [itemJudgments] の学習対象のうち、[SessionEntry.evaluatedItemIds] に
  ///   含まれるものだけ記憶状態を個別に更新する。
  /// - 文章（問題ID）ごとの学習履歴を記録し、レベルの解放条件を判定する。
  ///
  /// 保存に失敗した場合はfalseを返し、保持している学習状況は変更しない
  /// （保存済みの内容と一致させるため）。
  Future<bool> recordAnswer(
    SessionEntry entry, {
    required Map<String, bool> itemJudgments,
    required bool questionCorrect,
    Map<String, bool>? formJudgments,
    List<String>? evaluatedFormIds,
    String? patternTag,
    Set<String> genderErrorItemIds = const {},
    Set<String> knownItemIds = const {},
    Set<String> excludeItemIds = const {},
    bool answeredByChoice = false,
    String? formKey,
  }) {
    return _enqueueWrite(() async {
      final current = _progress;
      final answeredAt = _clock();
      final content = _content;
      final states = Map<String, MemoryState>.of(current.states);
      final formStates = Map<String, MemoryState>.of(current.formStates);
      final touchedParentIds = <String>{};

      if (formJudgments != null && formJudgments.isNotEmpty) {
        // 形態別SRS更新：同一形態が複数回登場しても1回に集約（不正解優先）
        final targetIds = evaluatedFormIds ?? formJudgments.keys.toList();
        final deduped = <String, bool>{};
        for (final formId in targetIds) {
          final result = formJudgments[formId];
          if (result == null) continue;
          final prev = deduped[formId];
          deduped[formId] = prev == null ? result : (prev && result);
        }
        for (final e in deduped.entries) {
          final formId = e.key;
          final correct = e.value;
          final parentId = WordFormEntry.parentItemIdOf(formId);
          if (current.isExcluded(parentId)) continue;
          final answered = SrsRules.applyAnswer(
            current.formStateFor(formId),
            correct: correct,
            answeredAt: answeredAt,
            answeredByChoice: answeredByChoice,
          );
          formStates[formId] = correct && knownItemIds.contains(parentId)
              ? SrsRules.markKnown(answered, answeredAt)
              : answered;
          touchedParentIds.add(parentId);
        }
        if (content != null && touchedParentIds.isNotEmpty) {
          final catalog = FormCatalog.of(content);
          final tmpProgress = current.copyWith(
            formStates: Map.unmodifiable(formStates),
          );
          for (final parentId in touchedParentIds) {
            states[parentId] =
                catalog.summarizeItemState(parentId, tmpProgress);
          }
        }
      } else {
        // 既存互換（親単語単位の呼び出し）＋利用可能な場合は対応する形態状態も同期
        final catalog = content == null ? null : FormCatalog.of(content);
        final resolvedForms = catalog == null
            ? const <FormTargetOccurrence>[]
            : catalog.resolveQuestionForms(entry.question);
        for (final itemId in entry.evaluatedItemIds) {
          final correct = itemJudgments[itemId];
          if (correct == null) {
            continue;
          }
          final answered = SrsRules.applyAnswer(
            current.stateFor(itemId),
            correct: correct,
            answeredAt: answeredAt,
            answeredByChoice: answeredByChoice,
          );
          // 「覚えてる」を押した単語は正解として記録し、最大段階（段階15・90日）にする
          final nextParent = correct && knownItemIds.contains(itemId)
              ? SrsRules.markKnown(answered, answeredAt)
              : answered;
          states[itemId] = nextParent;

          if (catalog != null) {
            final matched =
                resolvedForms.where((o) => o.itemId == itemId).toList();
            if (matched.isNotEmpty) {
              for (final occ in matched) {
                final fAns = SrsRules.applyAnswer(
                  current.formStateFor(occ.formId),
                  correct: correct,
                  answeredAt: answeredAt,
                  answeredByChoice: answeredByChoice,
                );
                formStates[occ.formId] = correct && knownItemIds.contains(itemId)
                    ? SrsRules.markKnown(fAns, answeredAt)
                    : fAns;
              }
              touchedParentIds.add(itemId);
            }
          }
        }
        if (catalog != null && touchedParentIds.isNotEmpty) {
          final tmpProgress = current.copyWith(
            states: Map.unmodifiable(states),
            formStates: Map.unmodifiable(formStates),
          );
          for (final parentId in touchedParentIds) {
            final hasAny = catalog
                .formsFor(parentId)
                .any((f) => formStates.containsKey(f.formId));
            if (hasAny) {
              states[parentId] =
                  catalog.summarizeItemState(parentId, tmpProgress);
            }
          }
        }
      }

      final questionId = entry.question.questionId;
      final isAutoGenerated = WordQuestionGenerator.isGeneratedId(questionId);
      final seen = isAutoGenerated
          ? current.questionLastSeen
          : (Map<String, DateTime>.of(current.questionLastSeen)
            ..[questionId] = answeredAt);
      final seenCounts = Map<String, int>.of(current.questionSeenCounts)
        ..[questionId] = (current.questionSeenCounts[questionId] ?? 0) + 1;
      final recentIds = <String>[
        ...current.recentQuestionIds,
        questionId,
      ];
      final trimmedRecentIds = recentIds.length > Progress.maxRecentQuestionIds
          ? recentIds.sublist(recentIds.length - Progress.maxRecentQuestionIds)
          : recentIds;
      final List<String> trimmedPatterns;
      if (patternTag != null && patternTag.isNotEmpty) {
        final nextPat = <String>[...current.recentPatterns, patternTag];
        trimmedPatterns = nextPat.length > Progress.maxRecentPatterns
            ? nextPat.sublist(nextPat.length - Progress.maxRecentPatterns)
            : nextPat;
      } else {
        trimmedPatterns = current.recentPatterns;
      }

      final previous = current.sentenceRecords[questionId];
      final sentences = isAutoGenerated
          ? current.sentenceRecords
          : (Map<String, SentenceRecord>.of(current.sentenceRecords)
            ..[questionId] = previous == null
                ? SentenceRecord.first(correct: questionCorrect, at: answeredAt)
                : previous.record(correct: questionCorrect, at: answeredAt));
      // 冠詞（性）の誤り：回数を記録し、正しく答えるまで優先復習の対象にする
      final genderCounts = Map<String, int>.of(current.genderErrorCounts);
      final pending = Set<String>.of(current.genderReviewPending);
      for (final itemId in entry.evaluatedItemIds) {
        if (genderErrorItemIds.contains(itemId) &&
            itemJudgments[itemId] == false) {
          genderCounts[itemId] = (genderCounts[itemId] ?? 0) + 1;
          pending.add(itemId);
        } else if (itemJudgments[itemId] == true) {
          pending.remove(itemId);
        }
      }
      final lastForms = formKey == null
          ? current.lastFormByItem
          : (Map<String, String>.of(current.lastFormByItem)
            ..[entry.anchorItemId] = formKey);
      var next = current.copyWith(
        excludedItemIds: excludeItemIds.isEmpty
            ? null
            : Set.unmodifiable(
                {...current.excludedItemIds, ...excludeItemIds},
              ),
        states: Map.unmodifiable(states),
        formStates: Map.unmodifiable(formStates),
        questionLastSeen: Map.unmodifiable(seen),
        questionSeenCounts: Map.unmodifiable(seenCounts),
        recentQuestionIds: List.unmodifiable(trimmedRecentIds),
        recentPatterns: List.unmodifiable(trimmedPatterns),
        sentenceRecords: Map.unmodifiable(sentences),
        genderErrorCounts: Map.unmodifiable(genderCounts),
        genderReviewPending: Set.unmodifiable(pending),
        lastFormByItem: Map.unmodifiable(lastForms),
      );
      if (content != null) {
        next = next.copyWith(
          unlockedLevel: LevelRules.resolveUnlockedLevel(content, next),
        );
      }
      try {
        await _store.save(next);
      } catch (_) {
        return false;
      }
      _commitProgress(next);
      final affectedFormIds = <String>{
        if (formJudgments != null && formJudgments.isNotEmpty)
          ...(evaluatedFormIds ?? formJudgments.keys),
        for (final fid in formStates.keys)
          if (current.formStates[fid] != formStates[fid]) fid,
      };
      onMutationRecorded?.call(ProgressMutation(
        kind: ProgressMutationKind.answer,
        affectedFormIds: affectedFormIds.toList(growable: false),
        affectedItemIds:
            {...entry.evaluatedItemIds, ...touchedParentIds}.toList(growable: false),
        affectedQuestionIds: [questionId],
      ));
      return true;
    });
  }

  /// 学習モードの途中経過を保存する（SRS・定着段階・復習期限は変更しない）。
  Future<bool> saveLearnSession(LearnSessionProgress? session) {
    return _enqueueWrite(() async {
      final stamped = session?.copyWith(updatedAt: () => _clock());
      final ok = await _saveInternal(
        _progress.copyWith(activeLearnSession: () => stamped),
      );
      if (ok) {
        onMutationRecorded?.call(const ProgressMutation(
          kind: ProgressMutationKind.learnSession,
        ));
      }
      return ok;
    });
  }

  /// 学習モードで 1 単語の学習を完了し、定着モードの「初回復習待ち」へ登録する。
  /// まだ SRS は開始せず、復習期限も設定しない。
  /// すでに SRS 開始済みの単語を上書きしないよう保護する。
  Future<bool> completeLearnWord(
    String itemId, {
    required LearnSessionProgress? nextSession,
  }) {
    return _enqueueWrite(() async {
      final states = Map<String, MemoryState>.of(_progress.states);
      final formStates = Map<String, MemoryState>.of(_progress.formStates);
      final affectedForms = <String>[];
      final current = _progress.stateFor(itemId);
      if (!current.isSrsStarted && !current.inImmediateQueue) {
        states[itemId] = MemoryState.readyForReview(itemId);
      }
      final content = _content;
      if (content != null) {
        final forms = FormCatalog.of(content).formsFor(itemId);
        for (final form in forms) {
          final fs = _progress.formStateFor(form.formId);
          if (!fs.isSrsStarted && !fs.inImmediateQueue) {
            formStates[form.formId] = MemoryState.readyForReview(form.formId);
            affectedForms.add(form.formId);
          }
        }
      }
      final stamped = nextSession?.copyWith(updatedAt: () => _clock());
      final ok = await _saveInternal(_progress.copyWith(
        states: Map.unmodifiable(states),
        formStates: Map.unmodifiable(formStates),
        activeLearnSession: () => stamped,
      ));
      if (ok) {
        onMutationRecorded?.call(ProgressMutation(
          kind: ProgressMutationKind.completeLearnWord,
          affectedItemIds: [itemId],
          affectedFormIds: affectedForms,
        ));
      }
      return ok;
    });
  }

  /// 単語一覧の「覚えてる」：その単語を最大段階（段階15・90日間隔）にして保存する。
  /// 冠詞の優先復習も解除し、学習途中セッションに含まれていれば除外する。
  /// 保存に失敗した場合はfalseを返し、何も変更しない。
  Future<bool> markKnown(String itemId) {
    return _enqueueWrite(() async {
      final at = _clock();
      final states = Map<String, MemoryState>.of(_progress.states)
        ..[itemId] = SrsRules.markKnown(_progress.stateFor(itemId), at);
      final formStates = Map<String, MemoryState>.of(_progress.formStates);
      final affectedForms = <String>[];
      final content = _content;
      if (content != null) {
        for (final form in FormCatalog.of(content).formsFor(itemId)) {
          formStates[form.formId] =
              SrsRules.markKnown(_progress.formStateFor(form.formId), at);
          affectedForms.add(form.formId);
        }
      }
      final pending = Set<String>.of(_progress.genderReviewPending)
        ..remove(itemId);
      final nextLearn = _progress.activeLearnSession?.withoutItem(itemId);
      final ok = await _saveInternal(_progress.copyWith(
        states: Map.unmodifiable(states),
        formStates: Map.unmodifiable(formStates),
        genderReviewPending: Set.unmodifiable(pending),
        activeLearnSession: () => nextLearn,
      ));
      if (ok) {
        onMutationRecorded?.call(ProgressMutation(
          kind: ProgressMutationKind.markKnown,
          affectedItemIds: [itemId],
          affectedFormIds: affectedForms,
        ));
      }
      return ok;
    });
  }

  /// 「出題しない」に入れる／出題に戻す。記憶状態は変えない
  /// （戻すと、止めた時点の定着段階から続ける）。
  /// 「出題しない」にした場合は学習途中セッションからも即時除外する。
  Future<bool> setExcluded(String itemId, bool excluded) {
    return _enqueueWrite(() async {
      final ids = Set<String>.of(_progress.excludedItemIds);
      if (excluded) {
        ids.add(itemId);
      } else {
        ids.remove(itemId);
      }
      final nextLearn = excluded
          ? _progress.activeLearnSession?.withoutItem(itemId)
          : _progress.activeLearnSession;
      final ok = await _saveInternal(_progress.copyWith(
        excludedItemIds: Set.unmodifiable(ids),
        activeLearnSession: () => nextLearn,
      ));
      if (ok) {
        onMutationRecorded?.call(ProgressMutation(
          kind: ProgressMutationKind.setExcluded,
          affectedItemIds: [itemId],
        ));
      }
      return ok;
    });
  }

  /// 「覚えてる」を取り消す：単語の記憶状態・形態別状態・冠詞の優先復習を戻す。
  Future<bool> restoreItem(
    MemoryState previous, {
    required bool genderPending,
    Map<String, MemoryState>? previousFormStates,
  }) {
    return _enqueueWrite(() async {
      final states = Map<String, MemoryState>.of(_progress.states);
      if (previous.learned || previous.srsStarted) {
        states[previous.itemId] = previous;
      } else {
        states.remove(previous.itemId);
      }
      final formStates = Map<String, MemoryState>.of(_progress.formStates);
      final affectedForms = <String>[];
      if (previousFormStates != null) {
        final content = _content;
        if (content != null) {
          for (final form in FormCatalog.of(content).formsFor(previous.itemId)) {
            final prev = previousFormStates[form.formId];
            if (prev != null && (prev.learned || prev.srsStarted)) {
              formStates[form.formId] = prev;
            } else {
              formStates.remove(form.formId);
            }
            affectedForms.add(form.formId);
          }
        } else {
          formStates.addAll(previousFormStates);
          affectedForms.addAll(previousFormStates.keys);
        }
      }
      final pending = Set<String>.of(_progress.genderReviewPending);
      if (genderPending) {
        pending.add(previous.itemId);
      } else {
        pending.remove(previous.itemId);
      }
      final ok = await _saveInternal(_progress.copyWith(
        states: Map.unmodifiable(states),
        formStates: Map.unmodifiable(formStates),
        genderReviewPending: Set.unmodifiable(pending),
      ));
      if (ok) {
        onMutationRecorded?.call(ProgressMutation(
          kind: ProgressMutationKind.restoreItem,
          affectedItemIds: [previous.itemId],
          affectedFormIds: affectedForms,
        ));
      }
      return ok;
    });
  }

  /// 現在の学習データからバックアップオブジェクトを作成する。
  ProgressBackup createBackup() =>
      ProgressBackup.create(_progress, exportedAt: _clock());

  /// バックアップ用の JSON 文字列を出力する（メタデータ付き、マスターデータなし）。
  String exportJson() => createBackup().toJsonString();

  /// バックアップ文字列を検証してパース結果を返す（保存データは変更しない）。
  BackupParseResult validateBackup(String raw) => ProgressBackup.parse(raw);

  /// 検証済みのバックアップから学習データを復元して保存する。
  /// 既存の学習データがある場合は直前の状態を自動退避する。
  Future<ImportStatus> importBackup(ProgressBackup backup) {
    return _enqueueWrite(() async {
      var migrated = backup.progress.migrateItemIds();
      final content = _content;
      if (content != null) {
        migrated = migrated.migrateToFormStates(content);
      }
      final Object store = _store;
      if (_hasUserData(_progress) && store is PreRestoreBackupStore) {
        try {
          await store.savePreRestoreBackup(_progress);
        } catch (_) {
          return ImportStatus.saveFailed;
        }
      }
      final ok = await _saveInternal(migrated);
      if (ok) {
        _recoveredFromCorruptedData = false;
        onMutationRecorded?.call(const ProgressMutation(
          kind: ProgressMutationKind.importBackup,
        ));
        return ImportStatus.saved;
      }
      return ImportStatus.saveFailed;
    });
  }

  /// 初回クラウド同期・統合の直前に端末内データを退避保存する。
  Future<void> createAndSavePreSyncBackup() {
    return _enqueueWrite(() async {
      final Object store = _store;
      if (store is PreRestoreBackupStore) {
        await store.savePreRestoreBackup(_progress);
      }
    });
  }

  /// クラウドから統合済みの学習データを安全に反映する（送信待ちキューへ再登録しない）。
  Future<bool> applySyncedProgress(Progress synced) {
    return _enqueueWrite(() async {
      var next = synced.migrateItemIds();
      final content = _content;
      if (content != null) {
        next = next.copyWith(
          unlockedLevel: LevelRules.resolveUnlockedLevel(content, next),
        );
      }
      try {
        await _store.save(next);
      } catch (_) {
        return false;
      }
      _commitProgress(next);
      return true;
    });
  }

  /// バックアップ JSON 文字列を検証したうえで現在の学習データとして保存する。
  Future<ImportStatus> importJson(String raw) async {
    final parsed = validateBackup(raw);
    if (!parsed.isValid) {
      return ImportStatus.invalidFormat;
    }
    return importBackup(parsed.backup!);
  }

  static bool _hasUserData(Progress p) =>
      p.states.isNotEmpty ||
      p.formStates.isNotEmpty ||
      p.sentenceRecords.isNotEmpty ||
      p.excludedItemIds.isNotEmpty ||
      p.genderErrorCounts.isNotEmpty ||
      p.genderReviewPending.isNotEmpty ||
      p.activeLearnSession != null ||
      p.unlockedLevel > 1;

  Future<bool> _saveInternal(Progress next) async {
    final content = _content;
    if (content != null) {
      next = next.copyWith(
        unlockedLevel: LevelRules.resolveUnlockedLevel(content, next),
      );
    }
    try {
      await _store.save(next);
    } catch (_) {
      return false;
    }
    _commitProgress(next);
    return true;
  }

  /// 学習データ（記憶状態・即復習キュー・文章の習得状況・プレイヤーレベル・冠詞の誤り）を
  /// すべて初期状態に戻して保存する。保存に失敗した場合はfalseを返し、何も変更しない。
  Future<bool> reset() {
    return _enqueueWrite(() async {
      try {
        await _store.save(Progress.empty);
      } catch (_) {
        return false;
      }
      _commitProgress(Progress.empty);
      onMutationRecorded?.call(const ProgressMutation(
        kind: ProgressMutationKind.reset,
      ));
      return true;
    });
  }
}
