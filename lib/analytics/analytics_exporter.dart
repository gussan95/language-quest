import 'dart:convert';

import 'analytics_engine.dart';
import 'analytics_models.dart';

/// 学習分析専用エクスポート（既存のバックアップ／復元 JSON とは明確に区別する）。
/// 認証情報・秘密情報は一切含めない。
class AnalyticsExporter {
  AnalyticsExporter._();

  static const String exportType = 'language_quest_analytics';
  static const int exportVersion = 1;

  static String defaultFileName(DateTime at, {required String extension}) {
    final l = at.toLocal();
    String p2(int n) => n.toString().padLeft(2, '0');
    return 'language_quest_analytics_'
        '${l.year}${p2(l.month)}${p2(l.day)}_'
        '${p2(l.hour)}${p2(l.minute)}${p2(l.second)}.$extension';
  }

  /// 分析データを構造化 JSON として出力する。
  static String toJsonString({
    required AnalyticsSnapshot snapshot,
    required AnalyticsReport report,
    required DateTime exportedAt,
  }) {
    final payload = {
      'type': exportType,
      'exportVersion': exportVersion,
      'exportedAt': exportedAt.toUtc().toIso8601String(),
      'period': report.period.name,
      'dailyStats': [
        for (final row in report.historySeries)
          {
            'date': row.label,
            'studySeconds': row.studySeconds,
            'answeredCount': row.answeredCount,
            'correctCount': row.correctCount,
            'accuracy': row.accuracy,
            'newWordsCompleted': row.newWordsCompleted,
            'newFormsCompleted': row.newFormsCompleted,
            'longTermReachedForms': row.longTermReachedForms,
          },
      ],
      'formStats': [
        for (final row in report.allFormStats)
          {
            'formId': row.formId,
            'itemId': row.itemId,
            'answeredCount': row.answeredCount,
            'correctCount': row.correctCount,
            'incorrectCount': row.incorrectCount,
            'accuracy': row.accuracy,
            'stage': row.currentStage,
          },
      ],
      'srsIntervalStats': [
        for (final s in report.srsStageStats)
          {
            'stage': s.stageNumber,
            'intervalLabel': s.intervalLabel,
            'dueAnswered': s.dueAnswered,
            'dueCorrect': s.dueCorrect,
            'dueAccuracy': s.dueAccuracy,
            'earlyAnswered': s.earlyAnswered,
            'earlyCorrect': s.earlyCorrect,
            'earlyAccuracy': s.earlyAccuracy,
            'avgElapsedSec': s.avgElapsedSec,
            'medianElapsedSec': s.medianElapsedSec,
            'isReferenceOnly': s.isReferenceOnly,
          },
      ],
      'formatStats': [
        for (final f in report.formatStats)
          {
            'format': f.format.name,
            'label': f.format.labelJa,
            'answeredCount': f.answeredCount,
            'correctCount': f.correctCount,
            'accuracy': f.accuracy,
            'avgResponseTimeMs': f.avgResponseTimeMs,
          },
      ],
      'errorCategoryStats': [
        for (final e in report.errorCategoryStats)
          {
            'category': e.category.name,
            'label': e.category.labelJa,
            'count': e.count,
          },
      ],
      'events': [for (final ev in snapshot.events) ev.toJson()],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 分析データを CSV 形式で出力する（セクション区切り付き UTF-8 CSV）。
  static String toCsvString({
    required AnalyticsSnapshot snapshot,
    required AnalyticsReport report,
  }) {
    final buf = StringBuffer();
    String esc(Object? v) {
      final s = v?.toString() ?? '';
      if (s.contains(',') || s.contains('"') || s.contains('\n')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    // 1. 日別学習実績
    buf.writeln('# daily_stats');
    buf.writeln(
      'date,study_seconds,answered_count,correct_count,accuracy,new_words_completed,new_forms_completed,long_term_reached',
    );
    for (final row in report.historySeries) {
      buf.writeln([
        esc(row.label),
        row.studySeconds,
        row.answeredCount,
        row.correctCount,
        row.accuracy?.toStringAsFixed(4) ?? '',
        row.newWordsCompleted,
        row.newFormsCompleted,
        row.longTermReachedForms,
      ].join(','));
    }

    // 2. 形態別正答率
    buf.writeln();
    buf.writeln('# form_stats');
    buf.writeln('form_id,item_id,answered_count,correct_count,incorrect_count,accuracy,stage');
    for (final row in report.allFormStats) {
      buf.writeln([
        esc(row.formId),
        esc(row.itemId),
        row.answeredCount,
        row.correctCount,
        row.incorrectCount,
        row.accuracy?.toStringAsFixed(4) ?? '',
        row.currentStage,
      ].join(','));
    }

    // 3. SRS 段階別正答率
    buf.writeln();
    buf.writeln('# srs_interval_stats');
    buf.writeln(
      'stage,interval_label,due_answered,due_correct,due_accuracy,early_answered,early_correct,early_accuracy,avg_elapsed_sec,median_elapsed_sec,reference_only',
    );
    for (final s in report.srsStageStats) {
      buf.writeln([
        s.stageNumber,
        esc(s.intervalLabel),
        s.dueAnswered,
        s.dueCorrect,
        s.dueAccuracy?.toStringAsFixed(4) ?? '',
        s.earlyAnswered,
        s.earlyCorrect,
        s.earlyAccuracy?.toStringAsFixed(4) ?? '',
        s.avgElapsedSec?.toStringAsFixed(1) ?? '',
        s.medianElapsedSec?.toStringAsFixed(1) ?? '',
        s.isReferenceOnly,
      ].join(','));
    }

    // 4. 回答形式別正答率
    buf.writeln();
    buf.writeln('# format_stats');
    buf.writeln('format,answered_count,correct_count,accuracy,avg_response_ms');
    for (final f in report.formatStats) {
      buf.writeln([
        esc(f.format.name),
        f.answeredCount,
        f.correctCount,
        f.accuracy?.toStringAsFixed(4) ?? '',
        f.avgResponseTimeMs?.toStringAsFixed(1) ?? '',
      ].join(','));
    }

    // 5. 誤答分類別集計
    buf.writeln();
    buf.writeln('# error_category_stats');
    buf.writeln('category,label,count');
    for (final e in report.errorCategoryStats) {
      buf.writeln([esc(e.category.name), esc(e.category.labelJa), e.count].join(','));
    }

    // 6. 回答履歴
    buf.writeln();
    buf.writeln('# study_events');
    buf.writeln(
      'event_id,answered_at,device_id,mode,question_id,anchor_item_id,format,correct,stage_before,stage_after,was_due,is_first_review,is_first_seen,response_ms,special_char_omitted',
    );
    for (final ev in snapshot.events) {
      buf.writeln([
        esc(ev.eventId),
        esc(ev.answeredAt.toUtc().toIso8601String()),
        esc(ev.deviceId),
        esc(ev.mode.name),
        esc(ev.questionId),
        esc(ev.anchorItemId),
        esc(ev.answerFormat.name),
        ev.correct,
        ev.stageBefore ?? '',
        ev.stageAfter ?? '',
        ev.wasDue ?? '',
        ev.isFirstReview ?? '',
        ev.isFirstSeenQuestion ?? '',
        ev.responseTimeMs ?? '',
        ev.specialCharOmitted,
      ].join(','));
    }
    return buf.toString();
  }
}
