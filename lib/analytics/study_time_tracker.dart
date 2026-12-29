import 'analytics_models.dart';

/// アクティブ学習時間を計測するトラッカー。
///
/// - 学習モード・定着モード・長期記憶チャレンジ・クイック復習のみ計測する。
/// - ホーム画面放置・アプリバックグラウンド・画面消灯・通信待ちは計測外。
/// - 既定では 120 秒間操作がない場合に計測を自動一時停止する。
class StudyTimeTracker {
  StudyTimeTracker({
    this.idleTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration idleTimeout;
  final DateTime Function() _clock;

  AnalyticsMode? _activeMode;
  String? _deviceId;
  DateTime? _segmentStart;
  DateTime? _lastInteraction;
  bool _inBackground = false;
  DateTime? _questionShownAt;

  bool get isTracking =>
      _activeMode != null && _segmentStart != null && !_inBackground;

  /// アクティブな学習画面を開いたときに呼ぶ。
  void startSession({
    required AnalyticsMode mode,
    required String deviceId,
    DateTime? at,
  }) {
    final now = at ?? _clock();
    _activeMode = mode;
    _deviceId = deviceId;
    _inBackground = false;
    _segmentStart = now;
    _lastInteraction = now;
    _questionShownAt = now;
  }

  /// 問題が画面に表示された時刻を記録する（回答所要時間の算出用）。
  void markQuestionShown([DateTime? at]) {
    final now = at ?? _clock();
    _questionShownAt = now;
    markInteraction(now);
  }

  /// 問題表示からの経過ミリ秒を返す（未記録なら null）。
  int? elapsedResponseMs([DateTime? at]) {
    final shown = _questionShownAt;
    if (shown == null) return null;
    final now = at ?? _clock();
    final ms = now.difference(shown).inMilliseconds;
    if (ms < 0) return null;
    // 10分超の放置は回答時間として異常値扱いし null（未計測）にする
    if (ms > const Duration(minutes: 10).inMilliseconds) {
      return null;
    }
    return ms;
  }

  /// ユーザー操作（タップ・入力・確認など）があったときに呼ぶ。
  /// アイドルタイムアウトを超えていた場合は前区間を閉じて新区間を開始する。
  StudyTimeSpan? markInteraction([DateTime? at]) {
    final now = at ?? _clock();
    if (_activeMode == null || _deviceId == null || _inBackground) {
      return null;
    }
    StudyTimeSpan? closed;
    final last = _lastInteraction;
    final start = _segmentStart;
    if (last != null && start != null && now.difference(last) > idleTimeout) {
      final cappedEnd = last.add(idleTimeout);
      if (cappedEnd.isAfter(start)) {
        closed = StudyTimeSpan(
          startAt: start,
          endAt: cappedEnd,
          deviceId: _deviceId!,
          mode: _activeMode!,
        );
      }
      _segmentStart = now;
    } else if (start == null) {
      _segmentStart = now;
    }
    _lastInteraction = now;
    return closed;
  }

  /// アプリがバックグラウンド・画面消灯に移ったときに計測を一時停止し、確定区間を返す。
  StudyTimeSpan? pause([DateTime? at]) {
    if (_inBackground) return null;
    final span = _flushCurrentSegment(at ?? _clock());
    _inBackground = true;
    return span;
  }

  /// フォアグラウンド復帰時に計測を再開する。
  void resume([DateTime? at]) {
    if (_activeMode == null) return;
    final now = at ?? _clock();
    _inBackground = false;
    _segmentStart = now;
    _lastInteraction = now;
  }

  /// 学習画面を閉じたときに計測を終了し、確定区間を返す。
  StudyTimeSpan? stopSession([DateTime? at]) {
    final span = _flushCurrentSegment(at ?? _clock());
    _activeMode = null;
    _deviceId = null;
    _inBackground = false;
    _questionShownAt = null;
    _lastInteraction = null;
    return span;
  }

  StudyTimeSpan? _flushCurrentSegment(DateTime now) {
    final mode = _activeMode;
    final device = _deviceId;
    final start = _segmentStart;
    final last = _lastInteraction;
    _segmentStart = null;
    if (mode == null || device == null || start == null || _inBackground) {
      return null;
    }
    final maxEnd = last != null ? last.add(idleTimeout) : now;
    final effectiveEnd = now.isBefore(maxEnd) ? now : maxEnd;
    if (!effectiveEnd.isAfter(start)) {
      return null;
    }
    return StudyTimeSpan(
      startAt: start,
      endAt: effectiveEnd,
      deviceId: device,
      mode: mode,
    );
  }
}
