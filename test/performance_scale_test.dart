import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/analytics/analytics_engine.dart';
import 'package:language_quest/analytics/analytics_models.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/models/memory_state.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/sync/sync_models.dart';

void main() {
  late ContentRepository content;
  final now = DateTime.utc(2026, 12, 27, 12, 0);

  setUpAll(() {
    content = ContentRepository.fromJsonStrings(
      itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
      questionsJson:
          File(ContentRepository.questionsAssetPath).readAsStringSync(),
    );
  });

  group('大規模語彙（550〜10,000語）・大量履歴（1,000〜100,000件）パフォーマンステスト', () {
    test('チャンク分割サイズ上限（Firestore 1 MiB 未満）と容量試算', () {
      for (final wordCount in [550, 1000, 2000, 5000, 10000]) {
        final formStates = <String, MemoryState>{};
        final states = <String, MemoryState>{};
        for (var i = 0; i < wordCount; i++) {
          final wid = 'sim_w_$i';
          states[wid] = MemoryState(
            itemId: wid,
            level: 3,
            lastAnsweredAt: now,
            nextReviewAt: now.add(const Duration(days: 1)),
            correctCount: 10,
            incorrectCount: 2,
            learned: true,
            reviewStage: 9,
            srsStarted: true,
          );
          for (var f = 0; f < 3; f++) {
            final fid = '$wid::f$f';
            formStates[fid] = MemoryState(
              itemId: fid,
              level: 3,
              lastAnsweredAt: now,
              nextReviewAt: now.add(const Duration(days: 1)),
              correctCount: 8,
              incorrectCount: 1,
              learned: true,
              reviewStage: 9,
              srsStarted: true,
            );
          }
        }
        final progress = Progress(states: states, formStates: formStates);
        final sw = Stopwatch()..start();
        final chunks = SyncChunker.splitProgress(progress);
        sw.stop();

        var maxChunkBytes = 0;
        var totalBytes = 0;
        for (final entry in chunks.entries) {
          final bytes = utf8.encode(jsonEncode({
            'schemaVersion': SyncSchemaVersion.current,
            'revision': 1,
            'updatedAt': now.toIso8601String(),
            'entries': entry.value,
          })).length;
          totalBytes += bytes;
          if (bytes > maxChunkBytes) maxChunkBytes = bytes;
        }
        // ignore: avoid_print
        print(
          '[SCALE] words=$wordCount forms=${formStates.length} '
          'chunks=${chunks.length} totalKB=${(totalBytes / 1024).toStringAsFixed(1)} '
          'maxChunkKB=${(maxChunkBytes / 1024).toStringAsFixed(1)} splitMs=${sw.elapsedMilliseconds}',
        );
        expect(
          maxChunkBytes,
          lessThan(SyncSchemaVersion.firestoreMaxDocumentBytes),
          reason: '$wordCount words chunk exceeded 1 MiB',
        );
      }
    });

    test('回答履歴 1,000 / 10,000 / 100,000 件の集計性能', () {
      for (final count in [1000, 10000, 100000]) {
        final events = List<StudyEvent>.generate(count, (i) {
          return StudyEvent(
            eventId: 'sim_ev_$i',
            answeredAt: now.subtract(Duration(seconds: i * 10)),
            deviceId: 'sim_dev',
            mode: AnalyticsMode.retention,
            questionId: 'q_${i % 200}',
            anchorItemId: 'noun_perro',
            answerFormat: AnalyticsAnswerFormat.wordTyping,
            correct: i % 5 != 0,
            stageBefore: i % 15,
            wasDue: i % 3 != 0,
          );
        });
        final snap = AnalyticsSnapshot(events: events);
        final sw = Stopwatch()..start();
        final report = AnalyticsEngine.buildReport(
          content: content,
          progress: Progress.empty,
          snapshot: snap,
          now: now,
          period: AnalyticsPeriod.all,
        );
        sw.stop();
        // ignore: avoid_print
        print(
          '[ANALYTICS] events=$count answered=${report.answeredCount} '
          'buildReportMs=${sw.elapsedMilliseconds}',
        );
        expect(report.answeredCount, count);
      }
    });
  });
}
