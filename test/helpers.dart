import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/progress_store.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';

class FakeClock {
  FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration d) => now = now.add(d);
}

class InMemoryProgressStore implements ProgressStore {
  InMemoryProgressStore([this.saved = Progress.empty]);

  Progress saved;
  int saveCount = 0;

  @override
  Future<Progress> load() async => saved;

  @override
  Future<void> save(Progress progress) async {
    saveCount++;
    saved = progress;
  }
}

class FailingProgressStore implements ProgressStore {
  @override
  Future<Progress> load() async => Progress.empty;

  @override
  Future<void> save(Progress progress) async {
    throw const ProgressSaveException();
  }
}

LearningItem item(String id, {int level = 1, List<String>? forms}) {
  return LearningItem(
    itemId: id,
    type: 'vocabulary',
    word: id,
    meaningJa: '意味_$id',
    difficultyLevel: level,
    forms: forms ?? [id],
  );
}

/// 学習対象 [targets] を含む問題。正解文は対象の語を並べたもの。
Question question(
  String id,
  List<String> targets, {
  String? answer,
  List<String> accepted = const [],
  int level = 1,
}) {
  return Question(
    questionId: id,
    promptJa: '問題文_$id',
    answerEs: answer ?? '${targets.join(' ')}.',
    acceptedAnswers: accepted,
    explanationJa: '解説_$id',
    targetItemIds: targets,
    targetWordForms: {
      for (final t in targets) t: [t]
    },
    sentenceLevel: level,
  );
}

/// item_i に q_i（その単語1つだけの問題）が1問ずつ対応する。
ContentRepository sampleContent(int count) {
  return ContentRepository(
    items: [for (var i = 1; i <= count; i++) item('item_$i')],
    questions: [
      for (var i = 1; i <= count; i++) question('q_$i', ['item_$i']),
    ],
  );
}

/// 学習モードを完了し、定着モードの初回復習を待っている状態（SRS未開始・期限なし）
MemoryState readyForReviewState(String itemId) {
  return MemoryState.readyForReview(itemId);
}

/// 学習済みで、指定した段階・復習日時を持つ状態
MemoryState learnedState(
  String itemId, {
  int level = 3,
  int stage = 0,
  required DateTime nextReviewAt,
}) {
  return MemoryState(
    itemId: itemId,
    level: level,
    lastAnsweredAt: nextReviewAt.subtract(SrsRules.intervalForStage(stage)),
    nextReviewAt: nextReviewAt,
    correctCount: 1,
    incorrectCount: 0,
    learned: true,
    reviewStage: stage,
    consecutiveCorrect: 1,
  );
}

/// 即復習キューにいる状態
MemoryState queuedState(String itemId, {required DateTime queuedAt}) {
  return MemoryState(
    itemId: itemId,
    level: 1,
    lastAnsweredAt: queuedAt,
    nextReviewAt: null,
    correctCount: 0,
    incorrectCount: 1,
    learned: true,
    inImmediateQueue: true,
    queuedAt: queuedAt,
  );
}
