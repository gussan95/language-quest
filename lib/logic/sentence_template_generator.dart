import '../data/content_repository.dart';
import '../data/word_question_generator.dart';
import '../models/morphology.dart';
import '../models/question.dart';
import '../models/word_form.dart';
import 'form_catalog.dart';

/// ルールベースで生成された文章問題候補（固定問題IDとは `tpl_` 接頭辞で区別）。
class GeneratedSentenceCandidate {
  const GeneratedSentenceCandidate({
    required this.question,
    required this.patternTag,
    required this.difficultyTier,
    required this.formOccurrences,
  });

  final Question question;

  /// 出題多様化で直近パターン回避に使うタグ（例：`possession_neg`, `daily_action`）
  final String patternTag;

  /// 難易度目安（1:基本短文 9-10, 2:形容詞・場所・時間 11-12, 3:否定・疑問 13-14, 4:接続詞 15）
  final int difficultyTier;

  /// 回答に必要な全形態出現リスト
  final List<FormTargetOccurrence> formOccurrences;
}

class _SubjectSpec {
  const _SubjectSpec({
    required this.itemId,
    required this.es,
    required this.ja,
    required this.subject,
    required this.isPlural,
    required this.isFem,
    this.canOmit = true,
  });

  final String itemId;
  final String es;
  final String ja;
  final VerbSubject subject;
  final bool isPlural;
  final bool isFem;
  final bool canOmit;

  String get verbTag => switch (subject) {
        VerbSubject.yo => 'present_1sg',
        VerbSubject.tu => 'present_2sg',
        VerbSubject.elEllaUsted => 'present_3sg',
        VerbSubject.nosotros => 'present_1pl',
        VerbSubject.ellosUstedes => 'present_3pl',
      };
}

class _NounSpec {
  const _NounSpec({
    required this.itemId,
    required this.sg,
    required this.indefSg,
    required this.defSg,
    required this.ja,
    required this.isFem,
    this.pl,
    this.indefPl,
    this.defPl,
  });

  final String itemId;
  final String sg;
  final String indefSg;
  final String defSg;
  final String ja;
  final bool isFem;
  final String? pl;
  final String? indefPl;
  final String? defPl;
}

class _AdjSpec {
  const _AdjSpec({
    required this.itemId,
    required this.ja,
    required this.mascSg,
    required this.femSg,
    required this.mascPl,
    required this.femPl,
    this.isInvariable = false,
  });

  final String itemId;
  final String ja;
  final String mascSg;
  final String femSg;
  final String mascPl;
  final String femPl;
  final bool isInvariable;

  ({String surface, String formTag}) pick({
    required bool isFem,
    required bool isPlural,
  }) {
    if (isInvariable) {
      return isPlural
          ? (surface: mascPl, formTag: 'pl')
          : (surface: mascSg, formTag: 'sg');
    }
    if (isPlural) {
      return isFem
          ? (surface: femPl, formTag: 'fem_pl')
          : (surface: mascPl, formTag: 'masc_pl');
    }
    return isFem
        ? (surface: femSg, formTag: 'fem_sg')
        : (surface: mascSg, formTag: 'masc_sg');
  }
}

/// 検証済み単語IDと文法ルールのみを用いて、人称・性・数が一致する自然な文章問題を生成する。
/// AIや外部APIは使用せず、全組み合わせを事前保存せず必要な候補だけを都度生成する。
class SentenceTemplateGenerator {
  SentenceTemplateGenerator._();

  static const List<_SubjectSpec> _subjects = [
    _SubjectSpec(
      itemId: 'pron_yo',
      es: 'yo',
      ja: '私は',
      subject: VerbSubject.yo,
      isPlural: false,
      isFem: false,
    ),
    _SubjectSpec(
      itemId: 'pron_tu',
      es: 'tú',
      ja: '君は',
      subject: VerbSubject.tu,
      isPlural: false,
      isFem: false,
    ),
    _SubjectSpec(
      itemId: 'pron_el',
      es: 'él',
      ja: '彼は',
      subject: VerbSubject.elEllaUsted,
      isPlural: false,
      isFem: false,
      canOmit: false,
    ),
    _SubjectSpec(
      itemId: 'pron_ella',
      es: 'ella',
      ja: '彼女は',
      subject: VerbSubject.elEllaUsted,
      isPlural: false,
      isFem: true,
      canOmit: false,
    ),
    _SubjectSpec(
      itemId: 'pron_nosotros',
      es: 'nosotros',
      ja: '私たちは',
      subject: VerbSubject.nosotros,
      isPlural: true,
      isFem: false,
    ),
    _SubjectSpec(
      itemId: 'pron_ellos',
      es: 'ellos',
      ja: '彼らは',
      subject: VerbSubject.ellosUstedes,
      isPlural: true,
      isFem: false,
      canOmit: false,
    ),
  ];

