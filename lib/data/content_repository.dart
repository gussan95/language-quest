import 'dart:convert';

import 'package:flutter/services.dart';

import '../logic/sentence_selector.dart';
import '../models/learning_item.dart';
import '../models/noun_gender.dart';
import '../models/question.dart';
import 'word_question_generator.dart';

/// 問題データ（読み取り専用）。保存データとは分離して管理する。
class ContentRepository {
  ContentRepository({
    required List<LearningItem> items,
    required List<Question> questions,
  })  : items = List.unmodifiable(items),
        questions = List.unmodifiable(questions),
        _itemsById = {for (final item in items) item.itemId: item},
        _questionsByItem = _group(items, questions);

  static const String itemsAssetPath = 'assets/data/items.json';
  static const String questionsAssetPath = 'assets/data/questions.json';

  final List<LearningItem> items;
  final List<Question> questions;
  final Map<String, LearningItem> _itemsById;
  final Map<String, List<Question>> _questionsByItem;

  static Future<ContentRepository> loadFromAssets(AssetBundle bundle) async {
    final itemsJson = await bundle.loadString(itemsAssetPath);
    final questionsJson = await bundle.loadString(questionsAssetPath);
    return ContentRepository.fromJsonStrings(
      itemsJson: itemsJson,
      questionsJson: questionsJson,
    );
  }

  factory ContentRepository.fromJsonStrings({
    required String itemsJson,
    required String questionsJson,
  }) {
    final items = (jsonDecode(itemsJson) as List<dynamic>)
        .map((e) => LearningItem.fromJson(e as Map<String, dynamic>))
        .toList();
    final questions = (jsonDecode(questionsJson) as List<dynamic>)
        .map((e) => Question.fromJson(e as Map<String, dynamic>))
        .toList();
    return ContentRepository(items: items, questions: questions);
  }

  LearningItem? itemById(String itemId) => _itemsById[itemId];

  /// 名詞（性・冠詞が登録されているもの）の一覧
  late final Map<String, NounInfo> nouns = Map.unmodifiable({
    for (final item in items)
      if (item.noun != null) item.itemId: item.noun!,
  });

  /// その単語の単語単体の問題。
  /// 登録済みの単語問題（学習対象がその単語だけ）があればそれを使い、
  /// なければ単語データから生成する（[WordQuestionGenerator]）。
  /// 生成した問題は [questions] には含めない（レベル解放の文章数も変わらない）。
  List<Question> wordQuestionsFor(String itemId) =>
      _wordQuestions[itemId] ?? const [];

  late final Map<String, List<Question>> _wordQuestions = () {
    final ids = questions.map((q) => q.questionId).toSet();
    final result = <String, List<Question>>{};
    for (final item in items) {
      final registered = questionsFor(item.itemId)
          .where((q) =>
              q.questionType == QuestionType.word &&
              q.targetItemIds.length == 1 &&
              SentenceSelector.analyzeQuestion(q, this).isComplete)
          .toList();
      final hasEligibleAtOwnLevel =
          registered.any((q) => q.sentenceLevel <= item.difficultyLevel);
      if (registered.isNotEmpty && hasEligibleAtOwnLevel) {
        result[item.itemId] = List.unmodifiable(registered);
      } else {
        final generated = WordQuestionGenerator.canGenerate(item) &&
                !ids.contains(WordQuestionGenerator.idFor(item.itemId))
            ? WordQuestionGenerator.generate(item)
            : null;
        final combined = [
          ...registered,
          if (generated != null) generated,
        ];
        if (combined.isNotEmpty) {
          result[item.itemId] = List.unmodifiable(combined);
        }
      }
    }
    return Map<String, List<Question>>.unmodifiable(result);
  }();

  /// その学習対象を含む（評価対象とする）問題の一覧。
  List<Question> questionsFor(String itemId) {
    return _questionsByItem[itemId] ?? const [];
  }

  static Map<String, List<Question>> _group(
    List<LearningItem> items,
    List<Question> questions,
  ) {
    final itemIds = items.map((e) => e.itemId).toSet();
    if (itemIds.length != items.length) {
      throw const FormatException('学習対象IDが重複しています');
    }
    final questionIds = <String>{};
    final grouped = <String, List<Question>>{};
    for (final q in questions) {
      if (!questionIds.add(q.questionId)) {
        throw FormatException('問題IDが重複しています: ${q.questionId}');
      }
      if (q.targetItemIds.isEmpty) {
        throw FormatException('学習対象のない問題です: ${q.questionId}');
      }
      for (final itemId in q.targetItemIds) {
        if (!itemIds.contains(itemId)) {
          throw FormatException('存在しない学習対象を参照しています: $itemId');
        }
        if ((q.targetWordForms[itemId] ?? const []).isEmpty) {
          throw FormatException('語形が登録されていません: ${q.questionId} / $itemId');
        }
        grouped.putIfAbsent(itemId, () => []).add(q);
      }
    }
    return {
      for (final entry in grouped.entries)
        entry.key: List.unmodifiable(entry.value),
    };
  }
}
