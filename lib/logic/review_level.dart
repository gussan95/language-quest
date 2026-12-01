import 'dart:math' as math;

import '../models/memory_state.dart';
import 'srs_rules.dart';

/// 画面に表示する「定着段階」（1〜15）。
///
/// - 短期定着（段階 1〜4）：15秒 / 30秒 / 1分 / 3分
/// - 中期定着（段階 5〜8）：10分 / 30分 / 1時間 / 3時間
/// - 長期定着（段階 9〜15）：8時間 / 1日 / 3日 / 7日 / 14日 / 30日 / 90日
class ReviewLevel {
  ReviewLevel._();

  static int get max => SrsRules.stageIntervals.length;

  /// 定着段階（1〜15）。未学習・SRS未開始の場合は 0。
  static int of(MemoryState s) {
    if (!s.isSrsStarted) {
      return 0;
    }
    if (s.reviewStage < 0) {
      return 1;
    }
    return math.min(s.reviewStage, SrsRules.lastStage) + 1;
  }

  /// 定着段階分類名（「短期定着」/「中期定着」/「長期定着」）。段階0なら空文字。
  static String tierLabel(int level) {
    if (level <= 0) {
      return '';
    }
    return SrsRules.tierForStage(math.min(level - 1, SrsRules.lastStage)).label;
  }

  /// 「15秒」「30秒」「1分」…「90日」
  static String intervalLabel(int level) {
    if (level <= 0) {
      return '未学習';
    }
    return formatDuration(
      SrsRules.stageIntervals[math.min(level - 1, SrsRules.lastStage)],
    );
  }

  /// 「段階3 / 15（1分）」など
  static String describe(int level) {
    if (level <= 0) {
      return '未学習';
    }
    return '段階$level / $max（${intervalLabel(level)}）';
  }

  /// 学習状態・即復習の印を含めた表示
  /// （例：「段階5 / 15（10分）・即復習」「初回復習待ち」「学習途中」）。
  static String describeState(MemoryState s, {bool inProgress = false}) {
    if (inProgress) {
      return '学習途中';
    }
    if (!s.learned) {
      return '未学習';
    }
    if (!s.srsStarted && !s.inImmediateQueue) {
      return '初回復習待ち';
    }
    final text = describe(of(s));
    return s.inImmediateQueue ? '$text・即復習' : text;
  }

  /// 次に出題されるまでの目安（存在しない段階や期限は出さない）
  static String remaining(
    MemoryState s,
    DateTime now, {
    bool inProgress = false,
  }) {
    if (inProgress) {
      return '学習モードで続きから再開できます';
    }
    if (!s.learned) {
      return 'まだ学習していません';
    }
    if (!s.srsStarted && !s.inImmediateQueue) {
      return '定着モードの初回復習でSRSを開始します';
    }
    if (s.inImmediateQueue) {
      return '次の復習で優先して出題';
    }
    final next = s.nextReviewAt;
    if (next == null || !next.isAfter(now)) {
      return '復習できます';
    }
    return 'あと${formatDuration(next.difference(now), roundUp: true)}で復習';
  }

  static String formatDuration(Duration d, {bool roundUp = false}) {
    int up(int total, int unit) =>
        roundUp ? (total + unit - 1) ~/ unit : total ~/ unit;
    if (d >= const Duration(days: 1)) {
      return '${roundUp ? up(d.inMinutes, 60 * 24) : d.inDays}日';
    }
    if (d >= const Duration(hours: 1)) {
      return '${roundUp ? up(d.inMinutes, 60) : d.inHours}時間';
    }
    if (d >= const Duration(minutes: 1)) {
      return '${roundUp ? up(d.inSeconds, 60) : d.inMinutes}分';
    }
    if (d <= Duration.zero) {
      return '0秒';
    }
    final secs =
        roundUp && d.inMilliseconds % 1000 != 0 ? d.inSeconds + 1 : d.inSeconds;
    return '$secs秒';
  }
}

/// 1つの単語の定着段階の変化（採点前 → 採点後）
class LevelChange {
  const LevelChange({
    required this.itemId,
    required this.before,
    required this.after,
    required this.correct,
    this.known = false,
    this.excluded = false,
    this.answeredByChoice = false,
  });

  final String itemId;
  final MemoryState before;
  final MemoryState after;
  final bool correct;

  /// 「覚えてる」で最大段階（段階15）にした
  final bool known;

  /// 「出題しない」に入れた
  final bool excluded;

  /// 選択式での回答だったか（段階9以上の昇格制御の解説表示に使用）
  final bool answeredByChoice;

  int get beforeLevel => ReviewLevel.of(before);

  int get afterLevel => ReviewLevel.of(after);

  /// 「段階2 → 段階3 / 15（1分）」「初回復習待ち → 段階1 / 15（15秒）」など
  String get summary {
    final String from;
    if (!before.learned) {
      from = '未学習';
    } else if (!before.srsStarted && !before.inImmediateQueue) {
      from = '初回復習待ち';
    } else {
      from = '段階$beforeLevel';
    }
    if (excluded) {
      return '$from → 出題しない（今後は出題しません）';
    }
    var text = '$from → ${ReviewLevel.describeState(after)}';
    if (known) {
      text += '　※覚えてる';
    } else if (!before.srsStarted && after.srsStarted) {
      text += '　※SRS開始';
    } else if (!correct && after.isSrsStarted) {
      text += '　※15秒後に再出題';
    } else if (correct && before.learned && before.inImmediateQueue) {
      text += '　※即復習クリア';
    } else if (correct &&
        answeredByChoice &&
        before.isSrsStarted &&
        beforeLevel >= SrsRules.typingRequiredMinStage + 1 &&
        beforeLevel == afterLevel &&
        !SrsRules.isMaxed(before)) {
      text += '　※長期段階は入力式正解で昇格';
    } else if (correct &&
        before.isSrsStarted &&
        before.reviewStage > 0 &&
        before.consecutiveCorrect == 0 &&
        beforeLevel == afterLevel &&
        !SrsRules.isMaxed(before)) {
      text += '　※再確認クリア';
    } else if (correct &&
        beforeLevel == afterLevel &&
        before.isSrsStarted &&
        !SrsRules.isMaxed(before)) {
      text += '　※復習期限前なので据え置き';
    }
    return text;
  }
}