  static const List<_NounSpec> _countableObjects = [
    _NounSpec(
      itemId: 'noun_perro',
      sg: 'perro',
      pl: 'perros',
      indefSg: 'un',
      indefPl: 'unos',
      defSg: 'el',
      defPl: 'los',
      ja: '犬',
      isFem: false,
    ),
    _NounSpec(
      itemId: 'daily_casa',
      sg: 'casa',
      pl: 'casas',
      indefSg: 'una',
      indefPl: 'unas',
      defSg: 'la',
      defPl: 'las',
      ja: '家',
      isFem: true,
    ),
    _NounSpec(
      itemId: 'noun_libro',
      sg: 'libro',
      pl: 'libros',
      indefSg: 'un',
      indefPl: 'unos',
      defSg: 'el',
      defPl: 'los',
      ja: '本',
      isFem: false,
    ),
    _NounSpec(
      itemId: 'noun_carro',
      sg: 'carro',
      pl: 'carros',
      indefSg: 'un',
      indefPl: 'unos',
      defSg: 'el',
      defPl: 'los',
      ja: '車',
      isFem: false,
    ),
    _NounSpec(
      itemId: 'noun_llave',
      sg: 'llave',
      pl: 'llaves',
      indefSg: 'una',
      indefPl: 'unas',
      defSg: 'la',
      defPl: 'las',
      ja: '鍵',
      isFem: true,
    ),
  ];

  static const List<_AdjSpec> _descriptiveAdjs = [
    _AdjSpec(
      itemId: 'adj_grande',
      ja: '大きい',
      mascSg: 'grande',
      femSg: 'grande',
      mascPl: 'grandes',
      femPl: 'grandes',
      isInvariable: true,
    ),
    _AdjSpec(
      itemId: 'adj_pequeno',
      ja: '小さい',
      mascSg: 'pequeño',
      femSg: 'pequeña',
      mascPl: 'pequeños',
      femPl: 'pequeñas',
    ),
    _AdjSpec(
      itemId: 'adj_bonito',
      ja: 'きれいな',
      mascSg: 'bonito',
      femSg: 'bonita',
      mascPl: 'bonitos',
      femPl: 'bonitas',
    ),
    _AdjSpec(
      itemId: 'adj_nuevo',
      ja: '新しい',
      mascSg: 'nuevo',
      femSg: 'nueva',
      mascPl: 'nuevos',
      femPl: 'nuevas',
    ),
    _AdjSpec(
      itemId: 'adj_bueno',
      ja: '良い',
      mascSg: 'bueno',
      femSg: 'buena',
      mascPl: 'buenos',
      femPl: 'buenas',
    ),
  ];

  static const List<_AdjSpec> _stateAdjs = [
    _AdjSpec(
      itemId: 'adj_feliz',
      ja: '幸せ',
      mascSg: 'feliz',
      femSg: 'feliz',
      mascPl: 'felices',
      femPl: 'felices',
      isInvariable: true,
    ),
    _AdjSpec(
      itemId: 'adj_contento',
      ja: 'うれしい',
      mascSg: 'contento',
      femSg: 'contenta',
      mascPl: 'contentos',
      femPl: 'contentas',
    ),
  ];

  static const List<({String itemId, String es, String ja})> _roleNouns = [
    (itemId: 'noun_estudiante', es: 'estudiante', ja: '学生'),
    (itemId: 'noun_profesor', es: 'profesor', ja: '先生'),
    (itemId: 'noun_amigo', es: 'amigo', ja: '友達'),
  ];

