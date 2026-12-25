import 'dart:math';

import '../models/question.dart';
import 'answer_checker.dart';

/// 文字選択式の1文字分の選択肢スロット。
class LetterChoiceSlot {
  const LetterChoiceSlot({
    required this.targetChar,
    required this.options,
    required this.correctIndex,
  });

  /// 正解の文字（小文字・Unicode NFC 正規化済み）
  final String targetChar;

  /// 重複しない4文字の選択肢
  final List<String> options;

  /// [options] 内の正解インデックス（0〜3）
  final int correctIndex;
}

/// 1問分の文字選択式プラン（回答途中で再生成せず固定して使用する）。
class LetterChoicePlan {
  const LetterChoicePlan({
    required this.targetText,
    required this.slots,
    required this.charSlotIndices,
  });

  /// 正規化済み正解文字列（句点除去済み）
  final String targetText;

  /// 選択対象となる文字スロット（空白や記号は含まない）
  final List<LetterChoiceSlot> slots;

  /// [targetText] の各文字が [slots] の何番目か（空白・記号などは null）
  final List<int?> charSlotIndices;

  int get slotCount => slots.length;

  /// 選択された文字リストから回答文字列を再構築する。
  String assemble(List<String?> chosen) {
    final buf = StringBuffer();
    final chars = targetText.runes.toList(growable: false);
    for (var i = 0; i < chars.length; i++) {
      final slotIdx = charSlotIndices[i];
      if (slotIdx == null) {
        buf.write(String.fromCharCode(chars[i]));
      } else if (slotIdx < chosen.length && chosen[slotIdx] != null) {
        buf.write(chosen[slotIdx]);
      } else {
        buf.write('_');
      }
    }
    return buf.toString();
  }
}

/// 1文字ずつ4択でスペイン語を組み立てる文字選択式の問題ビルダー。
///
/// - 正解文字を必ず含み、重複しない4文字を生成する。
/// - n/ñ、a/á、e/é など混同しやすい文字を優先的に混ぜる（特殊文字の有無がヒントになりにくいよう、
///   通常文字のときもアクセント文字や ñ を適切に混ぜる）。
/// - スペイン語で使用しない文字・不自然な記号は含めない。
class LetterChoiceBuilder {
  LetterChoiceBuilder._();

  static const List<String> _spanishAlphabet = [
    'a',
    'b',
    'c',
    'd',
    'e',
    'f',
    'g',
    'h',
    'i',
    'j',
    'k',
    'l',
    'm',
    'n',
    'ñ',
    'o',
    'p',
    'q',
    'r',
    's',
    't',
    'u',
    'v',
    'w',
    'x',
    'y',
    'z',
    'á',
    'é',
    'í',
    'ó',
    'ú',
    'ü',
  ];

  static const Map<String, List<String>> _confusables = {
    'a': ['á', 'o', 'e'],
    'á': ['a', 'é', 'ó'],
    'e': ['é', 'a', 'i'],
    'é': ['e', 'í', 'á'],
    'i': ['í', 'e', 'y'],
    'í': ['i', 'é', 'ú'],
    'o': ['ó', 'a', 'u'],
    'ó': ['o', 'á', 'ú'],
    'u': ['ú', 'ü', 'o'],
    'ú': ['u', 'ü', 'ó'],
    'ü': ['u', 'ú', 'o'],
    'n': ['ñ', 'm', 'r'],
    'ñ': ['n', 'm', 'r'],
    'm': ['n', 'ñ', 'h'],
    'b': ['v', 'p', 'd'],
    'v': ['b', 'f', 'w'],
    'c': ['s', 'z', 'q'],
    's': ['c', 'z', 'x'],
    'z': ['s', 'c', 'x'],
    'g': ['j', 'c', 'q'],
    'j': ['g', 'h', 'y'],
    'l': ['r', 'i', 't'],
    'r': ['l', 'n', 'd'],
    'd': ['b', 't', 'p'],
    'p': ['b', 'd', 'q'],
    'q': ['p', 'g', 'c'],
    't': ['d', 'l', 'f'],
    'f': ['v', 't', 'p'],
    'h': ['j', 'n', 'b'],
    'y': ['i', 'j', 'l'],
    'k': ['c', 'q', 'h'],
    'w': ['v', 'u', 'm'],
    'x': ['s', 'z', 'c'],
  };

  static final RegExp _letterPattern = RegExp(r'\p{L}', unicode: true);

  /// 問題オブジェクトから対象テキストを取り出して文字選択プランを作る。
  static LetterChoicePlan buildForQuestion(
    Question question, {
    String? preferredSurface,
    required Random random,
  }) {
    final raw = (preferredSurface != null && preferredSurface.trim().isNotEmpty)
        ? preferredSurface
        : question.answerEs;
    return build(raw, random: random);
  }

  /// [rawTarget] から安定した [LetterChoicePlan] を生成する。
  static LetterChoicePlan build(
    String rawTarget, {
    required Random random,
  }) {
    var normalized = AnswerChecker.normalizeUnicode(rawTarget)
        .trim()
        .replaceAll(RegExp(r'^[¡¿]+|[.!?]+$'), '')
        .trim()
        .toLowerCase();
    if (normalized.isEmpty) {
      normalized = rawTarget.trim().toLowerCase();
    }

    final slots = <LetterChoiceSlot>[];
    final mapping = <int?>[];

    for (final rune in normalized.runes) {
      final ch = String.fromCharCode(rune);
      if (_letterPattern.hasMatch(ch)) {
        mapping.add(slots.length);
        slots.add(_buildSlot(ch, random));
      } else {
        mapping.add(null);
      }
    }

    return LetterChoicePlan(
      targetText: normalized,
      slots: List.unmodifiable(slots),
      charSlotIndices: List.unmodifiable(mapping),
    );
  }

  static LetterChoiceSlot _buildSlot(String target, Random random) {
    final chosen = <String>{target};
    final confusablePool = List<String>.of(_confusables[target] ?? const []);
    // 1つ目の混同文字（特に n/ñ、母音/アクセント母音）は高確率で採用しつつ、
    // 常に先頭固定にはせずシャッフルで適度に変化させる
    if (confusablePool.isNotEmpty) {
      final first = confusablePool.removeAt(0);
      chosen.add(first);
      confusablePool.shuffle(random);
      for (final c in confusablePool) {
        if (chosen.length >= 3) break;
        chosen.add(c);
      }
    }

    final fillers = List<String>.of(_spanishAlphabet)..shuffle(random);
    for (final f in fillers) {
      if (chosen.length >= 4) break;
      chosen.add(f);
    }

    final options = chosen.toList()..shuffle(random);
    return LetterChoiceSlot(
      targetChar: target,
      options: List.unmodifiable(options),
      correctIndex: options.indexOf(target),
    );
  }
}
