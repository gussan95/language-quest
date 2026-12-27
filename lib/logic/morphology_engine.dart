import '../data/word_question_generator.dart';
import '../models/learning_item.dart';
import '../models/morphology.dart';
import '../models/noun_gender.dart';
import '../models/question.dart';

/// 動詞の活用・名詞の性数変化・形容詞や所有形容詞などの変化学習と問題生成を担う。
///
/// - 規則動詞（-ar / -er / -ir）は共通ルールから自動生成し、将来の語彙追加にも対応する。
/// - 不規則動詞・語幹変化動詞・再帰動詞は検証済みデータを参照し、未確認語には推測生成を行わない。
/// - 名詞・形容詞・決定詞は性別・単複・不可算・不変化を厳密に判定し、存在しない変化形を作らない。
/// - すべての変化形・活用形は元単語の [LearningItem.itemId] を共有する。
class MorphologyEngine {
  MorphologyEngine._();

  static const Set<String> _gustarTypeIds = {
    'daily_gustar',
    'verb_encantar',
    'verb_costar',
    'verb_importar',
    'verb_interesar',
    'verb_molestar',
    'verb_ocurrir',
    'verb_resultar',
  };

  /// 検証済み 5 主語非規則・語幹変化・再帰動詞テーブル（[yo, tú, él/ella/ud, nosotros, ellos/uds]）
  static const Map<String,
          ({VerbConjugationKind kind, List<String> forms, String note})>
      _verbOverrides = {
    'intro_ser': (
      kind: VerbConjugationKind.irregular,
      forms: ['soy', 'eres', 'es', 'somos', 'son'],
      note: '主語によって大きく形が変わる基本の不規則動詞です。',
    ),
    'verb_ir': (
      kind: VerbConjugationKind.irregular,
      forms: ['voy', 'vas', 'va', 'vamos', 'van'],
      note: '原形 ir とは全く異なる v- の形に変わる完全不規則動詞です。',
    ),
    'verb_estar': (
      kind: VerbConjugationKind.irregular,
      forms: ['estoy', 'estás', 'está', 'estamos', 'están'],
      note: 'yo が estoy になり、tú・él・ellos にはアクセント記号が付きます。',
    ),
    'verb_haber': (
      kind: VerbConjugationKind.impersonal,
      forms: ['hay', 'hay', 'hay', 'hay', 'hay'],
      note: '存在を表す場合は主語に関係なく常に hay（〜がある／いる）を使います。',
    ),
    'verb_tener': (
      kind: VerbConjugationKind.irregular,
      forms: ['tengo', 'tienes', 'tiene', 'tenemos', 'tienen'],
      note: 'yo が tengo になり、tú・él・ellos は語幹の e が ie に変化します。',
    ),
    'verb_venir': (
      kind: VerbConjugationKind.irregular,
      forms: ['vengo', 'vienes', 'viene', 'venimos', 'vienen'],
      note: 'yo が vengo になり、tú・él・ellos は語幹の e が ie に変化します。',
    ),
    'verb_hacer': (
      kind: VerbConjugationKind.irregular,
      forms: ['hago', 'haces', 'hace', 'hacemos', 'hacen'],
      note: 'yo だけ hago に変わり、その他は規則動詞 -er 型と同じ変化をします。',
    ),
    'verb_poner': (
      kind: VerbConjugationKind.irregular,
      forms: ['pongo', 'pones', 'pone', 'ponemos', 'ponen'],
      note: 'yo だけ pongo に変わり、その他は規則動詞 -er 型と同じ変化をします。',
    ),
    'verb_salir': (
      kind: VerbConjugationKind.irregular,
      forms: ['salgo', 'sales', 'sale', 'salimos', 'salen'],
      note: 'yo だけ salgo に変わり、その他は規則動詞 -ir 型と同じ変化をします。',
    ),
    'verb_traer': (
      kind: VerbConjugationKind.irregular,
      forms: ['traigo', 'traes', 'trae', 'traemos', 'traen'],
      note: 'yo だけ traigo に変わり、その他は規則動詞 -er 型と同じ変化をします。',
    ),
    'verb_saber': (
      kind: VerbConjugationKind.irregular,
      forms: ['sé', 'sabes', 'sabe', 'sabemos', 'saben'],
      note: 'yo だけ特殊な形 sé になります（その他は規則型です）。',
    ),
    'verb_dar': (
      kind: VerbConjugationKind.irregular,
      forms: ['doy', 'das', 'da', 'damos', 'dan'],
      note: 'yo が doy になり、他は -ar 型に似た形（アクセントなし）です。',
    ),
    'verb_ver': (
      kind: VerbConjugationKind.irregular,
      forms: ['veo', 'ves', 've', 'vemos', 'ven'],
      note: 'yo が veo になり、単音節のためアクセント記号は付きません。',
    ),
    'verb_conocer': (
      kind: VerbConjugationKind.irregular,
      forms: ['conozco', 'conoces', 'conoce', 'conocemos', 'conocen'],
      note: 'yo だけ語尾が -zco（conozco）に変化します。',
    ),
    'verb_agradecer': (
      kind: VerbConjugationKind.irregular,
      forms: ['agradezco', 'agradeces', 'agradece', 'agradecemos', 'agradecen'],
      note: 'yo だけ語尾が -zco（agradezco）に変化します。',
    ),
    'verb_parecer': (
      kind: VerbConjugationKind.irregular,
      forms: ['parezco', 'pareces', 'parece', 'parecemos', 'parecen'],
      note: 'yo だけ語尾が -zco（parezco）に変化します。',
    ),
    'verb_decir': (
      kind: VerbConjugationKind.irregular,
      forms: ['digo', 'dices', 'dice', 'decimos', 'dicen'],
      note: 'yo が digo になり、tú・él・ellos は e が i に変化します。',
    ),
    'verb_oir': (
      kind: VerbConjugationKind.irregular,
      forms: ['oigo', 'oyes', 'oye', 'oímos', 'oyen'],
      note: 'yo が oigo、tú・él・ellos は y が入り、nosotros は oímos になります。',
    ),
    // e -> ie 語幹変化
    'verb_querer': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['quiero', 'quieres', 'quiere', 'queremos', 'quieren'],
      note: '語幹の e が ie に変わります（nosotros の queremos は元の e のまま変化しません）。',
    ),
    'verb_empezar': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['empiezo', 'empiezas', 'empieza', 'empezamos', 'empiezan'],
      note: '語幹の e が ie に変わります（nosotros は empezamos のままです）。',
    ),
    'verb_pensar': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['pienso', 'piensas', 'piensa', 'pensamos', 'piensan'],
      note: '語幹の e が ie に変わります（nosotros は pensamos のままです）。',
    ),
    'verb_entender': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['entiendo', 'entiendes', 'entiende', 'entendemos', 'entienden'],
      note: '語幹の e が ie に変わります（nosotros は entendemos のままです）。',
    ),
    'verb_cerrar': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['cierro', 'cierras', 'cierra', 'cerramos', 'cierran'],
      note: '語幹の e が ie に変わります（nosotros は cerramos のままです）。',
    ),
    'verb_preferir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['prefiero', 'prefieres', 'prefiere', 'preferimos', 'prefieren'],
      note: '語幹の2番目の e が ie に変わります（nosotros は preferimos のままです）。',
    ),
    'verb_encender': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['enciendo', 'enciendes', 'enciende', 'encendemos', 'encienden'],
      note: '語幹の e が ie に変わります（nosotros は encendemos のままです）。',
    ),
    'verb_perder': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['pierdo', 'pierdes', 'pierde', 'perdemos', 'pierden'],
      note: '語幹の e が ie に変わります（nosotros は perdemos のままです）。',
    ),
    'verb_sentir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['siento', 'sientes', 'siente', 'sentimos', 'sienten'],
      note: '語幹の e が ie に変わります（nosotros は sentimos のままです）。',
    ),
    'verb_mentir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['miento', 'mientes', 'miente', 'mentimos', 'mienten'],
      note: '語幹の e が ie に変わります（nosotros は mentimos のままです）。',
    ),
    // o -> ue 語幹変化
    'verb_dormir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['duermo', 'duermes', 'duerme', 'dormimos', 'duermen'],
      note: '語幹の o が ue に変わります（nosotros は dormimos のままです）。',
    ),
    'verb_poder': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['puedo', 'puedes', 'puede', 'podemos', 'pueden'],
      note: '語幹の o が ue に変わります（nosotros は podemos のままです）。',
    ),
    'verb_volver': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['vuelvo', 'vuelves', 'vuelve', 'volvemos', 'vuelven'],
      note: '語幹の o が ue に変わります（nosotros は volvemos のままです）。',
    ),
    'verb_encontrar': (
      kind: VerbConjugationKind.stemChanging,
      forms: [
        'encuentro',
        'encuentras',
        'encuentra',
        'encontramos',
        'encuentran'
      ],
      note: '語幹の o が ue に変わります（nosotros は encontramos のままです）。',
    ),
    'verb_recordar': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['recuerdo', 'recuerdas', 'recuerda', 'recordamos', 'recuerdan'],
      note: '語幹の o が ue に変わります（nosotros は recordamos のままです）。',
    ),
    'verb_probar': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['pruebo', 'pruebas', 'prueba', 'probamos', 'prueban'],
      note: '語幹の o が ue に変わります（nosotros は probamos のままです）。',
    ),
    // e -> i 語幹変化・綴り変化・アクセント変化
    'verb_pedir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['pido', 'pides', 'pide', 'pedimos', 'piden'],
      note: '語幹の e が i に変わります（nosotros は pedimos のままです）。',
    ),
    'verb_seguir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['sigo', 'sigues', 'sigue', 'seguimos', 'siguen'],
      note: '語幹の e が i に変わり、yo は発音のため sigo（u なし）になります。',
    ),
    'verb_elegir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['elijo', 'eliges', 'elige', 'elegimos', 'eligen'],
      note: '語幹の e が i に変わり、yo は発音のため g が j（elijo）になります。',
    ),
    'verb_reir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['río', 'ríes', 'ríe', 'reímos', 'ríen'],
      note: 'e が i に変わり、nosotros 以外の現在形と reímos にアクセント記号が付きます。',
    ),
    'verb_sonreir': (
      kind: VerbConjugationKind.stemChanging,
      forms: ['sonrío', 'sonríes', 'sonríe', 'sonreímos', 'sonríen'],
      note: 'e が i に変わり、アクセント記号 í が付きます。',
    ),
    'verb_enviar': (
      kind: VerbConjugationKind.irregular,
      forms: ['envío', 'envías', 'envía', 'enviamos', 'envían'],
      note: 'nosotros 以外では í にアクセント記号が付きます（envío など）。',
    ),
    'verb_confiar': (
      kind: VerbConjugationKind.irregular,
      forms: ['confío', 'confías', 'confía', 'confiamos', 'confían'],
      note: 'nosotros 以外では í にアクセント記号が付きます（confío など）。',
    ),
    'verb_prohibir': (
      kind: VerbConjugationKind.irregular,
      forms: ['prohíbo', 'prohíbes', 'prohíbe', 'prohibimos', 'prohíben'],
      note: 'nosotros 以外では í にアクセント記号が付きます（prohíbo など）。',
    ),
    // 再帰動詞（14語）
    'intro_llamarse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: ['me llamo', 'te llamas', 'se llama', 'nos llamamos', 'se llaman'],
      note: '再帰代名詞（me / te / se / nos / se）を動詞の前に置き、動詞自体は規則 -ar 型で変化します。',
    ),
    'verb_levantarse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: [
        'me levanto',
        'te levantas',
        'se levanta',
        'nos levantamos',
        'se levantan'
      ],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_ducharse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: ['me ducho', 'te duchas', 'se ducha', 'nos duchamos', 'se duchan'],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_preocuparse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: [
        'me preocupo',
        'te preocupas',
        'se preocupa',
        'nos preocupamos',
        'se preocupan'
      ],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_quedarse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: ['me quedo', 'te quedas', 'se queda', 'nos quedamos', 'se quedan'],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_casarse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: ['me caso', 'te casas', 'se casa', 'nos casamos', 'se casan'],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_separarse': (
      kind: VerbConjugationKind.reflexiveRegular,
      forms: [
        'me separo',
        'te separas',
        'se separa',
        'nos separamos',
        'se separan'
      ],
      note: '再帰代名詞を前に置き、動詞部分は規則 -ar 型と同じに変化します。',
    ),
    'verb_sentirse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: [
        'me siento',
        'te sientes',
        'se siente',
        'nos sentimos',
        'se sienten'
      ],
      note: '再帰代名詞を伴い、語幹の e が ie に変化します（nosotros は nos sentimos）。',
    ),
    'verb_sentarse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: [
        'me siento',
        'te sientas',
        'se sienta',
        'nos sentamos',
        'se sientan'
      ],
      note: '再帰代名詞を伴い、語幹の e が ie に変化します（nosotros は nos sentamos）。',
    ),
    'verb_acostarse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: [
        'me acuesto',
        'te acuestas',
        'se acuesta',
        'nos acostamos',
        'se acuestan'
      ],
      note: '再帰代名詞を伴い、語幹の o が ue に変化します（nosotros は nos acostamos）。',
    ),
    'verb_despertarse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: [
        'me despierto',
        'te despiertas',
        'se despierta',
        'nos despertamos',
        'se despiertan'
      ],
      note: '再帰代名詞を伴い、語幹の e が ie に変化します（nosotros は nos despertamos）。',
    ),
    'verb_vestirse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: ['me visto', 'te vistes', 'se viste', 'nos vestimos', 'se visten'],
      note: '再帰代名詞を伴い、語幹の e が i に変化します（nosotros は nos vestimos）。',
    ),
    'verb_despedirse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: [
        'me despido',
        'te despides',
        'se despide',
        'nos despedimos',
        'se despiden'
      ],
      note: '再帰代名詞を伴い、語幹の e が i に変化します（nosotros は nos despedimos）。',
    ),
    'verb_reunirse': (
      kind: VerbConjugationKind.reflexiveIrregular,
      forms: ['me reúno', 'te reúnes', 'se reúne', 'nos reunimos', 'se reúnen'],
      note: '再帰代名詞を伴い、nosotros 以外で u にアクセント記号 ú が付きます。',
    ),
  };

  /// 主語別例文に自然な短い目的語・補語を添える検証済みマップ
  static const Map<String, ({String objEs, String meaningJa})> _verbObjects = {
    'verb_comer': (objEs: 'pan', meaningJa: 'パンを食べる'),
    'verb_beber': (objEs: 'agua', meaningJa: '水を飲む'),
    'verb_hablar': (objEs: 'español', meaningJa: 'スペイン語を話す'),
    'verb_estudiar': (objEs: 'español', meaningJa: 'スペイン語を勉強する'),
    'verb_vivir': (objEs: 'aquí', meaningJa: 'ここに住む'),
    'intro_trabajar': (objEs: 'aquí', meaningJa: 'ここで働く'),
    'verb_leer': (objEs: 'un libro', meaningJa: '本を読む'),
    'verb_escribir': (objEs: 'una carta', meaningJa: '手紙を書く'),
    'verb_querer': (objEs: 'café', meaningJa: 'コーヒーが欲しい'),
    'verb_tener': (objEs: 'tiempo', meaningJa: '時間がある'),
    'verb_ir': (objEs: 'a casa', meaningJa: '家に帰る'),
    'verb_estar': (objEs: 'bien', meaningJa: '元気である'),
    'intro_ser': (objEs: 'amable', meaningJa: '親切である'),
    'verb_hacer': (objEs: 'la tarea', meaningJa: '宿題をする'),
    'verb_ver': (objEs: 'la casa', meaningJa: '家を見る'),
    'verb_dormir': (objEs: 'bien', meaningJa: 'よく眠る'),
    'verb_comprar': (objEs: 'fruta', meaningJa: '果物を買う'),
    'daily_necesitar': (objEs: 'ayuda', meaningJa: '助けを必要とする'),
    'verb_escuchar': (objEs: 'música', meaningJa: '音楽を聴く'),
    'verb_mirar': (objEs: 'el reloj', meaningJa: '時計を見る'),
    'verb_tomar': (objEs: 'té', meaningJa: 'お茶を飲む'),
    'verb_buscar': (objEs: 'la llave', meaningJa: '鍵を探す'),
    'verb_abrir': (objEs: 'la puerta', meaningJa: 'ドアを開ける'),
    'verb_cerrar': (objEs: 'la puerta', meaningJa: 'ドアを閉める'),
    'verb_aprender': (objEs: 'español', meaningJa: 'スペイン語を学ぶ'),
    'verb_entender': (objEs: 'la lección', meaningJa: 'レッスンを理解する'),
    'verb_sentirse': (objEs: 'bien', meaningJa: '気分が良い'),
    'verb_levantarse': (objEs: 'temprano', meaningJa: '早起きする'),
  };

  /// 不変化の決定詞・代名詞以外で変化形を持つ特殊語（学習カード用）
  static const Map<String,
          ({String titleJa, String noteJa, List<(String, String)> entries})>
      _specialInflections = {
    'det_mi': (
      titleJa: '所有形容詞 mi の単数・複数変化',
      noteJa: '後ろに続く名詞の数に合わせて変化します（性別による違いはありません）。',
      entries: [('単数の名詞の前', 'mi'), ('複数の名詞の前', 'mis')],
    ),
    'det_tu': (
      titleJa: '所有形容詞 tu の単数・複数変化',
      noteJa: '後ろに続く名詞の数に合わせて変化します。アクセント記号のない tu を使います。',
      entries: [('単数の名詞の前', 'tu'), ('複数の名詞の前', 'tus')],
    ),
    'det_su': (
      titleJa: '所有形容詞 su の単数・複数変化',
      noteJa: '「彼の・彼女の・あなたの・彼らの」すべてで、後ろの名詞の単数・複数に合わせます。',
      entries: [('単数の名詞の前', 'su'), ('複数の名詞の前', 'sus')],
    ),
    'det_nuestro': (
      titleJa: '所有形容詞 nuestro の性・数変化',
      noteJa: '後ろの名詞の性別と単数・複数の両方に合わせて4通りに変化します。',
      entries: [
        ('男性単数', 'nuestro'),
        ('女性単数', 'nuestra'),
        ('男性複数', 'nuestros'),
        ('女性複数', 'nuestras'),
      ],
    ),
    'det_este': (
      titleJa: '指示詞 este の性・数変化',
      noteJa: '名詞の前に置く場合は性別・数で変化し、中性代名詞（これ）では esto になります。',
      entries: [
        ('男性単数', 'este'),
        ('女性単数', 'esta'),
        ('男性複数', 'estos'),
        ('女性複数', 'estas'),
        ('中性（これ）', 'esto'),
      ],
    ),
    'det_ese': (
      titleJa: '指示詞 ese の性・数変化',
      noteJa: '名詞の性・数で変化し、中性代名詞（それ）では eso になります。',
      entries: [
        ('男性単数', 'ese'),
        ('女性単数', 'esa'),
        ('男性複数', 'esos'),
        ('女性複数', 'esas'),
        ('中性（それ）', 'eso'),
      ],
    ),
    'det_aquel': (
      titleJa: '指示詞 aquel の性・数変化',
      noteJa: '名詞の性・数で変化し、中性代名詞（あれ）では aquello になります。',
      entries: [
        ('男性単数', 'aquel'),
        ('女性単数', 'aquella'),
        ('男性複数', 'aquellos'),
        ('女性複数', 'aquellas'),
        ('中性（あれ）', 'aquello'),
      ],
    ),
    'det_otro': (
      titleJa: 'otro の性・数変化',
      noteJa: '名詞の性・数に合わせて4通りに変化します（通常 un/una は付けません）。',
      entries: [
        ('男性単数', 'otro'),
        ('女性単数', 'otra'),
        ('男性複数', 'otros'),
        ('女性複数', 'otras'),
      ],
    ),
    'det_mismo': (
      titleJa: 'mismo の性・数変化',
      noteJa: '名詞の性・数に合わせて4通りに変化します。',
      entries: [
        ('男性単数', 'mismo'),
        ('女性単数', 'misma'),
        ('男性複数', 'mismos'),
        ('女性複数', 'mismas'),
      ],
    ),
    'pron_todo': (
      titleJa: 'todo の性・数変化',
      noteJa: '名詞の性・数に合わせて4通りに変化します。',
      entries: [
        ('男性単数・すべて', 'todo'),
        ('女性単数', 'toda'),
        ('男性複数', 'todos'),
        ('女性複数', 'todas'),
      ],
    ),
    'pron_nosotros': (
      titleJa: 'nosotros の性別による変化',
      noteJa: '男性のみ・男女混合なら nosotros、女性のみなら nosotras を使います。',
      entries: [('男性・男女混合', 'nosotros'), ('女性のみ', 'nosotras')],
    ),
    'ask_cuanto': (
      titleJa: 'cuánto の性・数変化',
      noteJa: '尋ねる名詞の性・数に合わせて変化します（いくら聞くときは cuánto）。',
      entries: [
        ('男性単数・いくら', 'cuánto'),
        ('女性単数', 'cuánta'),
        ('男性複数・いくつ', 'cuántos'),
        ('女性複数・いくつ', 'cuántas'),
      ],
    ),
    'ask_quien': (
      titleJa: 'quién の単数・複数変化',
      noteJa: '相手が複数人だと分かっている場合は quiénes を使います。',
      entries: [('単数', 'quién'), ('複数', 'quiénes')],
    ),
    'ask_cual': (
      titleJa: 'cuál の単数・複数変化',
      noteJa: '対象が複数の場合は cuáles を使います。',
      entries: [('単数', 'cuál'), ('複数', 'cuáles')],
    ),
  };

  /// 規則動詞（-ar / -er / -ir）の直説法現在形5活用を規則どおり生成する。
  /// [infinitive] が規則語尾で終わらない場合は null を返す。
  static List<VerbConjugationRow>? conjugateRegularPresent(
    LearningItem item,
  ) {
    final inf = item.word.trim();
    if (inf.length < 3 || inf.contains(' ')) {
      return null;
    }
    final stem = inf.substring(0, inf.length - 2);
    final List<String> endings;
    if (inf.endsWith('ar')) {
      endings = const ['o', 'as', 'a', 'amos', 'an'];
    } else if (inf.endsWith('er')) {
      endings = const ['o', 'es', 'e', 'emos', 'en'];
    } else if (inf.endsWith('ir')) {
      endings = const ['o', 'es', 'e', 'imos', 'en'];
    } else {
      return null;
    }
    return [
      for (var i = 0; i < VerbSubject.values.length; i++)
        VerbConjugationRow(
          subject: VerbSubject.values[i],
          form: '$stem${endings[i]}',
          stem: stem,
          ending: endings[i],
          meaningJa: _formatSubjectVerbJa(VerbSubject.values[i], item),
          exampleEs: _buildVerbExampleEs(
            item.itemId,
            VerbSubject.values[i],
            '$stem${endings[i]}',
          ),
          exampleJa: _buildVerbExampleJa(item, VerbSubject.values[i]),
          isIrregular: false,
        ),
    ];
  }

  /// [item] が動詞なら直説法現在形の活用パラダイムを返す。
  /// 推測による不正確な生成を防ぐため、テーブル未登録の不明な不規則動詞には null を返す。
  static VerbParadigm? verbParadigmFor(LearningItem item) {
    if (item.type != 'verb') {
      return null;
    }
    final inf = item.word.trim();

    if (item.itemId == 'verb_haber') {
      return VerbParadigm(
        itemId: item.itemId,
        infinitive: inf,
        kind: VerbConjugationKind.impersonal,
        explanationJa: '存在を表す「〜がある／いる」では主語にかかわらず常に hay を使います。',
        specialForms: [
          (
            labelJa: '存在を表す形（単数・複数共通）',
            formEs: 'hay',
            exampleEs: 'Hay un libro aquí.',
            exampleJa: 'ここに本が1冊あります。',
          ),
        ],
      );
    }

    if (_gustarTypeIds.contains(item.itemId)) {
      final sg = item.forms.firstWhere(
        (f) => f != inf && !f.endsWith('n'),
        orElse: () => '',
      );
      final pl = item.forms.firstWhere(
        (f) => f != inf && f.endsWith('n'),
        orElse: () => '',
      );
      if (sg.isEmpty || pl.isEmpty) {
        return null;
      }
      final tpl = _gustarTemplateFor(item, sg, pl);
      return VerbParadigm(
        itemId: item.itemId,
        infinitive: inf,
        kind: VerbConjugationKind.gustarType,
        explanationJa: tpl.note,
        specialForms: [
          (
            labelJa: '対象が単数のとき',
            formEs: sg,
            exampleEs: tpl.sgExEs,
            exampleJa: tpl.sgExJa,
          ),
          (
            labelJa: '対象が複数のとき',
            formEs: pl,
            exampleEs: tpl.plExEs,
            exampleJa: tpl.plExJa,
          ),
        ],
      );
    }

    final override = _verbOverrides[item.itemId];
    if (override != null) {
      final regExpected = _regularFormsOnly(
        inf.endsWith('se') ? inf.substring(0, inf.length - 2) : inf,
      );
      final isReflexive =
          override.kind == VerbConjugationKind.reflexiveRegular ||
              override.kind == VerbConjugationKind.reflexiveIrregular;
      final rows = <VerbConjugationRow>[];
      for (var i = 0; i < VerbSubject.values.length; i++) {
        final subject = VerbSubject.values[i];
        final form = override.forms[i];
        String? reflPron;
        String bareForm = form;
        if (isReflexive && form.contains(' ')) {
          final parts = form.split(' ');
          reflPron = parts.first;
          bareForm = parts.sublist(1).join(' ');
        }
        final regBare = regExpected?[i];
        final isIrreg = regBare != bareForm;
        final (stem, ending) = _splitStemAndEnding(bareForm, i);
        rows.add(VerbConjugationRow(
          subject: subject,
          form: form,
          reflexivePronoun: reflPron,
          stem: stem,
          ending: ending,
          meaningJa: _formatSubjectVerbJa(subject, item),
          exampleEs: _buildVerbExampleEs(item.itemId, subject, form),
          exampleJa: _buildVerbExampleJa(item, subject),
          isIrregular: isIrreg,
        ));
      }
      return VerbParadigm(
        itemId: item.itemId,
        infinitive: inf,
        kind: override.kind,
        explanationJa: override.note,
        rows: List.unmodifiable(rows),
      );
    }

    // テーブル未登録動詞：規則動詞（-ar/-er/-ir）に該当し、既存 forms とも矛盾しない場合のみ生成する
    final regRows = conjugateRegularPresent(item);
    if (regRows == null) {
      return null;
    }
    final expectedSet = {for (final r in regRows) r.form, inf};
    final forms = item.forms;
    final canVerifyAsRegular = item.itemId == 'verb_parar' ||
        forms.isEmpty ||
        (forms.length == 1 && forms.first == inf) ||
        (forms.length >= 5 && forms.every(expectedSet.contains));
    if (!canVerifyAsRegular) {
      return null;
    }
    final VerbConjugationKind kind;
    if (inf.endsWith('ar')) {
      kind = VerbConjugationKind.regularAr;
    } else if (inf.endsWith('er')) {
      kind = VerbConjugationKind.regularEr;
    } else {
      kind = VerbConjugationKind.regularIr;
    }
    return VerbParadigm(
      itemId: item.itemId,
      infinitive: inf,
      kind: kind,
      explanationJa:
          '${kind.labelJa}です。語幹（${inf.substring(0, inf.length - 2)}-）に決まった語尾を付けて変化します。',
      rows: List.unmodifiable(regRows),
    );
  }

  /// 通常定冠詞を付けない固有名詞トークン集合（`ChoiceQuestionBuilder.properNounTokens` 同期）。
  static const Set<String> _properNounTokens = {
    'maría',
    'carlos',
    'ryota',
    'pochi',
    'tokio',
    'españa',
    'colombia',
    'japón',
    'méxico',
    'argentina',
    'perú',
    'chile',
    'madrid',
    'lima',
    'bogotá',
    'ana',
    'luis',
    'pedro',
    'elena',
    'sofía',
    'juan',
    'mateo',
    'lucía',
    'carmen',
    'diego',
  };

  /// 名詞の学習・単語復習問題で定冠詞付き形式を必須とする対象か。
  /// 固有名詞（辞書登録・大文字始まり）や名詞以外の品詞には一律適用しない。
  static bool requiresDefiniteArticle(LearningItem item) {
    if (item.type != 'noun' || item.noun == null) {
      return false;
    }
    final word = item.word.trim();
    if (word.isEmpty) {
      return false;
    }
    final first = word[0];
    if (first == first.toUpperCase() && first != first.toLowerCase()) {
      return false;
    }
    if (_properNounTokens.contains(word.toLowerCase())) {
      return false;
    }
    return true;
  }

  /// 名詞の性・数・例外規則に基づいた定冠詞付き表記（例：`el hermano` / `los hermanos` / `el agua` / `las vacaciones`）。
  /// 複数形を持たない名詞に [plural] = true が指定されても無理に複数形は生成せず単数定冠詞付きを返す。
  static String definiteNounDisplay(
    LearningItem item, {
    bool plural = false,
  }) {
    final inf = nounInflectionFor(item);
    if (inf == null) {
      return item.word.trim();
    }
    if (inf.isAlwaysPlural) {
      return '${inf.defArticlePl} ${inf.singular}';
    }
    if (plural && inf.plural != null) {
      return '${inf.defArticlePl} ${inf.plural}';
    }
    return '${inf.defArticleSg} ${inf.singular}';
  }

  /// 定冠詞が必須の名詞を出題する際の日本語問題文（例：`息子（定冠詞つき）` / `息子（定冠詞つき・複数）`）。
  /// 対象外（名詞以外・固有名詞等）は [basePrompt] をそのまま返す。
  static String formatDefiniteArticlePrompt(
    LearningItem item, {
    String? basePrompt,
    String? detailLabel,
  }) {
    final base = (basePrompt ?? item.quizMeaningJa).trim();
    if (!requiresDefiniteArticle(item)) {
      return detailLabel == null || detailLabel.isEmpty
          ? base
          : '$base（$detailLabel）';
    }
    if (detailLabel == null || detailLabel.isEmpty) {
      return '$base（定冠詞つき）';
    }
    return '$base（定冠詞つき・$detailLabel）';
  }

  /// 名詞の性別・冠詞・単複変化データを返す。名詞以外は null。
  static NounInflection? nounInflectionFor(LearningItem item) {
    final noun = item.noun;
    if (item.type != 'noun' || noun == null) {
      return null;
    }
    final gender = noun.gender;
    final defSg = noun.article;
    final indefSg = defSg == 'el' ? 'un' : 'una';
    final defPl = gender == NounGender.masculine ? 'los' : 'las';
    final indefPl = gender == NounGender.masculine ? 'unos' : 'unas';

    if (item.itemId == 'noun_vacaciones') {
      return NounInflection(
        itemId: item.itemId,
        gender: gender,
        singular: item.word,
        plural: item.word,
        defArticleSg: defPl,
        defArticlePl: defPl,
        indefArticleSg: indefPl,
        indefArticlePl: indefPl,
        isAlwaysPlural: true,
        noteJa: '「休暇」は通常、常に複数形（$defPl ${item.word}）で使います。',
      );
    }

    const invariablePluralIds = {
      'noun_lunes',
      'noun_martes',
      'noun_miercoles',
      'noun_jueves',
      'noun_viernes',
      'noun_cumpleanos',
    };
    if (invariablePluralIds.contains(item.itemId)) {
      return NounInflection(
        itemId: item.itemId,
        gender: gender,
        singular: item.word,
        plural: item.word,
        defArticleSg: defSg,
        defArticlePl: defPl,
        indefArticleSg: indefSg,
        indefArticlePl: indefPl,
        isInvariablePlural: true,
        noteJa: '単数と複数で名詞の形は同じで、冠詞だけ（$defSg → $defPl）が変わります。',
      );
    }

    final plural = item.forms.length >= 2 ? item.forms[1] : null;
    String? note;
    if (gender == NounGender.feminine && defSg == 'el') {
      note = '女性名詞ですが、語頭の音を言いやすくするため単数では el / un を使います。';
    } else if (plural == null) {
      note = '主に単数形（不可算・抽象概念・固有名に近い表現）として使われる名詞です。';
    }
    return NounInflection(
      itemId: item.itemId,
      gender: gender,
      singular: item.word,
      plural: plural,
      defArticleSg: defSg,
      defArticlePl: defPl,
      indefArticleSg: indefSg,
      indefArticlePl: indefPl,
      noteJa: note,
    );
  }

  /// 形容詞の性・数変化データを返す。不変化・形容詞以外は null。
  static AdjectiveInflection? adjectiveInflectionFor(LearningItem item) {
    if (item.type != 'adjective') {
      return null;
    }
    final forms = item.forms;
    if (forms.length == 4) {
      final ms = forms[0];
      final fs = forms[1];
      final mp = forms[2];
      final fp = forms[3];
      return AdjectiveInflection(
        itemId: item.itemId,
        mascSg: ms,
        femSg: fs,
        mascPl: mp,
        femPl: fp,
        isGenderInvariable: false,
        examples: [
          (
            labelJa: '男性単数',
            spanish: 'un libro $ms',
            japanese: '${item.quizMeaningJa}本（1冊）'
          ),
          (
            labelJa: '女性単数',
            spanish: 'una casa $fs',
            japanese: '${item.quizMeaningJa}家（1軒）'
          ),
          (
            labelJa: '男性複数',
            spanish: 'unos libros $mp',
            japanese: '${item.quizMeaningJa}本（複数）'
          ),
          (
            labelJa: '女性複数',
            spanish: 'unas casas $fp',
            japanese: '${item.quizMeaningJa}家（複数）'
          ),
        ],
      );
    }
    if (forms.length == 2) {
      final sg = forms[0];
      final pl = forms[1];
      return AdjectiveInflection(
        itemId: item.itemId,
        mascSg: sg,
        femSg: null,
        mascPl: pl,
        femPl: null,
        isGenderInvariable: true,
        examples: [
          (
            labelJa: '単数（男女共通）',
            spanish: 'un libro $sg / una casa $sg',
            japanese: '${item.quizMeaningJa}本・家（単数）',
          ),
          (
            labelJa: '複数（男女共通）',
            spanish: 'unos libros $pl / unas casas $pl',
            japanese: '${item.quizMeaningJa}本・家（複数）',
          ),
        ],
      );
    }
    return null;
  }

  /// 所有形容詞・指示詞・変化あり代名詞/疑問詞の変化表（該当しなければ null）。
  static SimpleInflectionTable? simpleInflectionFor(LearningItem item) {
    final spec = _specialInflections[item.itemId];
    if (spec == null) {
      return null;
    }
    return SimpleInflectionTable(
      itemId: item.itemId,
      titleJa: spec.titleJa,
      noteJa: spec.noteJa,
      entries: [
        for (final (label, form) in spec.entries)
          (labelJa: label, formEs: form, exampleEs: null, exampleJa: null),
      ],
    );
  }

  /// この単語に対して活用・変化の問題（定着モードの追加問題や学習モード演習）を生成できるか。
  static bool canGenerateFormQuestions(LearningItem item) =>
      retentionFormQuestionsFor(item).isNotEmpty;

  /// 定着モード・学習モードで使用する活用形／品詞変化問題のリストを返す。
  /// [typingOnly] が true の場合は逆方向（西→日選択）を除外し、日→西（自力想起）のみを返す。
  static List<GeneratedFormQuestion> retentionFormQuestionsFor(
    LearningItem item, {
    bool typingOnly = false,
  }) {
    final result = <GeneratedFormQuestion>[];

    final paradigm = verbParadigmFor(item);
    if (paradigm != null) {
      if (paradigm.kind == VerbConjugationKind.impersonal) {
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.conjIdPrefix}${item.itemId}_hay',
            promptJa: '${item.quizMeaningJa}（存在を表す現在形）\n＿＿＿＿ un libro aquí.',
            answerEs: 'hay',
            explanationJa: 'Hay un libro aquí. = ここに本があります（原形：haber）',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId: const <String>['hay'],
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'conj_hay',
          blankTemplateEs: '＿＿＿＿ un libro aquí.',
          customDistractors: const ['haber', 'es', 'está'],
        ));
      } else if (paradigm.kind == VerbConjugationKind.gustarType) {
        final sg = paradigm.specialForms[0].formEs;
        final pl = paradigm.specialForms[1].formEs;
        final tpl = _gustarTemplateFor(item, sg, pl);
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.conjIdPrefix}${item.itemId}_3sg',
            promptJa: '${item.quizMeaningJa}（対象が単数）\n${tpl.sgBlank}',
            answerEs: sg,
            explanationJa: '${tpl.sgExEs}（対象が単数のときは $sg・原形：${item.word}）',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId: List<String>.unmodifiable([sg]),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'conj_3sg',
          blankTemplateEs: tpl.sgBlank,
          customDistractors: [pl, item.word],
        ));
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.conjIdPrefix}${item.itemId}_3pl',
            promptJa: '${item.quizMeaningJa}（対象が複数）\n${tpl.plBlank}',
            answerEs: pl,
            explanationJa: '${tpl.plExEs}（対象が複数のときは $pl・原形：${item.word}）',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId: List<String>.unmodifiable([pl]),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'conj_3pl',
          blankTemplateEs: tpl.plBlank,
          customDistractors: [sg, item.word],
        ));
      } else {
        final allForms = [for (final r in paradigm.rows) r.form];
        final allMeanings = [for (final r in paradigm.rows) r.meaningJa];
        for (final row in paradigm.rows) {
          final others = [
            for (final f in allForms)
              if (f != row.form) f,
          ];
          final accepted = <String>[
            '${row.subject.promptSubjectEs} ${row.form}.',
            if (row.subject == VerbSubject.elEllaUsted) ...[
              'Él ${row.form}.',
              'Usted ${row.form}.',
            ],
            if (row.subject == VerbSubject.ellosUstedes) 'Ustedes ${row.form}.',
          ];
          result.add(GeneratedFormQuestion(
            question: Question(
              questionId:
                  '${WordQuestionGenerator.conjIdPrefix}${item.itemId}_${row.subject.key}',
              promptJa:
                  '${row.meaningJa}。\n${row.subject.promptSubjectEs} ＿＿＿＿.',
              answerEs: row.form,
              acceptedAnswers: List<String>.unmodifiable(accepted),
              explanationJa:
                  '${row.subject.promptSubjectEs} ${row.form}. = ${row.meaningJa}（原形：${item.word}）',
              targetItemIds: List<String>.unmodifiable([item.itemId]),
              targetWordForms: Map<String, List<String>>.unmodifiable({
                // 当該主語の活用形だけを正解語形として扱い、他主語の活用形は確実に不正解にする
                item.itemId: List<String>.unmodifiable([row.form]),
              }),
              sentenceLevel: item.difficultyLevel,
              questionType: QuestionType.word,
            ),
            formKey: 'conj_${row.subject.key}',
            blankTemplateEs: '${row.subject.promptSubjectEs} ＿＿＿＿.',
            customDistractors: others,
          ));
          if (!typingOnly) {
            final otherMeanings = [
              for (final m in allMeanings)
                if (m != row.meaningJa) m,
            ];
            result.add(GeneratedFormQuestion(
              question: Question(
                questionId:
                    '${WordQuestionGenerator.conjIdPrefix}rev_${item.itemId}_${row.subject.key}',
                // Question の標準規約どおり promptJa=日本語訳, answerEs=スペイン語 に統一し、
                // ChoiceDirection.esToJa 時に answerEs(come) を出題し promptJa(彼女は食べる) を選ばせる
                promptJa: row.meaningJa,
                answerEs: row.form,
                explanationJa:
                    '${row.form}（${row.subject.labelEs}）= ${row.meaningJa}（原形：${item.word}）',
                targetItemIds: List<String>.unmodifiable([item.itemId]),
                targetWordForms: Map<String, List<String>>.unmodifiable({
                  item.itemId: List<String>.unmodifiable([row.form]),
                }),
                sentenceLevel: item.difficultyLevel,
                questionType: QuestionType.word,
              ),
              formKey: 'conj_rev_${row.subject.key}',
              isReverseEsToJa: true,
              customDistractors: otherMeanings,
            ));
          }
        }
      }
      return result;
    }

    final noun = nounInflectionFor(item);
    if (noun != null) {
      if (!noun.isAlwaysPlural) {
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.inflIdPrefix}${item.itemId}_def_sg',
            promptJa: formatDefiniteArticlePrompt(item, detailLabel: '単数'),
            answerEs: '${noun.defArticleSg} ${noun.singular}.',
            explanationJa:
                '${noun.defArticleSg} ${noun.singular} = ${item.meaningJa}［${noun.gender.label}・単数］',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              // 冠詞と名詞の両方が合ってはじめて単語正解とする
              item.itemId: List<String>.unmodifiable(
                  ['${noun.defArticleSg} ${noun.singular}']),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'noun_def_sg',
          hintJa: noun.noteJa,
        ));
      }
      if (noun.plural != null) {
        final pl = noun.plural!;
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.inflIdPrefix}${item.itemId}_def_pl',
            promptJa: formatDefiniteArticlePrompt(item, detailLabel: '複数'),
            answerEs: '${noun.defArticlePl} $pl.',
            explanationJa:
                '${noun.defArticlePl} $pl = ${item.meaningJa}［${noun.gender.label}・複数］',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId:
                  List<String>.unmodifiable(['${noun.defArticlePl} $pl']),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'noun_def_pl',
          hintJa: noun.noteJa,
        ));
      }
      return result;
    }

    final adj = adjectiveInflectionFor(item);
    if (adj != null) {
      if (!adj.isGenderInvariable && adj.femSg != null && adj.femPl != null) {
        final forms4 = [adj.mascSg, adj.femSg!, adj.mascPl, adj.femPl!];
        final specs = [
          ('fem_sg', '女性・単数形', adj.femSg!),
          ('masc_pl', '男性・複数形', adj.mascPl),
          ('fem_pl', '女性・複数形', adj.femPl!),
        ];
        for (final (key, label, targetForm) in specs) {
          result.add(GeneratedFormQuestion(
            question: Question(
              questionId:
                  '${WordQuestionGenerator.inflIdPrefix}${item.itemId}_$key',
              promptJa: '${item.quizMeaningJa}（$label）',
              answerEs: targetForm,
              explanationJa:
                  '$targetForm（$label）= ${item.meaningJa}（基本形：${adj.mascSg}）',
              targetItemIds: List<String>.unmodifiable([item.itemId]),
              targetWordForms: Map<String, List<String>>.unmodifiable({
                item.itemId: List<String>.unmodifiable([targetForm]),
              }),
              sentenceLevel: item.difficultyLevel,
              questionType: QuestionType.word,
            ),
            formKey: 'adj_$key',
            customDistractors: [
              for (final f in forms4)
                if (f != targetForm) f,
            ],
          ));
        }
      } else {
        // 性不変化形容詞（grande/grandes 等）：存在する複数形のみ出題し、存在しない女性形は作らない
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.inflIdPrefix}${item.itemId}_pl',
            promptJa: '${item.quizMeaningJa}（複数形・男女共通）',
            answerEs: adj.mascPl,
            explanationJa:
                '${adj.mascPl}（複数・男女共通）= ${item.meaningJa}（単数：${adj.mascSg}）',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId: List<String>.unmodifiable([adj.mascPl]),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'adj_pl',
          customDistractors: [adj.mascSg],
        ));
      }
      return result;
    }

    final simple = simpleInflectionFor(item);
    if (simple != null) {
      final allForms = [for (final e in simple.entries) e.formEs];
      for (var i = 1; i < simple.entries.length; i++) {
        final e = simple.entries[i];
        result.add(GeneratedFormQuestion(
          question: Question(
            questionId:
                '${WordQuestionGenerator.inflIdPrefix}${item.itemId}_$i',
            promptJa: '${item.quizMeaningJa}（${e.labelJa}）',
            answerEs: e.formEs,
            explanationJa: '${e.formEs}（${e.labelJa}）= ${item.meaningJa}',
            targetItemIds: List<String>.unmodifiable([item.itemId]),
            targetWordForms: Map<String, List<String>>.unmodifiable({
              item.itemId: List<String>.unmodifiable([e.formEs]),
            }),
            sentenceLevel: item.difficultyLevel,
            questionType: QuestionType.word,
          ),
          formKey: 'infl_$i',
          customDistractors: [
            for (final f in allForms)
              if (f != e.formEs) f,
          ],
        ));
      }
    }

    return result;
  }

  static List<String>? _regularFormsOnly(String inf) {
    if (inf.length < 3 || inf.contains(' ')) return null;
    final stem = inf.substring(0, inf.length - 2);
    if (inf.endsWith('ar')) {
      return ['${stem}o', '${stem}as', '${stem}a', '${stem}amos', '${stem}an'];
    }
    if (inf.endsWith('er')) {
      return ['${stem}o', '${stem}es', '${stem}e', '${stem}emos', '${stem}en'];
    }
    if (inf.endsWith('ir')) {
      return ['${stem}o', '${stem}es', '${stem}e', '${stem}imos', '${stem}en'];
    }
    return null;
  }

  static (String stem, String ending) _splitStemAndEnding(
    String bareForm,
    int subjectIndex,
  ) {
    if (const {
      'soy',
      'eres',
      'es',
      'somos',
      'son',
      'voy',
      'vas',
      'va',
      'vamos',
      'van',
      'sé',
      'hay'
    }.contains(bareForm)) {
      return ('', bareForm);
    }
    const candidatesBySubject = [
      ['oy', 'o'],
      ['as', 'es', 'ás'],
      ['a', 'e', 'á', 'é'],
      ['amos', 'emos', 'imos', 'ímos'],
      ['an', 'en', 'án', 'én'],
    ];
    for (final end in candidatesBySubject[subjectIndex]) {
      if (bareForm.endsWith(end) && bareForm.length > end.length) {
        return (
          bareForm.substring(0, bareForm.length - end.length),
          end,
        );
      }
    }
    return (bareForm, '');
  }

  static String _formatSubjectVerbJa(VerbSubject subject, LearningItem item) {
    return '${subject.pronounJa}${item.quizMeaningJa}';
  }

  static String _buildVerbExampleEs(
    String itemId,
    VerbSubject subject,
    String form,
  ) {
    final obj = _verbObjects[itemId];
    if (obj == null) {
      return '${subject.promptSubjectEs} $form.';
    }
    return '${subject.promptSubjectEs} $form ${obj.objEs}.';
  }

  static String _buildVerbExampleJa(LearningItem item, VerbSubject subject) {
    final obj = _verbObjects[item.itemId];
    if (obj == null) {
      return _formatSubjectVerbJa(subject, item);
    }
    return '${subject.pronounJa}${obj.meaningJa}';
  }

  static ({
    String note,
    String sgExEs,
    String sgExJa,
    String sgBlank,
    String plExEs,
    String plExJa,
    String plBlank,
  }) _gustarTemplateFor(LearningItem item, String sg, String pl) {
    final meaning = item.quizMeaningJa;
    switch (item.itemId) {
      case 'verb_costar':
        return (
          note: '値段やかかる対象が単数なら $sg、複数なら $pl を使います。',
          sgExEs: 'El café $sg poco.',
          sgExJa: 'コーヒーは安い（あまりかからない）。',
          sgBlank: 'El café ＿＿＿＿ poco.',
          plExEs: 'Los libros $pl mucho.',
          plExJa: '本（複数）は高い（費用がかかる）。',
          plBlank: 'Los libros ＿＿＿＿ mucho.',
        );
      case 'verb_ocurrir':
        return (
          note: '起こる出来事などが単数なら $sg、複数なら $pl を使います。',
          sgExEs: 'Esto $sg a veces.',
          sgExJa: 'これはときどき起こります。',
          sgBlank: 'Esto ＿＿＿＿ a veces.',
          plExEs: 'Esas cosas $pl.',
          plExJa: 'そういうことは起こります。',
          plBlank: 'Esas cosas ＿＿＿＿.',
        );
      case 'verb_resultar':
        return (
          note: '結果になる対象が単数なら $sg、複数なら $pl を使います。',
          sgExEs: 'El plan $sg bien.',
          sgExJa: '計画はうまくいきます。',
          sgBlank: 'El plan ＿＿＿＿ bien.',
          plExEs: 'Los planes $pl bien.',
          plExJa: '計画（複数）はうまくいきます。',
          plBlank: 'Los planes ＿＿＿＿ bien.',
        );
      case 'verb_molestar':
        return (
          note:
              '主語になる対象（単数なら $sg、複数なら $pl）に動詞を合わせ、影響を受ける人は me / te / le 等で表します。',
          sgExEs: 'Me $sg el ruido.',
          sgExJa: '私にはその騒音が迷惑だ／嫌だ。',
          sgBlank: 'Me ＿＿＿＿ el ruido.',
          plExEs: 'Me $pl los ruidos.',
          plExJa: '私にはそれらの騒音が迷惑だ／嫌だ。',
          plBlank: 'Me ＿＿＿＿ los ruidos.',
        );
      default:
        return (
          note:
              '主語になるもの（単数か複数か）に合わせて 3人称単数（$sg）と 3人称複数（$pl）を使い分けます。人を表す語は me / te / le などを使います。',
          sgExEs: 'Me $sg el café.',
          sgExJa: '私はコーヒーが$meaning。',
          sgBlank: 'Me ＿＿＿＿ el café.',
          plExEs: 'Me $pl los libros.',
          plExJa: '私は本（複数）が$meaning。',
          plBlank: 'Me ＿＿＿＿ los libros.',
        );
    }
  }
}
