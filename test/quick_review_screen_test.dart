import 'dart:async';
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
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/models/reminder_settings.dart';
import 'package:language_quest/models/study_settings.dart';
import 'package:language_quest/reminder/reminder_bridge.dart';
import 'package:language_quest/reminder/reminder_models.dart';

import 'fake_speech.dart';
import 'helpers.dart';

class _LaunchableReminderBridge implements ReminderBridge {
  PendingLaunchAction? initialAction;
  int finishHostCalls = 0;
  final List<ReminderSyncPayload> syncedPayloads = [];
  final StreamController<PendingLaunchAction> _stream =
      StreamController<PendingLaunchAction>.broadcast();

  @override
  bool get isSupported => true;

  @override
  Stream<PendingLaunchAction> get launchActions => _stream.stream;

  void pushAction(PendingLaunchAction action) => _stream.add(action);

  @override
  Future<PendingLaunchAction?> consumeInitialLaunchAction() async {
    final a = initialAction;
    initialAction = null;
    return a;
  }

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async =>
      const ReminderPermissionStatus(
        isSupported: true,
        notificationsGranted: true,
        overlayGranted: true,
        canPinWidget: true,
      );

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> openNotificationSettings() async => true;

  @override
  Future<bool> openOverlayPermissionSettings() async => true;

  @override
  Future<bool> openExactAlarmSettings() async => true;

  @override
  Future<bool> requestPinWidget() async => true;

  @override
  Future<void> syncState(ReminderSyncPayload payload) async {
    syncedPayloads.add(payload);
  }

  @override
  Future<void> cancelNotification() async {}

  @override
  Future<void> setRuntimeFlags({
    bool? inAppStudyActive,
    bool? quickReviewOpen,
  }) async {}

  @override
  Future<void> finishQuickReviewHost() async {
    finishHostCalls++;
  }

  @override
  Future<int?> pullLastNativePromptAtMs() async => null;

  @override
  void dispose() {
    _stream.close();
  }
}