  static const List<({
    String verbId,
    String objItemId,
    String objEs,
    String objJa,
    String jaVerbBase,
    String patternPrefix,
  })> _dailyActions = [
    (
      verbId: 'verb_comer',
      objItemId: 'noun_pan',
      objEs: 'pan',
      objJa: 'パン',
      jaVerbBase: '食べます',
      patternPrefix: 'eat',
    ),
    (
      verbId: 'verb_comer',
      objItemId: 'noun_fruta',
      objEs: 'fruta',
      objJa: '果物',
      jaVerbBase: '食べます',
      patternPrefix: 'eat',
    ),
    (
      verbId: 'verb_beber',
      objItemId: 'noun_agua',
      objEs: 'agua',
      objJa: '水',
      jaVerbBase: '飲みます',
      patternPrefix: 'drink',
    ),
    (
      verbId: 'verb_beber',
      objItemId: 'noun_cafe',
      objEs: 'café',
      objJa: 'コーヒー',
      jaVerbBase: '飲みます',
      patternPrefix: 'drink',
    ),
    (
      verbId: 'verb_beber',
      objItemId: 'noun_te',
      objEs: 'té',
      objJa: 'お茶',
      jaVerbBase: '飲みます',
      patternPrefix: 'drink',
    ),
    (
      verbId: 'verb_estudiar',
      objItemId: 'lang_espanol',
      objEs: 'español',
      objJa: 'スペイン語',
      jaVerbBase: '勉強します',
      patternPrefix: 'study',
    ),
    (
      verbId: 'verb_hablar',
      objItemId: 'lang_espanol',
      objEs: 'español',
      objJa: 'スペイン語',
      jaVerbBase: '話します',
      patternPrefix: 'speak',
    ),
    (
      verbId: 'verb_leer',
      objItemId: 'noun_libro',
      objEs: 'un libro',
      objJa: '本',
      jaVerbBase: '読みます',
      patternPrefix: 'read',
    ),
    (
      verbId: 'verb_comprar',
      objItemId: 'noun_fruta',
      objEs: 'fruta',
      objJa: '果物',
      jaVerbBase: '買います',
      patternPrefix: 'buy',
    ),
    (
      verbId: 'verb_comprar',
      objItemId: 'noun_pan',
      objEs: 'pan',
      objJa: 'パン',
      jaVerbBase: '買います',
      patternPrefix: 'buy',
    ),
    (
      verbId: 'verb_querer',
      objItemId: 'noun_cafe',
      objEs: 'café',
      objJa: 'コーヒー',
      jaVerbBase: '欲しいです',
      patternPrefix: 'want',
    ),
    (
      verbId: 'verb_querer',
      objItemId: 'noun_agua',
      objEs: 'agua',
      objJa: '水',
      jaVerbBase: '欲しいです',
      patternPrefix: 'want',
    ),
    (
      verbId: 'daily_necesitar',
      objItemId: 'noun_tiempo',
      objEs: 'tiempo',
      objJa: '時間',
      jaVerbBase: '必要です',
      patternPrefix: 'need',
    ),
    (
      verbId: 'daily_necesitar',
      objItemId: 'noun_dinero',
      objEs: 'dinero',
      objJa: 'お金',
      jaVerbBase: '必要です',
      patternPrefix: 'need',
    ),
  ];

  static const List<({
    String itemId,
    String defArt,
    String surface,
    String ja,
  })> _places = [
    (itemId: 'noun_escuela', defArt: 'la', surface: 'escuela', ja: '学校'),
    (itemId: 'noun_oficina', defArt: 'la', surface: 'oficina', ja: 'オフィス'),
    (itemId: 'noun_parque', defArt: 'el', surface: 'parque', ja: '公園'),
    (itemId: 'noun_ciudad', defArt: 'la', surface: 'ciudad', ja: '街'),
    (itemId: 'noun_tienda', defArt: 'la', surface: 'tienda', ja: '店'),
    (itemId: 'noun_playa', defArt: 'la', surface: 'playa', ja: 'ビーチ'),
  ];

  static const List<({String itemId, String es, String ja})> _freqAdverbs = [
    (itemId: 'adv_siempre', es: 'siempre', ja: 'いつも'),
    (itemId: 'daily_hoy', es: 'hoy', ja: '今日'),
    (itemId: 'adv_ahora', es: 'ahora', ja: '今'),
  ];

