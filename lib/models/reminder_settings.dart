/// ユーザーの学習スタイル（復習の促し方）。
enum LearningCourse {
  relaxed(
    id: 'relaxed',
    title: 'のんびりコース',
    emoji: '🌱',
    tagline: '無理なく、自分のペースで。',
    description: '通知や自動ポップアップは行わず、開きたいときにアプリやウィジェットから復習できます。',
  ),
  standard(
    id: 'standard',
    title: '通常コース',
    emoji: '📚',
    tagline: '毎日の生活にスペイン語を。',
    description: '15分以上の復習周期に達した単語があるときに通知でお知らせします（おすすめ）。',
  ),
  effort(
    id: 'effort',
    title: '努力コース',
    emoji: '🔥',
    tagline: '効率よく記憶を定着させたい方へ。',
    description: '復習通知に加えて、条件を満たす場面では他のアプリの上にもクイック復習を自動表示します。',
  );

  const LearningCourse({
    required this.id,
    required this.title,
    required this.emoji,
    required this.tagline,
    required this.description,
  });

  final String id;
  final String title;
  final String emoji;
  final String tagline;
  final String description;

  bool get notificationsEnabled => this != LearningCourse.relaxed;

  bool get autoPopupEnabled => this == LearningCourse.effort;

  String get displayName => '$emoji $title';

  static LearningCourse fromId(String? raw) {
    for (final value in LearningCourse.values) {
      if (value.id == raw) {
        return value;
      }
    }
    return LearningCourse.relaxed;
  }
}

/// 通知・自動ポップアップの一時停止期間。
enum PauseDuration {
  minutes30('30分', Duration(minutes: 30)),
  hours1('1時間', Duration(hours: 1)),
  hours3('3時間', Duration(hours: 3)),
  restOfToday('今日いっぱい', null),
  untilManual('手動で再開するまで', null);

  const PauseDuration(this.label, this.duration);

  final String label;
  final Duration? duration;

  /// 指定時刻 [now] から見た停止終了日時を返す。手動再開までは null。
  DateTime? resolveUntil(DateTime now) {
    final fixed = duration;
    if (fixed != null) {
      return now.add(fixed);
    }
    if (this == PauseDuration.restOfToday) {
      final local = now.toLocal();
      return DateTime(local.year, local.month, local.day + 1);
    }
    return null;
  }
}

/// 通知・自動ポップアップを停止する時間帯（おやすみ時間）。
class QuietHours {
  const QuietHours({
    this.enabled = false,
    this.startMinutes = 23 * 60,
    this.endMinutes = 8 * 60,
  });

  static const int minutesPerDay = 24 * 60;

  final bool enabled;
  final int startMinutes;
  final int endMinutes;

  int get normalizedStart => _normalizeMinutes(startMinutes);

  int get normalizedEnd => _normalizeMinutes(endMinutes);

  static int _normalizeMinutes(int minutes) {
    final mod = minutes % minutesPerDay;
    return mod < 0 ? mod + minutesPerDay : mod;
  }

  String get rangeLabel =>
      '${formatMinutes(normalizedStart)}〜${isOvernight ? '翌' : ''}${formatMinutes(normalizedEnd)}';

  bool get isOvernight => normalizedStart > normalizedEnd;