void main() {
  final content = ContentRepository(
    items: [
      item('quiero', forms: ['quiero']),
      item('agua', forms: ['agua']),
      item('pan', forms: ['pan']),
      item('sol', forms: ['sol']),
    ],
    questions: [
      const Question(
        questionId: 'q_word_quiero',
        promptJa: '問題文_q_word_quiero',
        answerEs: 'quiero',
        explanationJa: '解説_quiero',
        targetItemIds: ['quiero'],
        targetWordForms: {
          'quiero': ['quiero'],
        },
        questionType: QuestionType.word,
      ),
      const Question(
        questionId: 'q_word_agua',
        promptJa: '問題文_q_word_agua',
        answerEs: 'agua',
        explanationJa: '解説_agua',
        targetItemIds: ['agua'],
        targetWordForms: {
          'agua': ['agua'],
        },
        questionType: QuestionType.word,
      ),
      const Question(
        questionId: 'q_word_pan',
        promptJa: '問題文_q_word_pan',
        answerEs: 'pan',
        explanationJa: '解説_pan',
        targetItemIds: ['pan'],
        targetWordForms: {
          'pan': ['pan'],
        },
        questionType: QuestionType.word,
      ),
      // 未学習語 'sol' を含む文章問題
      question('q_sent_unlearned', ['quiero', 'sol'], answer: 'Quiero sol.'),
      // 既学習語のみの文章問題
      question('q_sent_ready', ['quiero', 'agua'], answer: 'Quiero agua.'),
    ],
  );

  Future<
      ({
        ProgressService progressService,
        ReminderSettingsService reminderService,
        _LaunchableReminderBridge bridge,
      })> pumpWithLaunch(
    WidgetTester tester, {
    required Progress initial,
    required FakeClock clock,
    StudyMode studyMode = StudyMode.choice,
    PendingLaunchAction? initialAction,
    LearningCourse course = LearningCourse.effort,
  }) async {
    tester.view.physicalSize = const Size(1440, 2880);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final progressService = await ProgressService.load(
      InMemoryProgressStore(initial),
      clock: clock.call,
      content: content,
    );
    final studySettings = StudySettingsService.inMemory(
      initial: StudySettings(preferredMode: studyMode, autoAdvanceOnCorrect: false),
      isMobile: true,
    );
    final reminderSettings = ReminderSettingsService.inMemory(
      initial: ReminderSettings(course: course, courseSelected: true),
    );
    final bridge = _LaunchableReminderBridge()..initialAction = initialAction;
    addTearDown(bridge.dispose);

    await tester.pumpWidget(LanguageQuestApp(
      key: UniqueKey(),
      content: content,
      progressService: progressService,
      settingsService: studySettings,
      reminderSettingsService: reminderSettings,
      reminderBridge: bridge,
      random: Random(1),
      speech: fakeSpeech(),
    ));
    await tester.pumpAndSettle();
    return (
      progressService: progressService,
      reminderService: reminderSettings,
      bridge: bridge,
    );
  }

  testWidgets('ウィジェットからは通常復習画面、通知・自動ポップアップからはクイック復習を直接開ける', (tester) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));

    // ウィジェットタップ -> 通常の StudyScreen へ直接遷移
    final widgetEnv = await pumpWithLaunch(
      tester,
      initial: Progress(states: {
        'pan': learnedState('pan', stage: 0, nextReviewAt: clock.now),
      }),
      clock: clock,
      studyMode: StudyMode.typing,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.widget,
      ),
    );
    expect(find.text('問題 1'), findsOneWidget);
    expect(find.byKey(const Key('answerInput')), findsOneWidget);
    expect(find.byKey(const Key('quickReviewCountBadge')), findsNothing);
    // 戻っても未回答なら不正解扱いにされない
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(widgetEnv.progressService.stateFor('pan').incorrectCount, 0);

    // ウィジェットタップ（復習対象 0 語）-> 案内を表示しホーム画面のまま
    await pumpWithLaunch(
      tester,
      initial: Progress.empty,
      clock: clock,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.widget,
      ),
    );
    expect(find.text('現在、復習対象の単語はありません'), findsOneWidget);
    expect(find.byKey(const Key('startRetentionButton')), findsOneWidget);

    // 通知・自動ポップアップ -> 共通クイック復習画面へ直接遷移
    for (final source in [
      QuickReviewLaunchSource.notification,
      QuickReviewLaunchSource.autoPopup,
    ]) {
      final env = await pumpWithLaunch(
        tester,
        initial: Progress(states: {
          'pan': learnedState('pan', stage: 0, nextReviewAt: clock.now),
        }),
        clock: clock,
        initialAction: PendingLaunchAction(
          type: PendingLaunchActionType.quickReview,
          source: source,
        ),
      );
      expect(find.byKey(const Key('quickReviewCountBadge')), findsOneWidget);
      expect(find.text('復習待ち 1語'), findsOneWidget);

      await tester.tap(find.byKey(const Key('quickReviewCloseButton')));
      await tester.pumpAndSettle();
      expect(env.bridge.finishHostCalls, 1);
      // 未回答のまま閉じても不正解扱いにされない
      expect(env.progressService.stateFor('pan').incorrectCount, 0);
    }
  });

  testWidgets('ウィジェットタップ時の段階9以上でも通常復習画面で入力式が強制される', (tester) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));
    await pumpWithLaunch(
      tester,
      initial: Progress(states: {
        'quiero': learnedState('quiero', stage: 8, nextReviewAt: clock.now),
      }),
      clock: clock,
      studyMode: StudyMode.choice,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.widget,
      ),
    );
    expect(find.byKey(const Key('typingForcedBanner')), findsOneWidget);
    expect(find.byKey(const Key('answerInput')), findsOneWidget);
  });

  testWidgets('長期定着（段階9以上）では選択式設定でも入力式が強制され、未学習語を含む文章は出題されない', (
    tester,
  ) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));
    final initial = Progress(states: {
      // 段階9（stage: 8）期限到達
      'quiero': learnedState('quiero', stage: 8, nextReviewAt: clock.now),
      // 'sol' は未学習、'agua' は短期段階1（<5）なので文章は出題不可 -> 単語入力にフォールバック
      'agua': learnedState(
        'agua',
        stage: 0,
        nextReviewAt: clock.now.add(const Duration(minutes: 10)),
      ),
    });
    await pumpWithLaunch(
      tester,
      initial: initial,
      clock: clock,
      studyMode: StudyMode.choice,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.notification,
      ),
    );

    expect(find.byKey(const Key('quickReviewTypingForcedBanner')), findsOneWidget);
    expect(find.byKey(const Key('quickAnswerInput')), findsOneWidget);
    // 未学習を含む 'Quiero sol.' は出題されず、単語入力問題が出題される
    expect(find.text('問題文_q_word_quiero'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('quickAnswerInput')), 'quiero');
    await tester.tap(find.byKey(const Key('quickCheckButton')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('quickConfirmButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('quickReviewCompletedTitle')), findsOneWidget);
    expect(find.text('今回の復習：1問（正解 1問）'), findsOneWidget);
  });

  testWidgets('クイック復習は選択式・回答後の動的更新・途中終了での保存・後で復習する・一時停止に対応する', (
    tester,
  ) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));
    final env = await pumpWithLaunch(
      tester,
      initial: Progress(states: {
        'pan': learnedState('pan', stage: 1, nextReviewAt: clock.now),
        'agua': learnedState('agua', stage: 1, nextReviewAt: clock.now),
      }),
      clock: clock,
      studyMode: StudyMode.choice,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.autoPopup,
      ),
    );

    expect(find.text('復習待ち 2語'), findsOneWidget);

    // 1問目（選択式）を正解して確定
    final firstPrompt = tester
        .widget<Text>(find.byKey(const Key('choicePromptText')))
        .data!;
    final correctWord = firstPrompt.contains('pan') ? 'pan' : 'agua';
    await tester.tap(find.text(correctWord).first);
    await tester.pump();
    final confirmBtn = find.byKey(const Key('choiceConfirmButton'));
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    // 残りが動的に1語へ更新されている
    expect(find.text('復習待ち 1語'), findsOneWidget);

    // 「後で復習する」で途中終了すると、1問目は保存済み・2問目は未回答非ペナルティ、案内時刻が記録される
    await tester.tap(find.byKey(const Key('quickReviewLaterButton')));
    await tester.pumpAndSettle();
    expect(env.progressService.stateFor(correctWord).correctCount, 2);
    final remainingWord = correctWord == 'pan' ? 'agua' : 'pan';
    expect(env.progressService.stateFor(remainingWord).incorrectCount, 0);
    expect(env.reminderService.settings.lastActivePromptAt, clock.now);

    // 「一時停止」メニューから停止を設定できる
    env.bridge.pushAction(const PendingLaunchAction(
      type: PendingLaunchActionType.quickReview,
      source: QuickReviewLaunchSource.notification,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quickReviewPauseButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pauseOption_hours1')));
    await tester.pumpAndSettle();
    expect(
      env.reminderService.settings.isPausedAt(
        clock.now.add(const Duration(minutes: 30)),
      ),
      isTrue,
    );
  });

  testWidgets('外部更新（バックアップ復元など）後の古い回答による二重登録・上書きを防止する', (tester) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'pan': learnedState('pan', stage: 1, nextReviewAt: clock.now),
      })),
      clock: clock.call,
      content: content,
    );
    final session = StudySession.dynamic(
      nextEntryProvider: (now, last) => SessionBuilder.pickNextRetentionEntry(
        content: content,
        progress: service.progress,
        now: now,
        random: Random(1),
        userPrefersTyping: true,
        lastQuestionId: last,
      ),
      progressService: service,
    );

    session.check('pan');
    // 別の経路（バックアップ復元・別セッション）が先に状態を更新した
    await service.markKnown('pan');

    final status = await session.confirm();
    expect(status, ConfirmStatus.stale);
    // markKnown（段階15）が古い回答で上書きされていない
    expect(service.stateFor('pan').reviewStage, 14);
  });

  testWidgets('段階5〜8では文章選択問題が出題・回答でき、拡大表示切替や重複オープン防止も動作する', (
    tester,
  ) async {
    final clock = FakeClock(DateTime.utc(2026, 6, 1, 12));
    // quiero(段階5・期限到達) と agua(段階5・期限前) の両方が段階5以上のため q_sent_ready が出題可能
    final env = await pumpWithLaunch(
      tester,
      initial: Progress(states: {
        'quiero': learnedState('quiero', stage: 4, nextReviewAt: clock.now),
        'agua': learnedState(
          'agua',
          stage: 4,
          nextReviewAt: clock.now.add(const Duration(minutes: 5)),
        ),
      }),
      clock: clock,
      studyMode: StudyMode.choice,
      initialAction: const PendingLaunchAction(
        type: PendingLaunchActionType.quickReview,
        source: QuickReviewLaunchSource.notification,
      ),
    );

    // すでにクイック復習が開いている間に通知起動が届いても二重オープンしない
    env.bridge.pushAction(const PendingLaunchAction(
      type: PendingLaunchActionType.quickReview,
      source: QuickReviewLaunchSource.notification,
    ));
    await tester.pump();
    expect(find.byKey(const Key('quickReviewCountBadge')), findsOneWidget);

    // 拡大 / コンパクト表示を切り替えても問題状態が保持される
    await tester.tap(find.byKey(const Key('quickReviewExpandButton')));
    await tester.pumpAndSettle();
    expect(find.text('問題文_q_sent_ready'), findsOneWidget);

    // 文章選択問題（2スロット）に回答して確定する
    await tester.tap(find.text('Quiero').first);
    await tester.pump();
    await tester.tap(find.text('agua').first);
    await tester.pump();
    final submitBtn = find.byKey(const Key('choiceSubmitButton'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pump();
    final confirmBtn = find.byKey(const Key('choiceConfirmButton'));
    await tester.ensureVisible(confirmBtn);
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('quickReviewCompletedTitle')), findsOneWidget);
    expect(env.progressService.stateFor('quiero').reviewStage, 5);
  });
}