  /// [anchorFormId] を含む、かつ全構成形態が [isFormEligible] を満たす文章候補を生成する。
  static List<GeneratedSentenceCandidate> candidatesForForm({
    required String anchorFormId,
    required ContentRepository content,
    required bool Function(String formId) isFormEligible,
    int targetDifficulty = 1,
    int maxCandidates = 24,
  }) {
    final catalog = FormCatalog.of(content);
    final anchorEntry = catalog.formById(anchorFormId);
    if (anchorEntry == null) return const [];

    final all = <GeneratedSentenceCandidate>[];

    bool canUseAll(List<FormTargetOccurrence> occs) {
      if (!occs.any((o) => o.formId == anchorFormId)) return false;
      for (final o in occs) {
        if (content.itemById(o.itemId) == null) return false;
        if (catalog.formById(o.formId) == null) return false;
        if (!isFormEligible(o.formId)) return false;
      }
      return true;
    }

    void addIfEligible(GeneratedSentenceCandidate? c) {
      if (c == null) return;
      if (all.length >= maxCandidates * 3) return;
      if (canUseAll(c.formOccurrences)) {
        all.add(c);
      }
    }

    final anchorItem = anchorEntry.itemId;

    // 1. 所有（tener）：肯定・複数・否定・疑問・形容詞つき
    if (anchorItem == 'verb_tener' ||
        _countableObjects.any((n) => n.itemId == anchorItem) ||
        _descriptiveAdjs.any((a) => a.itemId == anchorItem) ||
        _subjects.any((s) => s.itemId == anchorItem)) {
      for (final subj in _subjects) {
        final vFormId = WordFormEntry.makeId('verb_tener', subj.verbTag);
        final vEntry = catalog.formById(vFormId);
        if (vEntry == null) continue;
        final vEs = vEntry.surface;

        for (final obj in _countableObjects) {
          final objSgId = WordFormEntry.makeId(obj.itemId, 'singular');
          final baseOccs = [
            FormTargetOccurrence(
                formId: WordFormEntry.makeId(subj.itemId, 'base'),
                itemId: subj.itemId,
                surface: subj.es),
            FormTargetOccurrence(
                formId: vFormId, itemId: 'verb_tener', surface: vEs),
            FormTargetOccurrence(
                formId: objSgId, itemId: obj.itemId, surface: obj.sg),
          ];

          // 基本短文：Yo tengo un perro.
          addIfEligible(_makeCandidate(
            id: 'poss_${subj.itemId}_${obj.itemId}',
            promptJa: '${subj.ja}${obj.ja}を飼っています／持っています。',
            answerEs: '${_cap(subj.es)} $vEs ${obj.indefSg} ${obj.sg}.',
            accepted: [
              if (subj.canOmit) '${_cap(vEs)} ${obj.indefSg} ${obj.sg}.',
            ],
            explanationJa:
                '主語「${subj.es}」に合わせて tener の活用形は $vEs。名詞「${obj.sg}」は ${obj.indefSg} ${obj.sg}。',
            patternTag: 'possession_affirm',
            difficultyTier: 1,
            occs: baseOccs,
            level: 1,
          ));

          // 疑問文：¿Tienes un perro?
          addIfEligible(_makeCandidate(
            id: 'poss_q_${subj.itemId}_${obj.itemId}',
            promptJa: '${subj.ja}${obj.ja}を持っていますか？',
            answerEs: '¿${_cap(subj.es)} $vEs ${obj.indefSg} ${obj.sg}?',
            accepted: [
              '¿${_cap(vEs)} ${obj.indefSg} ${obj.sg}?',
            ],
            explanationJa:
                '疑問文は ¿...? で囲み、主語「${subj.es}」に対応する活用形 $vEs を使用します。',
            patternTag: 'possession_question',
            difficultyTier: 3,
            occs: baseOccs,
            level: 1,
          ));

          // 否定文：Ella no tiene un perro.
          if (content.itemById('adv_no') != null) {
            addIfEligible(_makeCandidate(
              id: 'poss_neg_${subj.itemId}_${obj.itemId}',
              promptJa: '${subj.ja}${obj.ja}を持っていません。',
              answerEs: '${_cap(subj.es)} no $vEs ${obj.indefSg} ${obj.sg}.',
              accepted: [
                if (subj.canOmit) 'No $vEs ${obj.indefSg} ${obj.sg}.',
              ],
              explanationJa: '否定の no を動詞 $vEs の直前に置きます。',
              patternTag: 'possession_neg',
              difficultyTier: 3,
              occs: [
                ...baseOccs,
                FormTargetOccurrence(
                    formId: WordFormEntry.makeId('adv_no', 'base'),
                    itemId: 'adv_no',
                    surface: 'no'),
              ],
              level: 1,
            ));
          }

          // 形容詞つき（性・数一致）：Yo tengo un perro grande.
          for (final adj in _descriptiveAdjs) {
            final picked = adj.pick(isFem: obj.isFem, isPlural: false);
            final adjFormId = WordFormEntry.makeId(adj.itemId, picked.formTag);
            addIfEligible(_makeCandidate(
              id: 'poss_adj_${subj.itemId}_${obj.itemId}_${adj.itemId}',
              promptJa: '${subj.ja}${adj.ja}${obj.ja}を持っています。',
              answerEs:
                  '${_cap(subj.es)} $vEs ${obj.indefSg} ${obj.sg} ${picked.surface}.',
              accepted: [
                if (subj.canOmit)
                  '${_cap(vEs)} ${obj.indefSg} ${obj.sg} ${picked.surface}.',
              ],
              explanationJa:
                  '名詞 ${obj.sg}（${obj.isFem ? '女性' : '男性'}単数）に合わせて形容詞は ${picked.surface}。',
              patternTag: 'possession_adj',
              difficultyTier: 2,
              occs: [
                ...baseOccs,
                FormTargetOccurrence(
                  formId: adjFormId,
                  itemId: adj.itemId,
                  surface: picked.surface,
                ),
              ],
              level: 2,
            ));
          }
        }
      }
    }

    // 2. 属性・職業（ser）：単数・複数一致
    if (anchorItem == 'intro_ser' ||
        _roleNouns.any((r) => r.itemId == anchorItem) ||
        _subjects.any((s) => s.itemId == anchorItem)) {
      for (final subj in _subjects) {
        final vFormId = WordFormEntry.makeId('intro_ser', subj.verbTag);
        final vEntry = catalog.formById(vFormId);
        if (vEntry == null) continue;
        final vEs = vEntry.surface;

        for (final role in _roleNouns) {
          final roleFormTag = subj.isPlural ? 'plural' : 'singular';
          final roleFormId = WordFormEntry.makeId(role.itemId, roleFormTag);
          final roleEntry = catalog.formById(roleFormId);
          if (roleEntry == null) continue;
          final rEs = roleEntry.surface;

          addIfEligible(_makeCandidate(
            id: 'ser_${subj.itemId}_${role.itemId}',
            promptJa: '${subj.ja}${role.ja}です。',
            answerEs: '${_cap(subj.es)} $vEs $rEs.',
            accepted: [
              if (subj.canOmit) '${_cap(vEs)} $rEs.',
            ],
            explanationJa:
                '主語「${subj.es}」に合わせて ser は $vEs、名詞は${subj.isPlural ? '複数' : '単数'}形 $rEs。',
            patternTag: 'attribute_ser',
            difficultyTier: 1,
            occs: [
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(subj.itemId, 'base'),
                  itemId: subj.itemId,
                  surface: subj.es),
              FormTargetOccurrence(
                  formId: vFormId, itemId: 'intro_ser', surface: vEs),
              FormTargetOccurrence(
                  formId: roleFormId, itemId: role.itemId, surface: rEs),
            ],
            level: 1,
          ));
        }
      }
    }