  static String formatMinutes(int total) {
    final normalized = _normalizeMinutes(total);
    final h = (normalized ~/ 60).toString().padLeft(2, '0');
    final m = (normalized % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// [localTime] がおやすみ時間内にあるか。日付またぎ（例: 23:00〜翌08:00）対応。
  bool contains(DateTime localTime) {
    if (!enabled) {
      return false;
    }
    final start = normalizedStart;
    final end = normalizedEnd;
    if (start == end) {
      return false;
    }
    final t = localTime.hour * 60 + localTime.minute;
    if (start < end) {
      return t >= start && t < end;
    }
    return t >= start || t < end;
  }

  /// [localTime] がおやすみ時間内の場合、次に抜ける時刻を返す。範囲外なら null。
  DateTime? nextEndAfter(DateTime localTime) {
    if (!contains(localTime)) {
      return null;
    }
    final start = normalizedStart;
    final end = normalizedEnd;
    final t = localTime.hour * 60 + localTime.minute;
    final addDay = (start > end && t >= start) ? 1 : 0;
    return DateTime(
      localTime.year,
      localTime.month,
      localTime.day + addDay,
      end ~/ 60,
      end % 60,
    );
  }

  QuietHours copyWith({
    bool? enabled,
    int? startMinutes,
    int? endMinutes,
  }) {
    return QuietHours(
      enabled: enabled ?? this.enabled,
      startMinutes: startMinutes ?? this.startMinutes,
      endMinutes: endMinutes ?? this.endMinutes,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'startMinutes': normalizedStart,
        'endMinutes': normalizedEnd,
      };

  static QuietHours fromJson(Map<String, dynamic> json) {
    return QuietHours(
      enabled: json['enabled'] == true,
      startMinutes: (json['startMinutes'] as num?)?.toInt() ?? 23 * 60,
      endMinutes: (json['endMinutes'] as num?)?.toInt() ?? 8 * 60,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QuietHours &&
          enabled == other.enabled &&
          normalizedStart == other.normalizedStart &&
          normalizedEnd == other.normalizedEnd;

  @override
  int get hashCode => Object.hash(enabled, normalizedStart, normalizedEnd);
}

/// 学習コース・復習通知・一時停止・おやすみ時間の設定。
///
/// 既存の学習データ（Progress v5）とは独立して保存・管理し、
/// 既存ユーザーのアップデート時に同意なく通知や自動ポップアップが有効化されないよう
/// 未選択時の既定は [LearningCourse.relaxed] とする。
class ReminderSettings {
  const ReminderSettings({
    this.course = LearningCourse.relaxed,
    this.courseSelected = false,
    this.pauseUntil,
    this.pausedIndefinitely = false,
    this.quietHours = const QuietHours(),
    this.lastActivePromptAt,
    this.widgetPromptDismissed = false,
  });

  static const int currentSchemaVersion = 1;

  final LearningCourse course;
  final bool courseSelected;
  final DateTime? pauseUntil;
  final bool pausedIndefinitely;
  final QuietHours quietHours;
  final DateTime? lastActivePromptAt;
  final bool widgetPromptDismissed;

  bool isPausedAt(DateTime now) {
    if (pausedIndefinitely) {
      return true;
    }
    final until = pauseUntil;
    if (until == null) {
      return false;
    }
    return now.isBefore(until);
  }

  ReminderSettings copyWith({
    LearningCourse? course,
    bool? courseSelected,
    DateTime? Function()? pauseUntil,
    bool? pausedIndefinitely,
    QuietHours? quietHours,
    DateTime? Function()? lastActivePromptAt,
    bool? widgetPromptDismissed,
  }) {
    return ReminderSettings(
      course: course ?? this.course,
      courseSelected: courseSelected ?? this.courseSelected,
      pauseUntil: pauseUntil != null ? pauseUntil() : this.pauseUntil,
      pausedIndefinitely: pausedIndefinitely ?? this.pausedIndefinitely,
      quietHours: quietHours ?? this.quietHours,
      lastActivePromptAt: lastActivePromptAt != null
          ? lastActivePromptAt()
          : this.lastActivePromptAt,
      widgetPromptDismissed:
          widgetPromptDismissed ?? this.widgetPromptDismissed,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': currentSchemaVersion,
        'course': course.id,
        'courseSelected': courseSelected,
        'pauseUntil': pauseUntil?.toUtc().toIso8601String(),
        'pausedIndefinitely': pausedIndefinitely,
        'quietHours': quietHours.toJson(),
        'lastActivePromptAt': lastActivePromptAt?.toUtc().toIso8601String(),
        'widgetPromptDismissed': widgetPromptDismissed,
      };

  static ReminderSettings fromJson(Map<String, dynamic> json) {
    final quietRaw = json['quietHours'];
    return ReminderSettings(
      course: LearningCourse.fromId(json['course'] as String?),
      courseSelected: json['courseSelected'] == true,
      pauseUntil: _parseDateTime(json['pauseUntil']),
      pausedIndefinitely: json['pausedIndefinitely'] == true,
      quietHours: quietRaw is Map<String, dynamic>
          ? QuietHours.fromJson(quietRaw)
          : const QuietHours(),
      lastActivePromptAt: _parseDateTime(json['lastActivePromptAt']),
      widgetPromptDismissed: json['widgetPromptDismissed'] == true,
    );
  }

  static DateTime? _parseDateTime(Object? raw) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw)?.toLocal();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderSettings &&
          course == other.course &&
          courseSelected == other.courseSelected &&
          pauseUntil == other.pauseUntil &&
          pausedIndefinitely == other.pausedIndefinitely &&
          quietHours == other.quietHours &&
          lastActivePromptAt == other.lastActivePromptAt &&
          widgetPromptDismissed == other.widgetPromptDismissed;

  @override
  int get hashCode => Object.hash(
        course,
        courseSelected,
        pauseUntil,
        pausedIndefinitely,
        quietHours,
        lastActivePromptAt,
        widgetPromptDismissed,
      );
}
