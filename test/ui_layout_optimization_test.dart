import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/reminder_settings_store.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/study_settings.dart';
import 'package:language_quest/screens/quick_review_screen.dart';
import 'package:language_quest/screens/study_screen.dart';
import 'package:language_quest/speech/speech_services.dart';
import 'package:language_quest/widgets/compact_buttons.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final now = DateTime.utc(2026, 6, 1, 12);

  ContentRepository buildSmallContent() {
    return ContentRepository(
      items: const [
        LearningItem(
          itemId: 'intro_ser',
          type: 'verb',
          word: 'ser',
          meaningJa: '〜である',
          difficultyLevel: 1,
          forms: ['soy', 'eres', 'es', 'somos', 'son', 'ser'],
        ),
        LearningItem(
          itemId: 'verb_tener',
          type: 'verb',
          word: 'tener',
          meaningJa: '持つ',
          difficultyLevel: 1,
          forms: ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen', 'tener'],
        ),
        LearningItem(
          itemId: 'noun_perro',
          type: 'noun',
          word: 'perro',
          meaningJa: '犬',
          difficultyLevel: 1,
          forms: ['perro', 'perros'],
        ),
        LearningItem(
          itemId: 'noun_casa',
          type: 'noun',
          word: 'casa',
          meaningJa: '家',
          difficultyLevel: 1,
          forms: ['casa', 'casas'],
        ),
      ],
      questions: [
        question(
          'q_ser_pl',
          ['intro_ser'],
          answer: 'Ellos son estudiantes.',
          level: 1,
        ),
      ],
    );
  }

  group('UI最適化・画面幅・文字拡大テスト', () {
    for (final size in [
      const Size(320, 640),
      const Size(360, 780),
      const Size(393, 852),
      const Size(412, 915),
    ]) {
      testWidgets(
        'ホーム画面・学習画面が ${size.width.toInt()}x${size.height.toInt()}（文字拡大1.3倍）で崩れない',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final content = buildSmallContent();
          final service = await ProgressService.load(
            InMemoryProgressStore(Progress(states: {
              'intro_ser': learnedState(
                'intro_ser',
                stage: 2,
                nextReviewAt: now.subtract(const Duration(minutes: 1)),
              ),
            })),
            clock: FakeClock(now).call,
            content: content,
          );

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.3),
              ),
              child: LanguageQuestApp(
                content: content,
                progressService: service,
                settingsService: StudySettingsService.inMemory(isMobile: true),
                random: Random(1),
                speech: fakeSpeech(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // 学習モードへ遷移して「覚えてる」「出題しない」の横並び・高さ48dp以上を確認
          await tester.tap(find.byKey(const Key('startLearnButton')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final knownRect =
              tester.getRect(find.byKey(const Key('learnMarkKnownButton')));
          final excludeRect =
              tester.getRect(find.byKey(const Key('learnExcludeButton')));
          expect((knownRect.top - excludeRect.top).abs(), lessThan(2.0));
          expect(knownRect.height, greaterThanOrEqualTo(48.0));
          expect(excludeRect.height, greaterThanOrEqualTo(48.0));
          expect((knownRect.width - excludeRect.width).abs(), lessThan(2.0));
        },
      );
    }

    testWidgets('入力式StudyScreen：回答確定でキーボードフォーカスが解除され、下部操作領域に1行ボタンが固定される',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'intro_ser': learnedState(
            'intro_ser',
            stage: 10,
            nextReviewAt: now.subtract(const Duration(minutes: 5)),
          ),
        })),
        clock: FakeClock(now).call,
        content: content,
      );
      final session = StudySession.dynamic(
        nextEntryProvider: (t, lastId) => SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: service.progress,
          now: t,
          random: Random(1),
          userPrefersTyping: true,
          lastQuestionId: lastId,
          scope: RetentionScope.longTermChallenge,
        ),
        progressService: service,
        nouns: content.nouns,
      );
      expect(session.isFinished, isFalse);

      await tester.pumpWidget(
        SpeechScope(
          services: fakeSpeech(),
          child: MaterialApp(
            home: StudyScreen(
              session: session,
              content: content,
              settingsService: StudySettingsService.inMemory(
                initial: const StudySettings(preferredMode: StudyMode.typing),
                isMobile: true,
              ),
              random: Random(1),
              scope: RetentionScope.longTermChallenge,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('answerInput')), 'invalid');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();

      // 入力欄からフォーカスが外れていること（ソフトキーボード自動閉じ）
      final tf = tester.widget<TextField>(find.byKey(const Key('answerInput')));
      expect(tf.focusNode!.hasFocus, isFalse);

      // 下部の確定ボタンと「覚えてる」「出題しない」行が画面内に収まっていること
      final confirmBtn = find.text('確定して次へ');
      expect(confirmBtn, findsOneWidget);
      final confirmRect = tester.getRect(confirmBtn);
      expect(confirmRect.bottom, lessThanOrEqualTo(780.0));
      expect(find.byType(KnownExcludeActionRow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QuickReviewScreen（入力式）で回答確定後に例外なくコンパクト表示される', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = buildSmallContent();
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'intro_ser': learnedState(
            'intro_ser',
            stage: 1,
            nextReviewAt: now.subtract(const Duration(minutes: 1)),
          ),
        })),
        clock: FakeClock(now).call,
        content: content,
      );

      await tester.pumpWidget(
        SpeechScope(
          services: fakeSpeech(),
          child: MaterialApp(
            home: QuickReviewScreen(
              content: content,
              progressService: service,
              studySettingsService: StudySettingsService.inMemory(
                initial: const StudySettings(preferredMode: StudyMode.typing),
                isMobile: true,
              ),
              reminderSettingsService: ReminderSettingsService.inMemory(),
              random: Random(1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('quickAnswerInput')), 'ser');
      await tester.tap(find.byKey(const Key('quickCheckButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quickConfirmButton')), findsOneWidget);
      expect(find.byType(KnownExcludeActionRow), findsOneWidget);
      final tf =
          tester.widget<TextField>(find.byKey(const Key('quickAnswerInput')));
      expect(tf.focusNode!.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('狭い画面幅（320x640・文字拡大1.3倍）でも Language Quest タイトルが1行表示される',
        (tester) async {
      const size = Size(320, 640);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = buildSmallContent();
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(now).call,
        content: content,
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(1.3),
          ),
          child: LanguageQuestApp(
            content: content,
            progressService: service,
            settingsService: StudySettingsService.inMemory(isMobile: true),
            random: Random(1),
            speech: fakeSpeech(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleFinder = find.byKey(const Key('appTitle'));
      expect(titleFinder, findsOneWidget);
      final fittedBox = tester.widget<FittedBox>(
        find.descendant(of: titleFinder, matching: find.byType(FittedBox)),
      );
      expect(fittedBox.fit, BoxFit.scaleDown);
      final titleText = tester.widget<Text>(
        find.descendant(of: titleFinder, matching: find.text('Language Quest')),
      );
      expect(titleText.maxLines, 1);
      expect(titleText.softWrap, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
