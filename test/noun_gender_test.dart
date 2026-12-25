import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/content_repository.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/data/word_question_generator.dart';
import 'package:language_quest/logic/answer_checker.dart';
import 'package:language_quest/logic/noun_highlighter.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/logic/session_builder.dart';
import 'package:language_quest/logic/study_session.dart';
import 'package:language_quest/models/learning_item.dart';
import 'package:language_quest/models/noun_gender.dart';
import 'package:language_quest/models/progress.dart';
import 'package:language_quest/models/question.dart';
import 'package:language_quest/screens/learn_screen.dart';
import 'package:language_quest/screens/result_screen.dart';
import 'package:language_quest/screens/study_screen.dart';
import 'package:language_quest/screens/word_list_screen.dart';
import 'package:language_quest/speech/speech_services.dart';
import 'package:language_quest/widgets/gender_text.dart';

import 'fake_speech.dart';
import 'helpers.dart';

const leche = NounInfo(
  word: 'leche',
  gender: NounGender.feminine,
  article: 'la',
  forms: ['leche'],
);
const agua = NounInfo(
  word: 'agua',
  gender: NounGender.feminine,
  article: 'el',
  forms: ['agua'],
);
const libro = NounInfo(
  word: 'libro',
  gender: NounGender.masculine,
  article: 'el',
  forms: ['libro', 'libros'],
);
const manzana = NounInfo(
  word: 'manzana',
  gender: NounGender.feminine,
  article: 'la',
  forms: ['manzana', 'manzanas'],
);
const te = NounInfo(
  word: 'té',
  gender: NounGender.masculine,
  article: 'el',
  forms: ['té'],
);
const vacaciones = NounInfo(
  word: 'vacaciones',
  gender: NounGender.feminine,
  article: 'las',
  forms: ['vacaciones'],
);

LearningItem nounItem(String id, NounInfo n) => LearningItem(
      itemId: id,
      type: 'noun',
      word: n.word,
      meaningJa: '意味_$id',
      forms: n.forms,
      gender: n.gender,
      article: n.article,
    );