    // 3. 状態・場所（estar）
    if (anchorItem == 'verb_estar' ||
        _stateAdjs.any((a) => a.itemId == anchorItem) ||
        _places.any((p) => p.itemId == anchorItem) ||
        anchorItem == 'adv_bien' ||
        anchorItem == 'adv_aqui' ||
        _subjects.any((s) => s.itemId == anchorItem)) {
      for (final subj in _subjects) {
        final vFormId = WordFormEntry.makeId('verb_estar', subj.verbTag);
        final vEntry = catalog.formById(vFormId);
        if (vEntry == null) continue;
        final vEs = vEntry.surface;

        if (content.itemById('adv_bien') != null) {
          addIfEligible(_makeCandidate(
            id: 'estar_bien_${subj.itemId}',
            promptJa: '${subj.ja}元気です。',
            answerEs: '${_cap(subj.es)} $vEs bien.',
            accepted: [if (subj.canOmit) '${_cap(vEs)} bien.'],
            explanationJa: '一時的な状態・体調には estar（$vEs）を使います。',
            patternTag: 'state_estar',
            difficultyTier: 1,
            occs: [
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(subj.itemId, 'base'),
                  itemId: subj.itemId,
                  surface: subj.es),
              FormTargetOccurrence(
                  formId: vFormId, itemId: 'verb_estar', surface: vEs),
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId('adv_bien', 'base'),
                  itemId: 'adv_bien',
                  surface: 'bien'),
            ],
            level: 1,
          ));
        }

