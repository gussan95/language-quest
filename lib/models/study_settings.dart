/// 学習モード（入力式／選択式）。
enum StudyMode {
  typing,
  choice;

  String get label => switch (this) {
        StudyMode.typing => '入力式',
        StudyMode.choice => '選択式',
      };

  static StudyMode? parse(Object? value) => switch (value) {
        'typing' => StudyMode.typing,
        'choice' => StudyMode.choice,
        _ => null,
      };
}

/// 学習モード等のユーザー設定（学習データの保存スキーマ v4 とは独立して保存する）。
class StudySettings {
  const StudySettings({
    this.preferredMode,
    this.autoAdvanceOnCorrect = false,
  });

  static const int currentVersion = 1;

  factory StudySettings.fromJson(Map<String, dynamic> json) {
    final auto = json['autoAdvanceOnCorrect'];
    return StudySettings(
      preferredMode: StudyMode.parse(json['preferredMode']),
      autoAdvanceOnCorrect: auto is bool ? auto : false,
    );
  }

  /// ユーザーが明示的に選択したモード（null の場合は端末種別に応じた初期値を使用）。
  final StudyMode? preferredMode;

  /// 選択式モードで全問正解時に短時間の表示後、自動で次の問題へ進むか。
  final bool autoAdvanceOnCorrect;

  /// 現在の環境で有効な学習モード。
  StudyMode resolvedMode({required bool isMobile}) =>
      preferredMode ?? (isMobile ? StudyMode.choice : StudyMode.typing);

  StudySettings copyWith({
    StudyMode? Function()? preferredMode,
    bool? autoAdvanceOnCorrect,
  }) {
    return StudySettings(
      preferredMode:
          preferredMode != null ? preferredMode() : this.preferredMode,
      autoAdvanceOnCorrect: autoAdvanceOnCorrect ?? this.autoAdvanceOnCorrect,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'version': currentVersion,
      'preferredMode': preferredMode?.name,
      'autoAdvanceOnCorrect': autoAdvanceOnCorrect,
    };
  }
}