void main() {
  group('名詞データ', () {
    test('実データ：全550語・全名詞224語の性別と冠詞が整合している（el agua・el hambre・las vacaciones含む）',
        () {
      final content = ContentRepository.fromJsonStrings(
        itemsJson: File(ContentRepository.itemsAssetPath).readAsStringSync(),
        questionsJson:
            File(ContentRepository.questionsAssetPath).readAsStringSync(),
      );
      expect(content.items.length, 550);
      expect(content.questions.length, 2061);

      final nouns = content.items.where((i) => i.type == 'noun').toList();
      expect(nouns.length, 224);
      for (final n in nouns) {
        expect(n.gender, isNotNull, reason: n.itemId);
        expect(n.article, anyOf('el', 'la', 'los', 'las'), reason: n.itemId);
        if (n.gender == NounGender.masculine) {
          expect(n.article, anyOf('el', 'los'), reason: n.itemId);
        } else {
          const allowedElException = {'noun_agua', 'noun_hambre'};
          if (allowedElException.contains(n.itemId)) {
            expect(n.article, 'el', reason: n.itemId);
            expect(n.noun!.usesMasculineSingularArticle, isTrue,
                reason: n.itemId);
            expect(n.noun!.articleNoteJa, isNotNull, reason: n.itemId);
          } else {
            expect(n.article, anyOf('la', 'las'), reason: n.itemId);
          }
        }
      }

      // 強勢 a / ha 始まりの女性名詞例外（el agua / el hambre）
      final a = content.itemById('noun_agua')!;
      expect(a.gender, NounGender.feminine);
      expect(a.article, 'el');
      expect(a.noun!.withArticle, 'el agua');
      expect(a.noun!.usesMasculineSingularArticle, isTrue);

      final hambre = content.itemById('noun_hambre')!;
      expect(hambre.gender, NounGender.feminine);
      expect(hambre.article, 'el');
      expect(hambre.noun!.withArticle, 'el hambre');
      expect(hambre.noun!.usesMasculineSingularArticle, isTrue);

      // 常時複数形の女性名詞（las vacaciones）
      final vac = content.itemById('noun_vacaciones')!;
      expect(vac.gender, NounGender.feminine);
      expect(vac.article, 'las');
      expect(vac.noun!.withArticle, 'las vacaciones');
      expect(vac.noun!.isAlwaysPlural, isTrue);
      expect(vac.noun!.articleNoteJa, isNotNull);

      expect(content.itemById('noun_leche')!.noun!.withArticle, 'la leche');
      expect(content.itemById('noun_libro')!.noun!.withArticle, 'el libro');
      // -a で終わる男性名詞（el día）
      expect(content.itemById('noun_dia')!.gender, NounGender.masculine);
      expect(content.itemById('noun_dia')!.noun!.withArticle, 'el día');
      expect(content.itemById('noun_mujer')!.noun!.withArticle, 'la mujer');
      // 名詞以外には性と冠詞を付けない
      for (final nonNoun in content.items.where((i) => i.type != 'noun')) {
        expect(nonNoun.gender, isNull, reason: nonNoun.itemId);
        expect(nonNoun.article, isNull, reason: nonNoun.itemId);
      }
      // 解説文に誤表記「la vacaciones」が残っていないこと
      for (final q in content.questions) {
        expect(q.explanationJa, isNot(contains('la vacaciones')),
            reason: q.questionId);
      }
      // el agua の自動生成単語解説にも発音上例外の注記が付くこと
      final wqAgua = WordQuestionGenerator.generate(a);
      expect(wqAgua.explanationJa, contains('女性名詞・el agua'));
      expect(wqAgua.explanationJa, contains('単数冠詞は el'));
    });

    test('冠詞の性の判定（el agua・las vacaciones の例外を含む）', () {
      expect(leche.articleMatches('la', 'leche'), isTrue);
      expect(leche.articleMatches('el', 'leche'), isFalse);
      expect(leche.articleMatches('una', 'leche'), isTrue);
      expect(libro.articleMatches('la', 'libro'), isFalse);
      expect(libro.articleMatches('los', 'libros'), isTrue);
      expect(manzana.articleMatches('los', 'manzanas'), isFalse);
      // el agua：女性名詞だが単数では el / un
      expect(agua.articleMatches('el', 'agua'), isTrue);
      expect(agua.articleMatches('un', 'agua'), isTrue);
      expect(agua.articleMatches('la', 'agua'), isFalse);
      expect(agua.correctArticleFor('la', 'agua'), 'el');
      expect(agua.articleNoteJa, isNotNull);
      // las vacaciones：常に複数形（las / unas のみ正、la / el / los は誤で las に補正）
      expect(vacaciones.isAlwaysPlural, isTrue);
      expect(vacaciones.articleMatches('las', 'vacaciones'), isTrue);
      expect(vacaciones.articleMatches('unas', 'vacaciones'), isTrue);
      expect(vacaciones.articleMatches('la', 'vacaciones'), isFalse);
      expect(vacaciones.articleMatches('el', 'vacaciones'), isFalse);
      expect(vacaciones.articleMatches('los', 'vacaciones'), isFalse);
      expect(vacaciones.correctArticleFor('la', 'vacaciones'), 'las');
      expect(vacaciones.correctArticleFor('el', 'vacaciones'), 'las');
      expect(vacaciones.correctArticleFor('los', 'vacaciones'), 'las');
      expect(vacaciones.correctArticleFor('al', 'vacaciones'), 'a las');
      expect(vacaciones.articleNoteJa, isNotNull);

      expect(leche.correctArticleFor('el', 'leche'), 'la');
      expect(leche.correctArticleFor('un', 'leche'), 'una');
      expect(manzana.correctArticleFor('los', 'manzanas'), 'las');
      expect(libro.correctArticleFor('una', 'libro'), 'un');
    });
  });

  group('冠詞の誤りの判定', () {
    test('冠詞の誤りも、ほかの誤答と同じく復習レベルを1段階だけ下げる', () async {
      final content = ContentRepository(
        items: [
          item('me'),
          item('gustar', forms: ['gusta']),
          nounItem('leche', leche),
        ],
        questions: [
          const Question(
            questionId: 'q',
            promptJa: 'p',
            answerEs: 'Me gusta la leche.',
            explanationJa: '',
            targetItemIds: ['me', 'gustar', 'leche'],
            targetWordForms: {
              'me': ['me'],
              'gustar': ['gusta'],
              'leche': ['leche'],
            },
          ),
        ],
      );
      final now = DateTime.utc(2026, 1, 1, 12);
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          // どちらも 1日 の段階で、復習期限が来ている
          'me': learnedState('me',
              stage: 5, nextReviewAt: now.add(const Duration(days: 1))),
          'gustar': learnedState('gustar', stage: 5, nextReviewAt: now),
          'leche': learnedState('leche', stage: 5, nextReviewAt: now),
        })),
        clock: FakeClock(now).call,
      );
      final session = StudySession(
        entries: SessionBuilder.build(
          content: content,
          progress: service.progress,
          now: now,
          random: Random(1),
        ),
        progressService: service,
        nouns: content.nouns,
      );
      session.check('me gusta el leche');
      await session.confirm();
      // leche：段階6 → 段階5（15秒後に再出題）。gustar：正解で 段階6 → 段階7。
      expect(service.stateFor('leche').reviewStage, 4);
      expect(service.stateFor('leche').inImmediateQueue, isFalse);
      expect(service.stateFor('leche').nextReviewAt,
          now.add(const Duration(seconds: 15)));
      expect(service.stateFor('gustar').reviewStage, 6);
      expect(service.stateFor('gustar').inImmediateQueue, isFalse);
    });

    const q = Question(
      questionId: 'q',
      promptJa: '私は牛乳が好きです。',
      answerEs: 'Me gusta la leche.',
      explanationJa: '',
      targetItemIds: ['gustar', 'leche'],
      targetWordForms: {
        'gustar': ['gusta'],
        'leche': ['leche'],
      },
    );
    const nouns = {'leche': leche};

    test('冠詞の性を間違えた名詞だけ不正解になり、理由がわかる', () {
      final r = AnswerChecker.check(q, 'Me gusta el leche', nouns: nouns);
      expect(r.itemResults['gustar'], isTrue);
      expect(r.itemResults['leche'], isFalse);
      expect(r.genderErrors['leche']!.message, 'el leche → la leche（女性名詞）');
    });

    test('正しい冠詞・冠詞なし・名詞データなしでは性の誤りにしない', () {
      expect(
        AnswerChecker.check(q, 'Me gusta la leche', nouns: nouns).genderErrors,
        isEmpty,
      );
      final noArticle = AnswerChecker.check(q, 'Me gusta leche', nouns: nouns);
      expect(noArticle.genderErrors, isEmpty);
      expect(noArticle.itemResults['leche'], isTrue);
      // 名詞データを渡さない場合は従来どおり
      expect(AnswerChecker.check(q, 'Me gusta el leche').itemResults['leche'],
          isTrue);
    });

    test('el agua を正しく扱う', () {
      const qa = Question(
        questionId: 'qa',
        promptJa: '水を飲みます。',
        answerEs: 'Bebo el agua.',
        explanationJa: '',
        targetItemIds: ['agua'],
        targetWordForms: {
          'agua': ['agua'],
        },
      );
      const n = {'agua': agua};
      expect(AnswerChecker.check(qa, 'bebo el agua', nouns: n).genderErrors,
          isEmpty);
      final wrong = AnswerChecker.check(qa, 'bebo la agua', nouns: n);
      expect(wrong.itemResults['agua'], isFalse);
      expect(wrong.genderErrors['agua']!.message, 'la agua → el agua（女性名詞）');
    });

    test('冠詞の誤りは記録され、その名詞が即復習の先頭になる', () async {
      final content = ContentRepository(
        items: [
          item('me'),
          item('gustar', forms: ['gusta']),
          nounItem('leche', leche),
          item('x'),
        ],
        questions: [
          const Question(
            questionId: 'q',
            promptJa: 'p',
            answerEs: 'Me gusta la leche.',
            explanationJa: '',
            targetItemIds: ['me', 'gustar', 'leche'],
            targetWordForms: {
              'me': ['me'],
              'gustar': ['gusta'],
              'leche': ['leche'],
            },
          ),
          question('qx', ['x']),
        ],
      );
      final now = DateTime.utc(2026, 1, 1, 12);
      final clock = FakeClock(now);
      final store = InMemoryProgressStore(Progress(states: {
        // x は先に復習期限が来ている。me / gustar と leche は文章選択解放済み（段階6 = stage 5）。
        'x': learnedState('x',
            stage: 2, nextReviewAt: now.subtract(const Duration(hours: 1))),
        'me': learnedState('me',
            stage: 5, nextReviewAt: now.add(const Duration(days: 1))),
        'gustar': learnedState('gustar', stage: 5, nextReviewAt: now),
        'leche': learnedState('leche', stage: 5, nextReviewAt: now),
      }));
      final service = await ProgressService.load(store, clock: clock.call);
      final entries = SessionBuilder.build(
        content: content,
        progress: service.progress,
        now: clock.now,
        random: Random(1),
      );
      final session = StudySession(
        entries: entries,
        progressService: service,
        nouns: content.nouns,
      );
      // 最初は x（古い期限到来）→ その後 leche の問題
      while (session.current.question.questionId != 'q') {
        session.check('x');
        await session.confirm();
      }
      session.check('me gusta el leche');
      await session.confirm();

      expect(service.progress.genderErrorCounts['leche'], 1);
      expect(service.progress.genderReviewPending, contains('leche'));
      expect(service.stateFor('leche').inImmediateQueue, isFalse);
      expect(service.stateFor('leche').nextReviewAt,
          clock.now.add(const Duration(seconds: 15)));

      // 15秒経過後は、もっと古い期限切れの x よりも冠詞ミス中の leche が最優先される
      clock.advance(const Duration(seconds: 15));
      final next = SessionBuilder.build(
        content: content,
        progress: service.progress.copyWith(states: {
          ...service.progress.states,
          'x': learnedState('x',
              stage: 2, nextReviewAt: now.subtract(const Duration(days: 1))),
        }),
        now: clock.now,
        random: Random(1),
      );
      expect(next.first.anchorItemId, 'leche');

      // 正しく答えると優先復習から外れる（回数は残る）
      final s2 = StudySession(
        entries: [next.first],
        progressService: service,
        nouns: content.nouns,
      );
      s2.check('me gusta la leche');
      await s2.confirm();
      expect(service.progress.genderReviewPending, isNot(contains('leche')));
      expect(service.progress.genderErrorCounts['leche'], 1);
    });

    test('判定を正解に修正した場合は冠詞の誤りとして記録しない', () async {
      final content = ContentRepository(
        items: [
          item('me'),
          item('gustar', forms: ['gusta']),
          nounItem('leche', leche),
        ],
        questions: [
          const Question(
            questionId: 'q',
            promptJa: 'p',
            answerEs: 'Me gusta la leche.',
            explanationJa: '',
            targetItemIds: ['me', 'gustar', 'leche'],
            targetWordForms: {
              'me': ['me'],
              'gustar': ['gusta'],
              'leche': ['leche'],
            },
          ),
        ],
      );
      final now = DateTime.utc(2026, 1, 1, 12);
      final service = await ProgressService.load(
        InMemoryProgressStore(Progress(states: {
          'me': learnedState('me',
              stage: 4, nextReviewAt: now.add(const Duration(days: 1))),
          'gustar': learnedState('gustar', stage: 3, nextReviewAt: now),
          'leche': learnedState('leche', stage: 3, nextReviewAt: now),
        })),
        clock: FakeClock(now).call,
      );
      final session = StudySession(
        entries: SessionBuilder.build(
          content: content,
          progress: service.progress,
          now: service.now(),
          random: Random(1),
        ),
        progressService: service,
        nouns: content.nouns,
      );
      session.check('me gusta el leche');
      session.toggleItem('leche');
      await session.confirm();
      expect(service.progress.genderErrorCounts, isEmpty);
      expect(service.progress.genderReviewPending, isEmpty);
    });
  });

  group('色分け（表示）', () {
    final h = NounHighlighter([leche, agua, libro, manzana, te]);

    test('名詞と直前の冠詞を性で分ける', () {
      expect(h.split('Me gusta la leche.').map((s) => s.toString()).join('|'),
          'Me gusta |[la:article:feminine]| |[leche:feminine]|.');
      expect(h.split('Tengo un libro.').map((s) => s.toString()).join('|'),
          'Tengo |[un:article:masculine]| |[libro:masculine]|.');
      expect(h.split('Me gustan las manzanas.').last.text, '.');
    });

    test('el agua は冠詞ではなく名詞データの性（女性）で色分けする', () {
      final segs = h.split('El agua es buena.');
      expect(segs[0].text, 'El');
      expect(segs[0].kind, SegmentKind.article);
      expect(segs[0].gender, NounGender.feminine);
      expect(segs[2].text, 'agua');
      expect(segs[2].kind, SegmentKind.noun);
      expect(segs[2].gender, NounGender.feminine);
    });

    test('アクセント記号で区別する（te は代名詞、té は名詞）', () {
      final segs = h.split('¿Te gusta el té?');
      expect(segs.where((s) => s.kind == SegmentKind.noun).map((s) => s.text),
          ['té']);
      expect(
          segs.where((s) => s.kind == SegmentKind.article).map((s) => s.text),
          ['el']);
    });

    test('名詞に付いていない冠詞は色なし', () {
      final segs = h.split('La casa es grande.');
      expect(segs.every((s) => s.kind == SegmentKind.plain), isTrue);
    });

    test('名詞がなければ文はそのまま', () {
      final segs = h.split('Quiero comer.');
      expect(segs.length, 1);
      expect(segs.single.kind, SegmentKind.plain);
    });
  });

  testWidgets('単語一覧と判定カードで、名詞が冠詞つき・ラベルつきで表示される', (tester) async {
    final content = ContentRepository(
      items: [
        item('quiero'),
        nounItem('leche', leche),
        nounItem('libro', libro)
      ],
      questions: [
        question('q1', ['quiero', 'leche'], answer: 'Quiero la leche.'),
        question('q2', ['libro'], answer: 'Un libro.'),
      ],
    );
    tester.view.physicalSize = const Size(2400, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2026, 1, 1, 12);
    final service = await ProgressService.load(
      InMemoryProgressStore(Progress(states: {
        'quiero': learnedState('quiero', stage: 4, nextReviewAt: now),
        'leche': learnedState('leche', stage: 4, nextReviewAt: now),
        'libro': learnedState('libro', stage: 4, nextReviewAt: now),
      })),
      clock: FakeClock(now).call,
    );
    await tester.pumpWidget(LanguageQuestApp(
      content: content,
      progressService: service,
      random: Random(1),
    ));

    await tester.tap(find.byKey(const Key('wordListButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('noun_leche')), findsOneWidget);
    expect(find.text('la leche'), findsOneWidget);
    expect(find.text('el libro'), findsOneWidget);
    expect(find.text('女性名詞 ♀'), findsOneWidget);
    expect(find.text('男性名詞 ♂'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('startRetentionButton')));
    await tester.pumpAndSettle();
    if (find.text('問題文_q1').evaluate().isEmpty) {
      await tester.enterText(find.byKey(const Key('answerInput')), 'un libro');
      await tester.tap(find.text('解答を確認'));
      await tester.pump();
      await tester.tap(find.textContaining('確定して'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(
        find.byKey(const Key('answerInput')), 'quiero el leche');
    await tester.tap(find.text('解答を確認'));
    await tester.pump();
    expect(find.byKey(const Key('genderError')), findsOneWidget);
    expect(find.text('冠詞の性が違います：el leche → la leche（女性名詞）'), findsOneWidget);
    expect(find.text('女性名詞 ♀'), findsOneWidget);
  });

  testWidgets('色のルール：男性名詞＝青、女性名詞＝ピンク、冠詞は名詞と同じ色', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        ctx = context;
        return Column(children: [
          const NounWithArticle(leche, key: Key('nwa')),
          GenderText(
            'Tengo un libro.',
            key: const Key('gt'),
            highlighter: NounHighlighter([leche, libro]),
          ),
        ]);
      }),
    ));
    expect(genderColor(ctx, NounGender.masculine), Colors.blue.shade700);
    expect(genderColor(ctx, NounGender.feminine), Colors.pink.shade500);

    List<TextSpan> spans(Key key) {
      final text = tester.widget<Text>(find
          .descendant(of: find.byKey(key), matching: find.byType(Text))
          .first);
      final rich = text.textSpan! as TextSpan;
      return rich.children!.cast<TextSpan>();
    }

    final nwa = spans(const Key('nwa'));
    expect(nwa.first.text, 'la');
    expect(nwa.first.style!.color, Colors.pink.shade500);
    expect(nwa.last.text, 'leche');
    expect(nwa.last.style!.color, Colors.pink.shade500);

    final gt = spans(const Key('gt'));
    final un = gt.firstWhere((s) => s.text == 'un');
    final libroSpan = gt.firstWhere((s) => s.text == 'libro');
    expect(un.style!.color, Colors.blue.shade700);
    expect(libroSpan.style!.color, Colors.blue.shade700);
    expect(gt.firstWhere((s) => s.text == 'Tengo ').style, isNull);
  });

  testWidgets('男性・女性名詞の色分けは単語一覧のみに適用され、回答解説・学習モード・結果画面は色付けしない', (tester) async {
    final content = ContentRepository(
      items: [
        nounItem('noun_agua', agua),
        nounItem('noun_libro', libro),
        nounItem('noun_vacaciones', vacaciones),
      ],
      questions: [
        const Question(
          questionId: 'q_test',
          promptJa: '水と本',
          answerEs: 'El agua y el libro.',
          explanationJa: 'agua = 水［女性名詞・el agua］\nlibro = 本［男性名詞・el libro］',
          targetItemIds: ['noun_agua', 'noun_libro'],
          targetWordForms: {
            'noun_agua': ['agua'],
            'noun_libro': ['libro'],
          },
        ),
      ],
    );
    final now = DateTime.utc(2026, 2, 1, 12);
    final service = await ProgressService.load(
      InMemoryProgressStore(),
      clock: FakeClock(now).call,
      content: content,
    );

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 単語一覧では青（男性名詞）・ピンク（女性名詞）で色分けされ、例外・常時複数の注記が表示される
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          home: WordListScreen(
            content: content,
            progressService: service,
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('nounNote_noun_agua')), findsOneWidget);
    expect(find.byKey(const Key('nounNote_noun_vacaciones')), findsOneWidget);

    final listAgua = tester.widget<NounWithArticle>(
      find.byKey(const Key('noun_noun_agua')),
    );
    expect(listAgua.colored, isTrue);
    final listAguaSpans = (tester
            .widget<Text>(find.descendant(
              of: find.byKey(const Key('noun_noun_agua')),
              matching: find.byType(Text),
            ))
            .textSpan! as TextSpan)
        .children!
        .cast<TextSpan>();
    expect(listAguaSpans.first.style!.color, Colors.pink.shade500);
    expect(listAguaSpans.last.style!.color, Colors.pink.shade500);

    final listLibroSpans = (tester
            .widget<Text>(find.descendant(
              of: find.byKey(const Key('noun_noun_libro')),
              matching: find.byType(Text),
            ))
            .textSpan! as TextSpan)
        .children!
        .cast<TextSpan>();
    expect(listLibroSpans.first.style!.color, Colors.blue.shade700);
    for (final gl in tester.widgetList<GenderLabel>(find.byType(GenderLabel))) {
      expect(gl.colored, isTrue);
    }

    // 2. 回答時フィードバック（StudyScreen）では GenderText を使わず、単語判定は正誤の色（緑・赤）になる
    final session = StudySession(
      entries: [
        SessionEntry(
          anchorItemId: 'noun_agua',
          evaluatedItemIds: const ['noun_agua', 'noun_libro'],
          question: content.questions.first,
          reason: EntryReason.newItem,
        ),
      ],
      progressService: service,
      nouns: content.nouns,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          key: const ValueKey('studyColorCheck'),
          home: StudyScreen(
            session: session,
            content: content,
            settingsService: StudySettingsService.inMemory(isMobile: false),
            random: Random(1),
          ),
        ),
      ),
    );
    // agua は正解、libro は未入力で不正解となる解答を送信
    await tester.enterText(find.byKey(const Key('answerInput')), 'el agua');
    await tester.tap(find.text('解答を確認'));
    await tester.pump();

    expect(find.byType(GenderText), findsNothing);
    expect(find.byKey(const Key('answerText')), findsOneWidget);
    expect(find.byKey(const Key('inputText')), findsOneWidget);
    expect(find.byKey(const Key('explanationText')), findsOneWidget);
    expect(find.byKey(const Key('studyNounArticleNote_agua')), findsOneWidget);

    // 回答画面内の NounWithArticle と GenderLabel はすべて無彩色（colored == false）
    for (final nwa
        in tester.widgetList<NounWithArticle>(find.byType(NounWithArticle))) {
      expect(nwa.colored, isFalse);
    }
    for (final gl in tester.widgetList<GenderLabel>(find.byType(GenderLabel))) {
      expect(gl.colored, isFalse);
    }
    // 判定タイルの見出し語「agua（正解）」は緑、「libro（不正解）」は赤であり青／ピンクではない
    final aguaTitle = tester.widget<Text>(find
        .descendant(
          of: find.byKey(const Key('item_noun_agua')),
          matching: find.text('agua'),
        )
        .first);
    final libroTitle = tester.widget<Text>(find
        .descendant(
          of: find.byKey(const Key('item_noun_libro')),
          matching: find.text('libro'),
        )
        .first);
    expect(aguaTitle.style!.color, Colors.green.shade700);
    expect(libroTitle.style!.color, Colors.red.shade700);

    // 確定して ResultScreen を表示したときも無彩色（colored == false）
    await tester.tap(find.text('確定して結果へ'));
    await tester.pumpAndSettle();
    expect(find.byType(ResultScreen), findsOneWidget);
    for (final nwa
        in tester.widgetList<NounWithArticle>(find.byType(NounWithArticle))) {
      expect(nwa.colored, isFalse);
    }

    // 3. 学習モード STEP 1 でも無彩色かつ el agua 注記が表示される
    // 並行学習のランダム出題に依存せず noun_agua を確実に表示するため noun_libro は既習とする
    final learnService = await ProgressService.load(
      InMemoryProgressStore(
        Progress(states: {'noun_libro': readyForReviewState('noun_libro')}),
      ),
      clock: FakeClock(now).call,
      content: content,
    );
    await tester.pumpWidget(
      SpeechScope(
        services: fakeSpeech(),
        child: MaterialApp(
          key: const ValueKey('learnColorCheck'),
          home: LearnScreen(
            content: content,
            progressService: learnService,
            random: Random(1),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('意味_noun_agua'), findsOneWidget);
    expect(find.byKey(const Key('learnNounArticleNote')), findsOneWidget);
    for (final nwa
        in tester.widgetList<NounWithArticle>(find.byType(NounWithArticle))) {
      expect(nwa.colored, isFalse);
    }
    for (final gl in tester.widgetList<GenderLabel>(find.byType(GenderLabel))) {
      expect(gl.colored, isFalse);
    }
  });
}