        for (final adj in _stateAdjs) {
          final picked = adj.pick(isFem: subj.isFem, isPlural: subj.isPlural);
          addIfEligible(_makeCandidate(
            id: 'estar_${subj.itemId}_${adj.itemId}',
            promptJa: '${subj.ja}${adj.ja}です。',
            answerEs: '${_cap(subj.es)} $vEs ${picked.surface}.',
            accepted: [if (subj.canOmit) '${_cap(vEs)} ${picked.surface}.'],
            explanationJa:
                '主語「${subj.es}」に合わせて estar は $vEs、形容詞は ${picked.surface}。',
            patternTag: 'state_estar_adj',
            difficultyTier: 2,
            occs: [
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(subj.itemId, 'base'),
                  itemId: subj.itemId,
                  surface: subj.es),
              FormTargetOccurrence(
                  formId: vFormId, itemId: 'verb_estar', surface: vEs),
              FormTargetOccurrence(
                formId: WordFormEntry.makeId(adj.itemId, picked.formTag),
                itemId: adj.itemId,
                surface: picked.surface,
              ),
            ],
            level: 2,
          ));
        }

        for (final place in _places) {
          addIfEligible(_makeCandidate(
            id: 'estar_loc_${subj.itemId}_${place.itemId}',
            promptJa: '${subj.ja}${place.ja}にいます。',
            answerEs:
                '${_cap(subj.es)} $vEs en ${place.defArt} ${place.surface}.',
            accepted: [
              if (subj.canOmit)
                '${_cap(vEs)} en ${place.defArt} ${place.surface}.',
            ],
            explanationJa: '場所には estar（$vEs）+ en + 名詞を使います。',
            patternTag: 'location_estar',
            difficultyTier: 2,
            occs: [
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(subj.itemId, 'base'),
                  itemId: subj.itemId,
                  surface: subj.es),
              FormTargetOccurrence(
                  formId: vFormId, itemId: 'verb_estar', surface: vEs),
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId('prep_en', 'base'),
                  itemId: 'prep_en',
                  surface: 'en'),
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(place.itemId, 'singular'),
                  itemId: place.itemId,
                  surface: place.surface),
            ],
            level: 2,
          ));
        }
      }
    }

    // 4. 日常行動（肯定・否定・頻度副詞）
    for (final act in _dailyActions) {
      if (anchorItem != act.verbId &&
          anchorItem != act.objItemId &&
          !_subjects.any((s) => s.itemId == anchorItem) &&
          !_freqAdverbs.any((f) => f.itemId == anchorItem)) {
        continue;
      }
      final objFormTag =
          catalog.formById(WordFormEntry.makeId(act.objItemId, 'singular')) !=
                  null
              ? 'singular'
              : 'base';
      final objFormId = WordFormEntry.makeId(act.objItemId, objFormTag);
      final objBareSurface = act.objEs.startsWith('un ')
          ? act.objEs.substring(3)
          : act.objEs;

      for (final subj in _subjects) {
        final vFormId = WordFormEntry.makeId(act.verbId, subj.verbTag);
        final vEntry = catalog.formById(vFormId);
        if (vEntry == null) continue;
        final vEs = vEntry.surface;

        final baseOccs = [
          FormTargetOccurrence(
              formId: WordFormEntry.makeId(subj.itemId, 'base'),
              itemId: subj.itemId,
              surface: subj.es),
          FormTargetOccurrence(
              formId: vFormId, itemId: act.verbId, surface: vEs),
          FormTargetOccurrence(
              formId: objFormId, itemId: act.objItemId, surface: objBareSurface),
        ];

        addIfEligible(_makeCandidate(
          id: 'act_${act.patternPrefix}_${subj.itemId}_${act.objItemId}',
          promptJa: '${subj.ja}${act.objJa}を${act.jaVerbBase}。',
          answerEs: '${_cap(subj.es)} $vEs ${act.objEs}.',
          accepted: [if (subj.canOmit) '${_cap(vEs)} ${act.objEs}.'],
          explanationJa: '主語「${subj.es}」に対応する活用形は $vEs。',
          patternTag: 'daily_${act.patternPrefix}',
          difficultyTier: 1,
          occs: baseOccs,
          level: 1,
        ));

        for (final adv in _freqAdverbs) {
          addIfEligible(_makeCandidate(
            id: 'act_adv_${act.patternPrefix}_${subj.itemId}_${act.objItemId}_${adv.itemId}',
            promptJa: '${subj.ja}${adv.ja}${act.objJa}を${act.jaVerbBase}。',
            answerEs: '${_cap(subj.es)} ${adv.es} $vEs ${act.objEs}.',
            accepted: [
              '${_cap(subj.es)} $vEs ${act.objEs} ${adv.es}.',
              if (subj.canOmit) '${_cap(adv.es)} $vEs ${act.objEs}.',
            ],
            explanationJa: '副詞「${adv.es}」を添えた表現です。動詞活用は $vEs。',
            patternTag: 'daily_adv_${act.patternPrefix}',
            difficultyTier: 2,
            occs: [
              ...baseOccs,
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId(adv.itemId, 'base'),
                  itemId: adv.itemId,
                  surface: adv.es),
            ],
            level: 2,
          ));
        }

        if (content.itemById('adv_no') != null) {
          addIfEligible(_makeCandidate(
            id: 'act_neg_${act.patternPrefix}_${subj.itemId}_${act.objItemId}',
            promptJa: '${subj.ja}${act.objJa}を${act.jaVerbBase.replaceFirst('ます', 'ません')}。',
            answerEs: '${_cap(subj.es)} no $vEs ${act.objEs}.',
            accepted: [if (subj.canOmit) 'No $vEs ${act.objEs}.'],
            explanationJa: '否定の no を動詞 $vEs の前に置きます。',
            patternTag: 'daily_neg_${act.patternPrefix}',
            difficultyTier: 3,
            occs: [
              ...baseOccs,
              FormTargetOccurrence(
                  formId: WordFormEntry.makeId('adv_no', 'base'),
                  itemId: 'adv_no',
                  surface: 'no'),
            ],
            level: 2,
          ));
        }
      }
    }

    // 5. 居住・勤務（vivir / trabajar）
    if (anchorItem == 'verb_vivir' ||
        anchorItem == 'intro_trabajar' ||
        anchorItem == 'adv_aqui' ||
        _places.any((p) => p.itemId == anchorItem)) {
      for (final vId in ['verb_vivir', 'intro_trabajar']) {
        final vJa = vId == 'verb_vivir' ? '住んでいます' : '働いています';
        for (final subj in _subjects) {
          final vFormId = WordFormEntry.makeId(vId, subj.verbTag);
          final vEntry = catalog.formById(vFormId);
          if (vEntry == null) continue;
          final vEs = vEntry.surface;

          if (content.itemById('adv_aqui') != null) {
            addIfEligible(_makeCandidate(
              id: '${vId}_aqui_${subj.itemId}',
              promptJa: '${subj.ja}ここに$vJa。',
              answerEs: '${_cap(subj.es)} $vEs aquí.',
              accepted: [if (subj.canOmit) '${_cap(vEs)} aquí.'],
              explanationJa: '主語「${subj.es}」に合わせて動詞は $vEs。',
              patternTag: vId == 'verb_vivir' ? 'living_aqui' : 'working_aqui',
              difficultyTier: 1,
              occs: [
                FormTargetOccurrence(
                    formId: WordFormEntry.makeId(subj.itemId, 'base'),
                    itemId: subj.itemId,
                    surface: subj.es),
                FormTargetOccurrence(formId: vFormId, itemId: vId, surface: vEs),
                FormTargetOccurrence(
                    formId: WordFormEntry.makeId('adv_aqui', 'base'),
                    itemId: 'adv_aqui',
                    surface: 'aquí'),
              ],
              level: 1,
            ));
          }
        }
      }
    }

    // 6. 接続詞による複文（長期段階13〜15向け）
    if (targetDifficulty >= 3 &&
        (anchorItem == 'conj_y' ||
            anchorItem == 'verb_comer' ||
            anchorItem == 'verb_beber' ||
            anchorItem == 'noun_pan' ||
            anchorItem == 'noun_agua' ||
            anchorItem == 'noun_cafe')) {
      for (final subj in _subjects) {
        final eatId = WordFormEntry.makeId('verb_comer', subj.verbTag);
        final drinkId = WordFormEntry.makeId('verb_beber', subj.verbTag);
        final eat = catalog.formById(eatId)?.surface;
        final drink = catalog.formById(drinkId)?.surface;
        if (eat == null || drink == null) continue;
        addIfEligible(_makeCandidate(
          id: 'conj_eat_drink_${subj.itemId}',
          promptJa: '${subj.ja}パンを食べて、水を飲みます。',
          answerEs: '${_cap(subj.es)} $eat pan y $drink agua.',
          accepted: [
            if (subj.canOmit) '${_cap(eat)} pan y $drink agua.',
          ],
          explanationJa: '接続詞 y で2つの動詞（$eat / $drink）を同じ主語「${subj.es}」でつなぎます。',
          patternTag: 'conjunction_compound',
          difficultyTier: 4,
          occs: [
            FormTargetOccurrence(
                formId: WordFormEntry.makeId(subj.itemId, 'base'),
                itemId: subj.itemId,
                surface: subj.es),
            FormTargetOccurrence(
                formId: eatId, itemId: 'verb_comer', surface: eat),
            FormTargetOccurrence(
                formId: WordFormEntry.makeId('noun_pan', 'singular'),
                itemId: 'noun_pan',
                surface: 'pan'),
            FormTargetOccurrence(
                formId: WordFormEntry.makeId('conj_y', 'base'),
                itemId: 'conj_y',
                surface: 'y'),
            FormTargetOccurrence(
                formId: drinkId, itemId: 'verb_beber', surface: drink),
            FormTargetOccurrence(
                formId: WordFormEntry.makeId('noun_agua', 'singular'),
                itemId: 'noun_agua',
                surface: 'agua'),
          ],
          level: 2,
        ));
      }
    }

    // 目標難易度に近い順へ並べて上限件数を返す
    all.sort((a, b) {
      final da = (a.difficultyTier - targetDifficulty).abs();
      final db = (b.difficultyTier - targetDifficulty).abs();
      return da.compareTo(db);
    });
    return all.take(maxCandidates).toList(growable: false);
  }

  static GeneratedSentenceCandidate _makeCandidate({
    required String id,
    required String promptJa,
    required String answerEs,
    required List<String> accepted,
    required String explanationJa,
    required String patternTag,
    required int difficultyTier,
    required List<FormTargetOccurrence> occs,
    required int level,
  }) {
    final targetIds = <String>[];
    final wordForms = <String, List<String>>{};
    for (final occ in occs) {
      if (!targetIds.contains(occ.itemId)) {
        targetIds.add(occ.itemId);
      }
      wordForms.putIfAbsent(occ.itemId, () => []).add(occ.surface);
    }
    return GeneratedSentenceCandidate(
      question: Question(
        questionId: '${WordQuestionGenerator.tplIdPrefix}$id',
        promptJa: promptJa,
        answerEs: answerEs,
        acceptedAnswers: List.unmodifiable(accepted),
        explanationJa: explanationJa,
        targetItemIds: List.unmodifiable(targetIds),
        targetWordForms: Map.unmodifiable({
          for (final e in wordForms.entries)
            e.key: List<String>.unmodifiable(e.value.toSet()),
        }),
        sentenceLevel: level,
        questionType: QuestionType.sentence,
      ),
      patternTag: patternTag,
      difficultyTier: difficultyTier,
      formOccurrences: List.unmodifiable(occs),
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
