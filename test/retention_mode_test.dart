import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/srs_rules.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/study_settings.dart';

import 'fake_speech.dart';
import 'helpers.dart';

void main() {
  final t0 = DateTime.utc(2026, 6, 1, 12);

  ContentRepository buildRetentionContent() {
    const querer = LearningItem(
      itemId: 'verb_querer',
      type: 'verb',
      word: 'querer',
      meaningJa: '欲しい',
      forms: ['quiero', 'quieres', 'quiere', 'queremos', 'quieren', 'querer'],
    );
    const cafe = LearningItem(
      itemId: 'noun_cafe',
      type: 'noun',
      word: 'café',
      meaningJa: 'コーヒー',
      forms: ['café'],
      gender: null,
    );
    const te = LearningItem(
      itemId: 'noun_te',
      type: 'noun',
      word: 'té',
      meaningJa: 'お茶',
      forms: ['té'],
    );
    return ContentRepository(
      items: const [querer, cafe, te],
      questions: const [
        Question(
          questionId: 'q_sentence',
          promptJa: '問題文_q_sentence',
          answerEs: 'Quiero café.',
          explanationJa: '解説_q_sentence',
          targetItemIds: ['verb_querer', 'noun_cafe'],
          targetWordForms: {
            'verb_querer': ['quiero'],
            'noun_cafe': ['café'],
          },
          sentenceLevel: 1,
          questionType: QuestionType.sentence,
        ),
      ],
    );
  }

  group('段階別出題・長期段階入力強制・降格復帰・誤答語のみ降格', () {
    test('15段階間隔の定数定義と段階分類（短期1〜4・中期5〜8・長期9〜15）が正確', () {
      expect(SrsRules.stageIntervals, const [
        Duration(seconds: 15),
        Duration(seconds: 30),
        Duration(minutes: 1),
        Duration(minutes: 3),
        Duration(minutes: 10),
        Duration(minutes: 30),
        Duration(hours: 1),
        Duration(hours: 3),
        Duration(hours: 8),
        Duration(days: 1),
        Duration(days: 3),
        Duration(days: 7),
        Duration(days: 14),
        Duration(days: 30),
        Duration(days: 90),
      ]);
      expect(SrsRules.tierForStage(0), RetentionTier.shortTerm);
      expect(SrsRules.tierForStage(3), RetentionTier.shortTerm);
      expect(SrsRules.tierForStage(4), RetentionTier.midTerm);
      expect(SrsRules.tierForStage(7), RetentionTier.midTerm);
      expect(SrsRules.tierForStage(8), RetentionTier.longTerm);
      expect(SrsRules.tierForStage(14), RetentionTier.longTerm);
    });

    test('段階9以上は入力強制され、選択式への切替ができず、フォールバック単語問題でも入力強制が維持される', () async {
      final content = buildRetentionContent();
      // verb_querer は段階9（入力強制）、noun_cafe は段階2（文章未解放）のため文章不可→単語問題へフォールバック
      final progress = Progress(states: {
        'verb_querer': learnedState('verb_querer', stage: 8, nextReviewAt: t0),
        'noun_cafe': learnedState('noun_cafe',
            stage: 1, nextReviewAt: t0.add(const Duration(days: 1))),
      });
      final service = await ProgressService.load(
        InMemoryProgressStore(progress),
        clock: FakeClock(t0).call,
        content: content,
      );

      final session = StudySession.dynamic(
        nextEntryProvider: (now, last) => SessionBuilder.pickNextRetentionEntry(
          content: content,
          progress: service.progress,
          now: now,
          random: Random(1),
          userPrefersTyping: false,
          lastQuestionId: last,
        ),
        progressService: service,
      );
      expect(session.current.forceTyping, isTrue);
      expect(session.current.question.questionType.name, 'word');
    });

    testWidgets('段階9以上では入力強制UIになり切替不可。段階9誤答→段階8降格・15秒後に選択式へ復帰し段階8（3時間）で確定',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = buildRetentionContent();
      final clock = FakeClock(t0);
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(
          states: {
            // 未明示の他形態は将来期限にし、対象形態 verb_querer::present_1sg のみを期限到来にする
            'verb_querer': learnedState('verb_querer',
                stage: 8, nextReviewAt: clock.now.add(const Duration(days: 10))),
            'noun_cafe': learnedState('noun_cafe',
                stage: 10,
                nextReviewAt: clock.now.add(const Duration(days: 10))),
          },
          formStates: {
            'verb_querer::present_1sg': learnedState(
              'verb_querer::present_1sg',
              stage: 8,
              nextReviewAt: clock.now,
            ),
            'noun_cafe::base': learnedState(
              'noun_cafe::base',
              stage: 10,
              nextReviewAt: clock.now.add(const Duration(days: 10)),
            ),
          },
        )),
        clock: clock.call,
        content: content,
      );

      // ユーザー設定は選択式（スマホ初期設定）でも、段階9では入力欄が強制表示され切替ボタンは出ない
      final settings = StudySettingsService.inMemory(isMobile: true);
      expect(settings.mode, StudyMode.choice);

      await tester.pumpWidget(LanguageQuestApp(
        content: content,
        progressService: service,
        settingsService: settings,
        random: Random(1),
        speech: fakeSpeech(),
      ));
      // 段階9（長期記憶チャレンジ）は分離されたチャレンジカードから開始する
      final challengeBtn = find.byKey(const Key('startChallengeButton'));
      await tester.ensureVisible(challengeBtn);
      await tester.pumpAndSettle();
      await tester.tap(challengeBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('answerInput')), findsOneWidget);
      expect(find.byKey(const Key('typingForcedBadge')), findsOneWidget);
      expect(find.byKey(const Key('studyModeToggle')), findsNothing);
      expect(find.byKey(const Key('choiceOption_0')), findsNothing);
      expect(tester.takeException(), isNull);

      // あえて誤答する（noun_cafe は合っていて verb_querer だけ間違える）
      await tester.enterText(
          find.byKey(const Key('answerInput')), 'tengo café');
      await tester.tap(find.text('解答を確認'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();

      // 形態別SRS：回答した verb_querer::present_1sg が段階9→8へ降格（15秒後再出題）。
      // 未回答の他形態は段階9のまま将来の期限を持つため、最小段階サマリーも段階8（stage 7）を反映する。
      expect(service.formStateFor('verb_querer::present_1sg').reviewStage, 7);
      expect(
          service.formStateFor('verb_querer::present_1sg').inImmediateQueue,
          isFalse);
      expect(service.formStateFor('verb_querer::present_1sg').nextReviewAt,
          clock.now.add(const Duration(seconds: 15)));
      expect(service.stateFor('noun_cafe').reviewStage, 10);

      // 直後は同じ問題が繰り返されず完了画面になり、14秒時点ではまだ0語のまま
      expect(find.byKey(const Key('allReviewsCompletedCard')), findsOneWidget);
      clock.advance(const Duration(seconds: 14));
      await tester.tap(find.byKey(const Key('backToHomeButton')));
      await tester.pumpAndSettle();
      expect(find.text('復習を開始する（0単語・0形態）'), findsOneWidget);

      // さらに1秒（計15秒）経過させホームの更新タイマーを発火させると、段階8に下がったため通常定着・選択式に戻っている！
      clock.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('復習を開始する（1単語・1形態）'), findsOneWidget);
      final retentionBtn = find.byKey(const Key('startRetentionButton'));
      await tester.ensureVisible(retentionBtn);
      await tester.pumpAndSettle();
      await tester.tap(retentionBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('typingForcedBadge')), findsNothing);
      expect(find.byKey(const Key('studyModeToggle')), findsOneWidget);
      expect(find.byKey(const Key('answerInput')), findsNothing);
      expect(find.byKey(const Key('choiceConstructionArea')), findsOneWidget);

      // 段階8の再確認に正解すると、すぐ段階9へ戻らず段階8本来の3時間後に予約される
      final answeredAt = clock.now;
      final afterReconfirm = SrsRules.applyAnswer(
        service.stateFor('verb_querer'),
        correct: true,
        answeredAt: answeredAt,
        answeredByChoice: true,
      );
      expect(afterReconfirm.reviewStage, 7);
      expect(afterReconfirm.nextReviewAt,
          answeredAt.add(const Duration(hours: 3)));
    });

    test('入力式設定では段階8以下でも入力式で出題され、段階9+が選択式文正解に含まれても昇格しない', () async {
      final content = buildRetentionContent();
      final clock = FakeClock(t0);
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          // verb_querer は段階5（中期・選択式が出得る）、noun_cafe は段階10（長期・期限到来）
          'verb_querer':
              learnedState('verb_querer', stage: 4, nextReviewAt: clock.now),
          'noun_cafe':
              learnedState('noun_cafe', stage: 9, nextReviewAt: clock.now),
        })),
        clock: clock.call,
        content: content,
      );

      final qSentence = content.questions.single;
      final session = StudySession(
        entries: [
          SessionEntry(
            question: qSentence,
            reason: EntryReason.due,
            anchorItemId: 'verb_querer',
            evaluatedItemIds: const ['verb_querer', 'noun_cafe'],
            forceTyping: false,
          ),
        ],
        progressService: service,
        nouns: content.nouns,
      );
      session.check('Quiero café.');
      await session.confirm(answeredByChoice: true);

      // 形態別SRS: 回答した verb_querer::present_1sg のみ段階5→6（stage 5）へ昇格し、
      // 未回答の他形態は段階5（stage 4）維持のため親サマリーは段階5（stage 4）。
      // 段階10の noun_cafe は選択式正解だけでは昇格しない（stage 9維持）。
      expect(service.formStateFor('verb_querer::present_1sg').reviewStage, 5);
      expect(service.formStateFor('verb_querer::present_2sg').reviewStage, 4);
      expect(service.stateFor('verb_querer').reviewStage, 4);
      expect(service.stateFor('noun_cafe').reviewStage, 9);
    });
  });

  group('ホーム・単語一覧のAndroid画面幅（390x844）レイアウトと％廃止確認', () {
    testWidgets('ホーム画面・単語一覧で文字溢れせず、個々の単語の習熟度％や単語数選択が存在しない', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = buildRetentionContent();
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'verb_querer':
              learnedState('verb_querer', stage: 6, nextReviewAt: t0),
          'noun_cafe': readyForReviewState('noun_cafe'),
        })),
        clock: FakeClock(t0).call,
        content: content,
      );

      await tester.pumpWidget(LanguageQuestApp(
        content: content,
        progressService: service,
        settingsService: StudySettingsService.inMemory(isMobile: true),
        random: Random(1),
        speech: fakeSpeech(),
      ));

      expect(find.text('学習モード'), findsOneWidget);
      expect(find.text('定着モード'), findsOneWidget);
      expect(find.text('長期記憶チャレンジ'), findsOneWidget);
      // verb_querer(6形態) + noun_cafe(1形態) = 2単語・7形態
      expect(find.text('復習を開始する（2単語・7形態）'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wordListButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('定着段階：7 / 15'), findsOneWidget);
      expect(find.textContaining('初回復習待ち'), findsWidgets);
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('％'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
