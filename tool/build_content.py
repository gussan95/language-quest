# -*- coding: utf-8 -*-
"""問題データ（assets/data/items.json, questions.json）を生成するスクリプト。

使い方（プロジェクトのルートで）:
    python tool/build_content.py            # 既存問題が変わる場合は影響を表示して止まる
    python tool/build_content.py --apply    # 影響を確認したうえで反映する
    python tool/build_content.py --dry-run  # 影響の表示だけ（書き込まない）

- ITEMS: 学習対象。difficultyLevel は単語の難易度、forms はその単語の語形（活用形など）。
- SENTENCES: 例文。sentenceLevel は文章の難易度（単語の難易度とは別管理）。
- 例文に含まれる学習対象（targetItemIds）と、その文での語形（targetWordForms）は
  正解文から自動で抽出する（アクセント記号を区別して照合）。
- 解説（explanationJa）は、学習対象の意味と GLOSSARY から自動生成する。
- 既存の問題（q001〜q030）は正解文が同じものに同じIDを引き継ぐ。
- 単語の追加などで既存の問題（対象単語・出題レベル・ID）が変わる場合は、
  変化の一覧を表示し、--apply を付けたときだけ反映する。
  特に前置詞・冠詞・代名詞などは多くの例文に含まれるため、影響を確認してから反映する。
"""
import json
import os
import re
import sys
import unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(ROOT, "assets", "data")

# (itemId, type, word, meaningJa, difficultyLevel, forms)
ITEMS = [
    # ---- Lv.1 ----
    ("greet_hola", "greeting", "hola", "こんにちは／やあ", 1, ["hola"]),
    ("greet_buenos_dias", "greeting", "buenos días", "おはようございます", 1, ["buenos días"]),
    ("greet_buenas_noches", "greeting", "buenas noches", "こんばんは／おやすみなさい", 1, ["buenas noches"]),
    ("greet_gracias", "greeting", "gracias", "ありがとう", 1, ["gracias"]),
    ("greet_adios", "greeting", "adiós", "さようなら", 1, ["adiós"]),
    ("greet_por_favor", "greeting", "por favor", "お願いします", 1, ["por favor"]),
    ("intro_mucho_gusto", "phrase", "mucho gusto", "はじめまして", 1, ["mucho gusto"]),
    ("verb_querer", "verb", "querer", "欲しい／〜したい／愛している", 1, ["quiero", "quieres", "quiere", "queremos", "quieren", "querer"]),
    ("verb_tener", "verb", "tener", "持っている", 1, ["tengo", "tienes", "tiene", "tenemos", "tienen", "tener"]),
    ("verb_beber", "verb", "beber", "飲む", 1, ["bebo", "bebes", "bebe", "beber", "bebemos", "beben"]),
    ("verb_comer", "verb", "comer", "食べる", 1, ["como", "comes", "come", "comer", "comemos", "comen"]),
    ("intro_ser", "verb", "ser", "〜である", 1, ["soy", "eres", "es", "somos", "son", "ser"]),
    ("noun_agua", "noun", "agua", "水", 1, ["agua"]),
    ("noun_cafe", "noun", "café", "コーヒー", 1, ["café"]),
    ("noun_leche", "noun", "leche", "牛乳", 1, ["leche"]),
    ("noun_pan", "noun", "pan", "パン", 1, ["pan"]),
    ("noun_manzana", "noun", "manzana", "りんご", 1, ["manzana", "manzanas"]),
    ("noun_te", "noun", "té", "お茶（紅茶）", 1, ["té"]),
    ("noun_perro", "noun", "perro", "犬", 1, ["perro", "perros"]),
    ("daily_casa", "noun", "casa", "家", 1, ["casa", "casas"]),
    ("adj_grande", "adjective", "grande", "大きい", 1, ["grande", "grandes"]),
    # ---- Lv.2 ----
    ("verb_hablar", "verb", "hablar", "話す", 1, ["hablo", "hablas", "habla", "hablar", "hablamos", "hablan"]),
    ("verb_vivir", "verb", "vivir", "住む", 2, ["vivo", "vives", "vive", "vivir", "vivimos", "viven"]),
    ("verb_ir", "verb", "ir", "行く", 1, ["voy", "vas", "va", "ir", "vamos", "van"]),
    ("verb_estudiar", "verb", "estudiar", "勉強する", 2, ["estudio", "estudias", "estudia", "estudiar", "estudiamos", "estudian"]),
    ("intro_trabajar", "verb", "trabajar", "働く", 2, ["trabajo", "trabajas", "trabaja", "trabajar", "trabajamos", "trabajan"]),
    ("intro_llamarse", "verb", "llamarse", "〜という名前である", 2, ["me llamo", "te llamas", "se llama", "nos llamamos", "se llaman", "llamarse"]),
    ("intro_ser_de", "phrase", "ser de", "〜の出身である／〜産である", 2, ["soy de", "eres de", "es de"]),
    ("verb_estar", "verb", "estar", "（状態・場所）〜である／〜にいる", 1, ["estoy", "estás", "está", "estar", "estamos", "están"]),
    ("daily_estar_cansado", "phrase", "estar cansado", "疲れている", 2, ["cansado", "cansada", "cansados", "cansadas"]),
    ("daily_gustar", "verb", "gustar", "好きである", 2, ["gusta", "gustan"]),
    ("daily_necesitar", "verb", "necesitar", "必要とする", 2, ["necesito", "necesitas", "necesita", "necesitar", "necesitamos", "necesitan"]),
    ("lang_espanol", "noun", "español", "スペイン語", 2, ["español"]),
    ("noun_libro", "noun", "libro", "本", 2, ["libro", "libros"]),
    ("noun_musica", "noun", "música", "音楽", 2, ["música"]),
    ("noun_empresa", "noun", "empresa", "会社", 2, ["empresa", "empresas"]),
    ("noun_estacion", "noun", "estación", "駅", 2, ["estación", "estaciones"]),
    # ---- Lv.3 ----
    ("daily_hoy", "adverb", "hoy", "今日", 3, ["hoy"]),
    ("adv_ahora", "adverb", "ahora", "今", 3, ["ahora"]),
    ("adv_manana", "adverb", "mañana", "明日／朝", 3, ["mañana"]),
    ("verb_comprar", "verb", "comprar", "買う", 3, ["compro", "compras", "compra", "comprar", "compramos", "compran"]),
    ("intro_tener_anos", "phrase", "tener años", "〜歳である", 3, ["años"]),
    ("ask_como", "question", "cómo", "どのように／どう", 2, ["cómo"]),
    ("ask_donde", "question", "dónde", "どこ", 2, ["dónde"]),
    ("ask_que", "question", "qué", "何", 2, ["qué"]),
    ("ask_cuanto", "question", "cuánto", "いくら／どれくらい", 2, ["cuánto", "cuánta", "cuántos", "cuántas"]),
    ("ask_cuando", "question", "cuándo", "いつ", 2, ["cuándo"]),
    ("noun_bano", "noun", "baño", "トイレ", 3, ["baño", "baños"]),
    ("noun_fiesta", "noun", "fiesta", "パーティー", 3, ["fiesta"]),
    ("noun_ayuda", "noun", "ayuda", "助け", 3, ["ayuda"]),
    # ---- Lv.1 第1弾（2026-11）----
    ("greet_buenas_tardes", "greeting", "buenas tardes", "こんにちは（午後〜夕方）", 1, ["buenas tardes"]),
    ("greet_de_nada", "greeting", "de nada", "どういたしまして", 1, ["de nada"]),
    ("greet_hasta_luego", "greeting", "hasta luego", "またね／また後で", 1, ["hasta luego"]),
    ("greet_perdon", "greeting", "perdón", "すみません／ごめんなさい", 1, ["perdón"]),
    ("adv_si", "adverb", "sí", "はい", 1, ["sí"]),
    ("adv_no", "adverb", "no", "いいえ／〜ない（否定）", 1, ["no"]),
    ("adv_bien", "adverb", "bien", "元気に／上手に／よく", 1, ["bien"]),
    ("adv_mal", "adverb", "mal", "具合が悪い／下手に／悪く", 1, ["mal"]),
    ("adv_muy", "adverb", "muy", "とても", 1, ["muy"]),
    ("adv_tambien", "adverb", "también", "〜も", 1, ["también"]),
    ("adv_aqui", "adverb", "aquí", "ここ／ここに", 1, ["aquí"]),
    ("pron_yo", "pronoun", "yo", "私は", 1, ["yo"]),
    ("pron_tu", "pronoun", "tú", "あなたは（親しい相手）", 1, ["tú"]),
    ("pron_el", "pronoun", "él", "彼は", 1, ["él"]),
    ("pron_ella", "pronoun", "ella", "彼女は", 1, ["ella"]),
    ("pron_usted", "pronoun", "usted", "あなたは（丁寧）", 1, ["usted"]),
    ("pron_nosotros", "pronoun", "nosotros", "私たちは", 1, ["nosotros", "nosotras"]),
    ("pron_ustedes", "pronoun", "ustedes", "あなたたちは", 1, ["ustedes"]),
    ("verb_hacer", "verb", "hacer", "する／作る", 1, ["hago", "haces", "hace", "hacer", "hacemos", "hacen"]),
    ("verb_ver", "verb", "ver", "見る／会う", 1, ["veo", "ves", "ve", "ver", "vemos", "ven"]),
    ("verb_dormir", "verb", "dormir", "眠る", 1, ["duermo", "duermes", "duerme", "dormir", "dormimos", "duermen"]),
    ("verb_leer", "verb", "leer", "読む", 1, ["leo", "lees", "lee", "leer", "leemos", "leen"]),
    ("prep_a", "preposition", "a", "〜へ／〜に（人が目的語のときも a）", 1, ["a"]),
    ("prep_de", "preposition", "de", "〜の／〜から", 1, ["de"]),
    ("prep_en", "preposition", "en", "〜に／〜で", 1, ["en"]),
    ("prep_con", "preposition", "con", "〜と一緒に／〜入りの", 1, ["con"]),
    ("prep_para", "preposition", "para", "〜のために／〜用の", 1, ["para"]),
    ("conj_y", "conjunction", "y", "そして／〜と〜", 1, ["y"]),
    ("conj_o", "conjunction", "o", "または／〜か〜", 1, ["o"]),
    ("conj_pero", "conjunction", "pero", "でも／しかし", 1, ["pero"]),
    ("noun_nombre", "noun", "nombre", "名前", 1, ["nombre", "nombres"]),
    ("noun_amigo", "noun", "amigo", "友達（男性）", 1, ["amigo", "amigos"]),
    ("noun_amiga", "noun", "amiga", "友達（女性）", 1, ["amiga", "amigas"]),
    ("noun_hombre", "noun", "hombre", "男性／男の人", 1, ["hombre", "hombres"]),
    ("noun_mujer", "noun", "mujer", "女性／女の人", 1, ["mujer", "mujeres"]),
    ("noun_dia", "noun", "día", "日／1日", 1, ["día", "días"]),
    ("adj_bueno", "adjective", "bueno", "良い／おいしい／優しい", 1, ["bueno", "buena", "buenos", "buenas"]),
]

# 名詞の文法上の性と、単数形の定冠詞。
# 性は冠詞から推測せず、辞書（RAE）で確認したものを登録する。
# agua は女性名詞だが、アクセントのある a で始まるため単数では el を使う（el agua / las aguas）。
NOUNS = {
    "noun_agua": ("feminine", "el"),
    "noun_cafe": ("masculine", "el"),
    "noun_leche": ("feminine", "la"),
    "noun_pan": ("masculine", "el"),
    "noun_manzana": ("feminine", "la"),
    "noun_te": ("masculine", "el"),
    "noun_perro": ("masculine", "el"),
    "daily_casa": ("feminine", "la"),
    "lang_espanol": ("masculine", "el"),
    "noun_libro": ("masculine", "el"),
    "noun_musica": ("feminine", "la"),
    "noun_empresa": ("feminine", "la"),
    "noun_estacion": ("feminine", "la"),
    "noun_bano": ("masculine", "el"),
    "noun_fiesta": ("feminine", "la"),
    "noun_ayuda": ("feminine", "la"),
    "noun_nombre": ("masculine", "el"),
    "noun_amigo": ("masculine", "el"),
    "noun_amiga": ("feminine", "la"),
    "noun_hombre": ("masculine", "el"),
    "noun_mujer": ("feminine", "la"),
    "noun_dia": ("masculine", "el"),  # -a で終わるが男性名詞
}

# 学習対象以外の語の説明（解説に自動で追加）
GLOSSARY = {
    "yo": "私は", "tú": "あなたは", "él": "彼は", "ella": "彼女は", "usted": "あなた（丁寧）",
    "un": "1つの（男性名詞）", "una": "1つの（女性名詞）",
    "el": "その（男性名詞の定冠詞）", "la": "その（女性名詞の定冠詞）",
    "los": "それらの（男性・複数の定冠詞）", "las": "それらの（女性・複数の定冠詞）",
    "mi": "私の", "en": "〜に／〜で", "de": "〜の／〜から", "a": "〜へ", "al": "a + el（〜へ）",
    "con": "〜と一緒に", "por": "〜について／〜のために", "muy": "とても", "mucho": "とても",
    "muchas": "たくさんの", "me": "私に／私を", "te": "あなたに／あなたを", "se": "自分を（再帰代名詞）",
    "le": "彼（彼女）に", "esto": "これ", "hasta": "〜まで", "hay": "〜がある", "un poco de": "少しの",
    "hace calor": "暑い（天気の表現）", "cuesta": "値段が〜である（costar）",
    "cuestan": "値段が〜である（costar・複数）", "escucho": "聞く（escuchar）", "dice": "言う（decir）",
    "adónde": "どこへ", "dos": "2", "tres": "3", "veinte": "20", "veinticinco": "25", "treinta": "30",
    "japonés": "日本人（女性は japonesa）", "japonesa": "日本人（女性）",
    "tu": "あなたの", "su": "彼の／彼女の／あなたの（丁寧）", "mis": "私の（複数のものに）",
    "ti": "あなた（前置詞の後）", "mí": "私（前置詞の後）", "inglés": "英語",
    "todo el día": "一日中", "poco": "少し", "un poco": "少し",
}

# (sentenceLevel, promptJa, answerEs, acceptedAnswers, note)
SENTENCES = [
    # ===== Lv.1：単語・短い表現 =====
    (1, "水（定冠詞つき）", "El agua.", [], ""),
    (1, "コーヒー（定冠詞つき）", "El café.", [], ""),
    (1, "牛乳（定冠詞つき）", "La leche.", [], ""),
    (1, "パン（定冠詞つき）", "El pan.", [], ""),
    (1, "りんご（定冠詞つき）", "La manzana.", [], ""),
    (1, "お茶（定冠詞つき）", "El té.", [], ""),
    (1, "犬（定冠詞つき）", "El perro.", [], ""),
    (1, "家（定冠詞つき）", "La casa.", [], ""),
    (1, "本（定冠詞つき）", "El libro.", [], ""),
    (1, "音楽（定冠詞つき）", "La música.", [], ""),
    (1, "トイレ（定冠詞つき）", "El baño.", [], ""),
    (1, "助け（定冠詞つき）", "La ayuda.", [], "叫ぶときは ¡Ayuda! とも言えます。"),
    (1, "こんにちは。", "Hola.", [], ""),
    (1, "こんにちは、マリア。", "Hola, María.", [], ""),
    (1, "おはようございます。", "Buenos días.", [], ""),
    (1, "おはよう、マリア。", "Buenos días, María.", [], ""),
    (1, "こんばんは。", "Buenas noches.", [], ""),
    (1, "こんばんは、カルロス。", "Buenas noches, Carlos.", [], ""),
    (1, "ありがとう。", "Gracias.", [], ""),
    (1, "どうもありがとう。", "Muchas gracias.", [], ""),
    (1, "さようなら。", "Adiós.", [], ""),
    (1, "ありがとう、さようなら。", "Gracias, adiós.", [], ""),
    (1, "おやすみなさい、マリア。", "Buenas noches, María.", [], ""),
    (1, "さようなら、マリア。", "Adiós, María.", [], ""),
    (1, "どうもありがとう、さようなら。", "Muchas gracias, adiós.", [], ""),
    (1, "はじめまして。", "Mucho gusto.", [], ""),
    (1, "はじめまして、マリア。", "Mucho gusto, María.", [], ""),
    (1, "こんにちは、はじめまして。", "Hola, mucho gusto.", [], ""),
    (1, "水をお願いします。", "Agua, por favor.", [], ""),
    (1, "コーヒーを1杯お願いします。", "Un café, por favor.", [], ""),
    (1, "牛乳をお願いします。", "Leche, por favor.", [], ""),
    (1, "お茶をお願いします。", "Té, por favor.", ["Un té, por favor."], ""),
    (1, "パンをお願いします。", "Pan, por favor.", [], ""),
    (1, "水が欲しいです。", "Quiero agua.", [], ""),
    (1, "コーヒーが1杯欲しいです。", "Quiero un café.", [], ""),
    (1, "牛乳が欲しいです。", "Quiero leche.", [], ""),
    (1, "パンが欲しいです。", "Quiero pan.", [], ""),
    (1, "りんごが（いくつか）欲しいです。", "Quiero manzanas.", [], ""),
    (1, "お茶が欲しいです。", "Quiero té.", ["Quiero un té."], ""),
    (1, "それは水です。", "Es agua.", [], ""),
    (1, "それはコーヒーです。", "Es café.", [], ""),
    (1, "大きな犬（1匹）。", "Un perro grande.", [], "形容詞は名詞の後ろに置くのが基本です。"),
    (1, "大きな家（1軒）。", "Una casa grande.", [], "形容詞は名詞の後ろに置くのが基本です。"),
    (1, "大きなりんご（1個）。", "Una manzana grande.", [], ""),
    (1, "水を持っています。", "Tengo agua.", [], ""),
    # --- 短い文（Lv.1 の単語だけで作る） ---
    (1, "コーヒーを飲む？", "¿Bebes café?", [], ""),
    (1, "お茶を飲む？", "¿Bebes té?", [], ""),
    (1, "パンを食べます。", "Como pan.", [], ""),
    (1, "パンを食べる？", "¿Comes pan?", [], ""),
    (1, "りんごを食べる？", "¿Comes manzanas?", [], ""),
    (1, "それは牛乳です。", "Es leche.", [], ""),
    (1, "それはパンです。", "Es pan.", [], ""),
    (1, "それはりんごです。", "Es una manzana.", [], ""),
    (1, "それは家です。", "Es una casa.", [], ""),
    (1, "それは大きいです。", "Es grande.", [], ""),
    (1, "こんにちは、カルロス。", "Hola, Carlos.", [], ""),
    (1, "こんにちは、おはようございます。", "Hola, buenos días.", [], ""),
    (1, "おはようございます、カルロス。", "Buenos días, Carlos.", [], ""),
    (1, "おはようございます、はじめまして。", "Buenos días, mucho gusto.", [], ""),
    (1, "ありがとう、おやすみなさい。", "Gracias, buenas noches.", [], ""),
    (1, "さようなら、おやすみなさい。", "Adiós, buenas noches.", [], ""),
    (1, "はじめまして、カルロス。", "Mucho gusto, Carlos.", [], ""),
    (1, "犬が（1匹）欲しいです。", "Quiero un perro.", [], ""),
    (1, "家を（1軒）持っています。", "Tengo una casa.", [], ""),
    (1, "家が（1軒）欲しいです。", "Quiero una casa.", [], ""),
    (1, "大きなりんごが（1個）欲しいです。", "Quiero una manzana grande.", [], ""),
    # ===== Lv.2：基本的な文章 =====
    (2, "私は水を飲みます。", "Yo bebo agua.", [], ""),
    (2, "私はパンを食べます。", "Yo como pan.", [], ""),
    (1, "牛乳を飲みます。", "Bebo leche.", [], ""),
    (1, "お茶を飲みます。", "Bebo té.", [], ""),
    (1, "コーヒーを飲みます。", "Bebo café.", [], ""),
    (1, "りんごを1個食べます。", "Como una manzana.", [], ""),
    (1, "りんごを（いくつか）食べます。", "Como manzanas.", [], ""),
    (2, "水を飲みたいです。", "Quiero beber agua.", [], "querer + 動詞の原形 で「〜したい」。"),
    (2, "牛乳を飲みたいです。", "Quiero beber leche.", [], "querer + 動詞の原形 で「〜したい」。"),
    (2, "パンを食べたいです。", "Quiero comer pan.", [], "querer + 動詞の原形 で「〜したい」。"),
    (2, "りんごを1個食べたいです。", "Quiero comer una manzana.", [], ""),
    (2, "コーヒーを1杯いかがですか？", "¿Quieres un café?", [], "親しい相手に「〜はいかが？」と聞くときにも使えます。"),
    (2, "お茶はいかがですか？", "¿Quieres té?", ["¿Quieres un té?"], ""),
    (1, "犬を1匹飼っています。", "Tengo un perro.", [], "ペットを飼っている場合も tener を使います。"),
    (1, "あなたは犬を飼っていますか？", "¿Tienes un perro?", ["¿Tienes perro?"], ""),
    (1, "（あなたは）パンを持っていますか？", "¿Tienes pan?", [], ""),
    (1, "（あなたは）牛乳を持っていますか？", "¿Tienes leche?", [], ""),
    (2, "私は大きな家を持っています。", "Tengo una casa grande.", [], ""),
    (2, "私は本を1冊持っています。", "Tengo un libro.", [], ""),
    (2, "私の家は大きいです。", "Mi casa es grande.", [], ""),
    (2, "その犬は大きいです。", "El perro es grande.", [], ""),
    (2, "その家は大きいです。", "La casa es grande.", [], ""),
    (2, "その本は大きいです。", "El libro es grande.", [], ""),
    (2, "その犬は水を飲みます。", "El perro bebe agua.", [], ""),
    (2, "その犬はパンを食べます。", "El perro come pan.", [], ""),
    (2, "これはパンです。", "Esto es pan.", [], ""),
    (2, "私は日本人です。", "Soy japonés.", ["Soy japonesa."], "女性の場合は japonesa になります。"),
    (2, "私はリョウタです。", "Soy Ryota.", [], ""),
    (2, "あなたはマリアですか？", "¿Eres María?", [], ""),
    (2, "はじめまして、私はリョウタです。", "Mucho gusto, soy Ryota.", [], ""),
    (2, "おはようございます、コーヒーを1杯お願いします。", "Buenos días, un café, por favor.", [], ""),
    (2, "こんばんは、お茶をお願いします。", "Buenas noches, té, por favor.", ["Buenas noches, un té, por favor."], ""),
    (2, "コーヒーをありがとう。", "Gracias por el café.", [], "gracias por 〜 で「〜をありがとう」。"),
    (2, "お茶をありがとう。", "Gracias por el té.", [], "gracias por 〜 で「〜をありがとう」。"),
    (2, "助けてくれてありがとう。", "Gracias por la ayuda.", [], ""),
    (2, "さようなら、また明日。", "Adiós, hasta mañana.", [], "hasta mañana = また明日"),
    (2, "私の名前はリョウタです。（llamarse を使って）", "Me llamo Ryota.", [], "me llamo 〜 = 私の名前は〜です"),
    (2, "彼女の名前はマリアです。（llamarse を使って）", "Ella se llama María.", ["Se llama María."], ""),
    (2, "その犬の名前はポチです。", "El perro se llama Pochi.", [], ""),
    (2, "私は東京出身です。", "Soy de Tokio.", [], ""),
    (2, "私は日本出身です。", "Soy de Japón.", [], ""),
    (2, "あなたは東京出身ですか？", "¿Eres de Tokio?", [], ""),
    (2, "マリアはスペイン出身です。", "María es de España.", [], ""),
    (2, "そのコーヒーはコロンビア産です。", "El café es de Colombia.", [], ""),
    (2, "私はスペイン語を話します。", "Hablo español.", [], ""),
    (2, "私はスペイン語を少し話します。", "Hablo un poco de español.", [], ""),
    (2, "あなたはスペイン語を話しますか？", "¿Hablas español?", [], ""),
    (2, "マリアはスペイン語を話します。", "María habla español.", [], ""),
    (2, "私は東京に住んでいます。", "Vivo en Tokio.", [], ""),
    (2, "私は犬と住んでいます。", "Vivo con un perro.", [], ""),
    (2, "私は駅に行きます。", "Voy a la estación.", [], "ir a 〜 = 〜へ行く"),
    (2, "マリアは会社に行きます。", "María va a la empresa.", [], ""),
    (2, "私はスペイン語を勉強しています。", "Estudio español.", [], ""),
    (2, "あなたはスペイン語を勉強していますか？", "¿Estudias español?", [], ""),
    (2, "私は家で勉強します。", "Estudio en casa.", [], ""),
    (2, "私は音楽を勉強しています。", "Estudio música.", [], ""),
    (2, "私は会社で働いています。", "Trabajo en una empresa.", [], ""),
    (2, "私は家で働いています。", "Trabajo en casa.", [], ""),
    (2, "マリアは駅で働いています。", "María trabaja en la estación.", [], ""),
    (2, "私は家にいます。", "Estoy en casa.", [], "場所を表すときは estar を使います。"),
    (2, "マリアは駅にいます。", "María está en la estación.", [], ""),
    (2, "私は疲れています。", "Estoy cansado.", ["Estoy cansada."], "女性の場合は cansada になります。"),
    (2, "あなたは疲れていますか？", "¿Estás cansado?", ["¿Estás cansada?"], ""),
    (2, "マリアは疲れています。", "María está cansada.", [], ""),
    (2, "その犬は疲れています。", "El perro está cansado.", [], ""),
    (2, "私は音楽が好きです。", "Me gusta la música.", [], "me gusta 〜 = 私は〜が好き（〜が主語になる）"),
    (2, "私はコーヒーが好きです。", "Me gusta el café.", [], ""),
    (2, "私は牛乳が好きです。", "Me gusta la leche.", [], ""),
    (2, "私はりんごが好きです。", "Me gustan las manzanas.", [], "好きなものが複数形のときは gustan になります。"),
    (2, "私は犬が好きです。", "Me gustan los perros.", [], "好きなものが複数形のときは gustan になります。"),
    (2, "あなたはお茶が好きですか？", "¿Te gusta el té?", [], ""),
    (2, "あなたは音楽が好きですか？", "¿Te gusta la música?", [], ""),
    (2, "私は助けが必要です。", "Necesito ayuda.", [], ""),
    (2, "私は水が必要です。", "Necesito agua.", [], ""),
    (2, "あなたは助けが必要ですか？", "¿Necesitas ayuda?", [], ""),
    (2, "私は本が1冊必要です。", "Necesito un libro.", [], ""),
    (2, "私は本を1冊買います。", "Compro un libro.", [], ""),
    (2, "私は牛乳を買います。", "Compro leche.", [], ""),
    (2, "マリアはコーヒーを買います。", "María compra café.", [], ""),
    (2, "その会社は大きいです。", "La empresa es grande.", [], ""),
    (2, "その駅は大きいです。", "La estación es grande.", [], ""),
    (2, "そのトイレは大きいです。", "El baño es grande.", [], ""),
    (2, "私は家で音楽を聞きます。", "Escucho música en casa.", [], ""),
    (2, "これは何ですか？", "¿Qué es esto?", [], ""),
    (2, "何が欲しいですか？", "¿Qué quieres?", [], ""),
    (2, "元気？", "¿Cómo estás?", [], "親しい相手への「元気？」"),
    (2, "やあ、元気？", "Hola, ¿cómo estás?", [], ""),
    (2, "こんにちは、私はリョウタです。", "Hola, soy Ryota.", [], ""),
    (2, "おはよう、元気？", "Buenos días, ¿cómo estás?", [], ""),
    (2, "おはようございます、私の名前はマリアです。", "Buenos días, me llamo María.", [], ""),
    (3, "こんばんは、お元気ですか？（丁寧に）", "Buenas noches, ¿cómo está usted?", [], ""),
    # --- 基本的な文（Lv.1〜2 の単語だけで作る） ---
    (2, "あなたは東京に住んでいますか？", "¿Vives en Tokio?", [], ""),
    (2, "私は家に住んでいます。", "Vivo en una casa.", [], ""),
    (2, "マリアはスペインに住んでいます。", "María vive en España.", [], ""),
    (2, "私は家に帰ります。", "Voy a casa.", [], "ir a casa = 家に帰る"),
    (2, "あなたは駅に行きますか？", "¿Vas a la estación?", [], ""),
    (2, "私は会社に行きます。", "Voy a la empresa.", [], ""),
    (2, "あなたは会社で働いていますか？", "¿Trabajas en una empresa?", [], ""),
    (2, "私は駅で働いています。", "Trabajo en la estación.", [], ""),
    (2, "私はコーヒーが1杯必要です。", "Necesito un café.", [], ""),
    (2, "私は牛乳が必要です。", "Necesito leche.", [], ""),
    (2, "あなたは水が必要ですか？", "¿Necesitas agua?", [], ""),
    (2, "私はマリアと話します。", "Hablo con María.", [], ""),
    (2, "私は家でスペイン語を勉強します。", "Estudio español en casa.", [], ""),
    (2, "あなたの名前はマリアですか？", "¿Te llamas María?", [], ""),
    (2, "私はとても疲れています。", "Estoy muy cansado.", ["Estoy muy cansada."], ""),
    (2, "私は本が（1冊）欲しいです。", "Quiero un libro.", [], ""),
    # ===== Lv.3：情報を加えた文章 =====
    (3, "今、水を飲みたいです。", "Quiero beber agua ahora.", ["Ahora quiero beber agua."], ""),
    (3, "私はりんごを3個買いたいです。", "Quiero comprar tres manzanas.", [], ""),
    (3, "私はパンを買う必要があります。", "Necesito comprar pan.", [], "necesitar + 動詞の原形 で「〜する必要がある」。"),
    (3, "今、助けが必要です。", "Ahora necesito ayuda.", ["Necesito ayuda ahora."], ""),
    (3, "私はスペイン語の本が1冊必要です。", "Necesito un libro de español.", [], ""),
    (3, "私はスペイン語を話したいです。", "Quiero hablar español.", [], ""),
    (3, "私はマリアと話したいです。", "Quiero hablar con María.", [], ""),
    (3, "私はスペイン語を勉強したいです。", "Quiero estudiar español.", [], ""),
    (3, "私はスペインに住みたいです。", "Quiero vivir en España.", [], ""),
    (3, "私はパーティーに行きたいです。", "Quiero ir a la fiesta.", [], ""),
    (3, "私はトイレに行きたいです。", "Quiero ir al baño.", [], "a + el は al になります。"),
    (3, "マリアは大きな家に住んでいます。", "María vive en una casa grande.", [], ""),
    (3, "私は大きな会社で働いています。", "Trabajo en una empresa grande.", [], ""),
    (3, "今、駅に行きます。", "Ahora voy a la estación.", ["Voy a la estación ahora."], ""),
    (3, "明日、パーティーに行きます。", "Mañana voy a la fiesta.", ["Voy a la fiesta mañana."], ""),
    (3, "今日、スペイン語を勉強します。", "Hoy estudio español.", ["Estudio español hoy."], ""),
    (3, "明日、スペイン語を勉強します。", "Mañana estudio español.", ["Estudio español mañana."], ""),
    (3, "今日は働きます。", "Hoy trabajo.", ["Trabajo hoy."], ""),
    (3, "今、私は会社にいます。", "Ahora estoy en la empresa.", ["Estoy en la empresa ahora."], ""),
    (3, "今日はとても暑いです。", "Hoy hace mucho calor.", [], ""),
    (3, "今日はとても疲れています。", "Hoy estoy muy cansado.", ["Hoy estoy muy cansada.", "Estoy muy cansado hoy.", "Estoy muy cansada hoy."], ""),
    (3, "今、私は疲れています。", "Ahora estoy cansado.", ["Ahora estoy cansada.", "Estoy cansado ahora.", "Estoy cansada ahora."], ""),
    (3, "パーティーは今日です。", "La fiesta es hoy.", [], ""),
    (3, "パーティーは明日です。", "La fiesta es mañana.", [], ""),
    (3, "彼は大きな犬を飼っています。", "Él tiene un perro grande.", ["Tiene un perro grande."], ""),
    (3, "はじめまして、私の名前はマリアです。", "Mucho gusto, me llamo María.", [], ""),
    (3, "私は30歳です。", "Tengo treinta años.", [], "年齢は tener 〜 años（〜年を持っている）で表します。"),
    (3, "私は25歳です。", "Tengo veinticinco años.", [], "年齢は tener 〜 años で表します。"),
    (3, "マリアは20歳です。", "María tiene veinte años.", [], ""),
    (3, "その犬は3歳です。", "El perro tiene tres años.", [], ""),
    (2, "あなたの名前は何ですか？", "¿Cómo te llamas?", [], "直訳は「あなたは自分をどう呼びますか？」"),
    (2, "お元気ですか？（丁寧に）", "¿Cómo está usted?", [], ""),
    (2, "マリアは元気ですか？", "¿Cómo está María?", [], ""),
    (3, "そのコーヒーはどうですか？", "¿Cómo está el café?", [], "味や状態をたずねるときは estar を使います。"),
    (3, "トイレはどこですか？", "¿Dónde está el baño?", [], ""),
    (2, "駅はどこですか？", "¿Dónde está la estación?", [], ""),
    (2, "マリアはどこにいますか？", "¿Dónde está María?", [], ""),
    (2, "あなたはどこに住んでいますか？", "¿Dónde vives?", [], ""),
    (2, "あなたはどこで働いていますか？", "¿Dónde trabajas?", [], ""),
    # 疑問詞を Lv.2 に変更したことに伴う追加（Lv.2 で出題できる例文を5つ以上にする）
    (2, "あなたはどこにいますか？", "¿Dónde estás?", [], ""),
    (2, "あなたはいつ家に帰りますか？", "¿Cuándo vas a casa?", [], "ir a casa = 家に帰る"),
    (2, "あなたはいつ食べますか？", "¿Cuándo comes?", [], ""),
    (3, "あなたはどこで水を買いますか？", "¿Dónde compras agua?", [], ""),
    (3, "あなたはどこへ行きますか？", "¿Adónde vas?", ["¿A dónde vas?"], "adónde = どこへ"),
    (2, "あなたは何を食べますか？", "¿Qué comes?", [], ""),
    (2, "あなたは何を飲みますか？", "¿Qué bebes?", [], ""),
    (3, "あなたは今日、何を食べますか？", "¿Qué comes hoy?", [], ""),
    (2, "あなたは何を勉強していますか？", "¿Qué estudias?", [], ""),
    (2, "これはいくらですか？", "¿Cuánto cuesta esto?", [], ""),
    (2, "そのコーヒーはいくらですか？", "¿Cuánto cuesta el café?", [], ""),
    (2, "その本はいくらですか？", "¿Cuánto cuesta el libro?", [], ""),
    (2, "そのりんごはいくらですか？（複数）", "¿Cuánto cuestan las manzanas?", [], "複数のものの値段は cuestan になります。"),
    (3, "あなたは何歳ですか？", "¿Cuántos años tienes?", [], "años（男性・複数）に合わせて cuántos になります。"),
    (2, "水はどれくらい欲しいですか？", "¿Cuánta agua quieres?", [], "agua（女性名詞）に合わせて cuánta になります。"),
    (3, "パーティーはいつですか？", "¿Cuándo es la fiesta?", [], ""),
    (2, "あなたはいつスペイン語を勉強しますか？", "¿Cuándo estudias español?", [], ""),
    (2, "あなたはいつ駅に行きますか？", "¿Cuándo vas a la estación?", [], ""),
    (2, "あなたはいつ働きますか？", "¿Cuándo trabajas?", [], ""),
    (3, "あなたはいつその本を買いますか？", "¿Cuándo compras el libro?", [], ""),
    (3, "あなたは明日働きますか？", "¿Trabajas mañana?", [], ""),
    (3, "その家にはトイレが2つあります。", "La casa tiene dos baños.", [], ""),
    (3, "トイレはありますか？", "¿Hay baño?", [], "hay = 〜がある"),
    # ===== Lv.4：応用文章 =====
    (4, "マリアは音楽が好きです。", "A María le gusta la música.", ["Le gusta la música a María."], "a 〜 le gusta … で「〜は…が好き」。"),
    (4, "スペイン語でどう言いますか？", "¿Cómo se dice en español?", [], ""),
    # ===== Lv.1 第1弾（2026-11）：挨拶・基本表現 =====
    (1, "こんにちは。（午後のあいさつ）", "Buenas tardes.", [], "buenas tardes は昼過ぎから夕方までのあいさつ。"),
    (1, "こんにちは、マリア。（午後のあいさつ）", "Buenas tardes, María.", [], ""),
    (1, "こんにちは、私はリョウタです。（午後のあいさつ）", "Buenas tardes, soy Ryota.", ["Buenas tardes, yo soy Ryota."], ""),
    (1, "こんにちは、コーヒーを1つお願いします。（午後のあいさつ）", "Buenas tardes, un café, por favor.", [], ""),
    (1, "こんにちは、牛乳はありますか？（午後・お店で）", "Buenas tardes, ¿tiene leche?", [], "お店の人には usted の形（tiene）で聞く。"),
    (1, "どういたしまして。", "De nada.", [], ""),
    (1, "どういたしまして、マリア。", "De nada, María.", [], ""),
    (1, "どういたしまして！（男性の友達に）", "¡De nada, amigo!", [], ""),
    (1, "どういたしまして、またね。", "De nada, hasta luego.", [], ""),
    (1, "どういたしまして、おやすみなさい。", "De nada, buenas noches.", [], ""),
    (1, "またね。", "Hasta luego.", [], "その日のうちにまた会うときにも、しばらく会わないときにも使える。"),
    (1, "またね、マリア。", "Hasta luego, María.", [], ""),
    (1, "ありがとう、またね。", "Gracias, hasta luego.", [], ""),
    (1, "またね、みんな！（友達に）", "¡Hasta luego, amigos!", [], ""),
    (1, "わかりました、またね。", "Muy bien, hasta luego.", [], "muy bien は「わかりました／了解」の意味でもよく使う。"),
    (1, "すみません。", "Perdón.", [], "人に声をかけるとき・軽く謝るときに使う。"),
    (1, "すみません、英語は話せません。", "Perdón, no hablo inglés.", ["Perdón, yo no hablo inglés."], ""),
    (1, "すみません、マリアさんですか？（丁寧に）", "Perdón, ¿usted es María?", ["Perdón, ¿es usted María?"], ""),
    (1, "ごめんなさい、水を持っていません。", "Perdón, no tengo agua.", ["Perdón, yo no tengo agua."], ""),
    (1, "すみません、ここですか？", "Perdón, ¿es aquí?", [], ""),
    (1, "ごめんね！（女性の友達に）", "¡Perdón, amiga!", [], ""),
    (1, "はい、お願いします。", "Sí, por favor.", [], ""),
    (1, "いいえ、結構です。", "No, gracias.", [], ""),
    (1, "はい、水が欲しいです。", "Sí, quiero agua.", ["Sí, yo quiero agua."], ""),
    (1, "いいえ、コーヒーはいりません。", "No, no quiero café.", ["No, yo no quiero café."], "最初の no は「いいえ」、2つ目の no は動詞の前に置く否定。"),
    (1, "コーヒーはいりません。", "No quiero café.", [], "否定文は動詞の前に no を置く。"),
    (1, "はい、私はリョウタです。", "Sí, soy Ryota.", ["Sí, yo soy Ryota."], ""),
    (1, "はい、元気です。", "Sí, estoy bien.", ["Sí, yo estoy bien."], ""),
    (1, "はいか、いいえか？", "¿Sí o no?", [], ""),
    (1, "はい、ここです。", "Sí, es aquí.", [], ""),
    # ===== bien / mal =====
    (1, "とても元気です。", "Estoy muy bien.", [], ""),
    (1, "大丈夫？", "¿Estás bien?", [], ""),
    (1, "彼女は元気です。", "Ella está bien.", [], ""),
    (1, "話すのが上手ですね。（親しい相手に）", "Hablas muy bien.", ["Tú hablas muy bien."], ""),
    (1, "私はよく眠れます。", "Duermo bien.", [], ""),
    (1, "私は具合が悪いです。", "Estoy mal.", [], "体調や気分が悪いときは estar mal。"),
    (1, "彼は具合が悪いです。", "Él está mal.", [], ""),
    (1, "私はよく眠れません。", "Duermo mal.", [], ""),
    (1, "悪くないね。", "No está mal.", [], ""),
    (1, "少し具合が悪いです。", "Estoy un poco mal.", [], ""),
    (1, "あなたは話すのが上手です。（丁寧に）", "Usted habla muy bien.", [], ""),
    # ===== 主語の代名詞 =====
    (1, "私はあなたの友達だよ。", "Yo soy tu amigo.", [], "主語の yo は省略できる（Soy tu amigo.）。"),
    (1, "私も。", "Yo también.", [], ""),
    (1, "私は牛乳を飲みません。", "Yo no bebo leche.", [], ""),
    (1, "私は元気です、あなたは？", "Yo estoy bien, ¿y tú?", [], ""),
    (1, "私は読書をして、彼は寝ています。", "Yo leo y él duerme.", [], ""),
    (1, "あなたは？（親しい相手に）", "¿Y tú?", [], ""),
    (1, "あなたは私の友達です。（男性に）", "Tú eres mi amigo.", ["Eres mi amigo."], ""),
    (1, "あなたも？（親しい相手に）", "¿Tú también?", [], ""),
    (1, "コーヒーと紅茶、どっちが欲しい？（親しい相手に）", "¿Tú quieres café o té?", ["¿Quieres café o té?"], ""),
    (1, "彼はカルロスです。", "Él es Carlos.", [], "él（彼）はアクセント記号つき。el は冠詞。"),
    (1, "彼は私の友達です。", "Él es mi amigo.", [], ""),
    (1, "彼は家にいます。", "Él está en casa.", [], ""),
    (1, "彼はパンを食べません。", "Él no come pan.", [], ""),
    (1, "彼女はマリアです。", "Ella es María.", [], ""),
    (1, "彼女は私の友達です。", "Ella es mi amiga.", [], ""),
    (1, "彼女はここにいます。", "Ella está aquí.", [], ""),
    (1, "彼女はカルロスと話しています。", "Ella habla con Carlos.", [], ""),
    (1, "彼女はコーヒーを飲みません。", "Ella no bebe café.", [], ""),
    (1, "彼女はあなたの友達？", "¿Ella es tu amiga?", [], ""),
    (1, "あなたは？（丁寧に）", "¿Y usted?", [], ""),
    (1, "コーヒーはいかがですか？（丁寧に）", "¿Usted quiere café?", ["¿Quiere usted café?"], ""),
    (1, "大丈夫ですか？（丁寧に）", "¿Usted está bien?", ["¿Está usted bien?"], ""),
    (1, "こちらこそ、ありがとうございます。（丁寧に）", "Gracias a usted.", [], "お礼を言われたときに返す言い方。"),
    (1, "私たちは友達です。", "Nosotros somos amigos.", ["Somos amigos."], "女性だけのときは nosotras。"),
    (1, "私たちは家に帰ります。", "Nosotros vamos a casa.", ["Vamos a casa."], "ir a casa ＝ 家に帰る"),
    (1, "私たちはパンを食べます。", "Nosotros comemos pan.", ["Comemos pan."], ""),
    (1, "私たちはここにいます。", "Nosotros estamos aquí.", ["Estamos aquí."], ""),
    (1, "私たちも。", "Nosotros también.", [], ""),
    (1, "私たちは英語を話しません。", "Nosotros no hablamos inglés.", ["No hablamos inglés."], ""),
    (1, "あなたたちは元気？", "¿Ustedes están bien?", ["¿Están bien?"], "中南米では「あなたたち」は親しい相手にも ustedes を使う。"),
    (1, "あなたたちは私の友達です。", "Ustedes son mis amigos.", [], ""),
    (1, "あなたたちは水が欲しいですか？", "¿Ustedes quieren agua?", ["¿Quieren agua?"], ""),
    (1, "あなたたちは英語を話しますか？", "¿Ustedes hablan inglés?", ["¿Hablan inglés?"], ""),
    (1, "あなたたちは？", "¿Y ustedes?", [], ""),
    (1, "あなたたちは家に帰りますか？", "¿Ustedes van a casa?", ["¿Van a casa?"], ""),
    # ===== 基本動詞：hacer / ver / dormir / leer =====
    (1, "コーヒーをいれます。", "Hago café.", [], "hacer café ＝ コーヒーをいれる"),
    (1, "私は家でパンを作ります。", "Hago pan en casa.", [], ""),
    (1, "彼女は私たちのためにコーヒーをいれます。", "Ella hace café para nosotros.", [], ""),
    (1, "私たちはパンを作ります。", "Nosotros hacemos pan.", ["Hacemos pan."], ""),
    (1, "私の友達（女性）はパンを作ります。", "Mi amiga hace pan.", [], ""),
    (1, "コーヒーいれる？（親しい相手に）", "¿Haces café?", [], ""),
    (1, "マリアが見えます。", "Veo a María.", [], "人を目的語にするときは a を付ける（a María）。"),
    (1, "その犬が見える？", "¿Ves el perro?", [], ""),
    (1, "その家が見えます。", "Veo la casa.", [], ""),
    (1, "私たちはカルロスに会います。", "Nosotros vemos a Carlos.", ["Vemos a Carlos."], "ver は「見る」のほか「（人に）会う」の意味でも使う。"),
    (1, "彼は女の人を見ています。", "Él ve a una mujer.", [], ""),
    (1, "男の人が見えます。", "Veo a un hombre.", [], ""),
    (1, "その犬は寝ています。", "El perro duerme.", [], ""),
    (1, "よく眠れる？", "¿Duermes bien?", [], ""),
    (1, "寝たいです。", "Quiero dormir.", [], ""),
    (1, "彼女は家で寝ます。", "Ella duerme en casa.", [], ""),
    (1, "一日中寝ています。", "Duermo todo el día.", [], ""),
    (1, "私は家で読書をします。", "Leo en casa.", [], ""),
    (1, "読書がしたいです。", "Quiero leer.", [], ""),
    (1, "彼女は友達（女性）と一緒に読書をします。", "Ella lee con su amiga.", [], ""),
    (1, "読書をして、コーヒーを飲みます。", "Leo y bebo café.", [], ""),
    (1, "彼はあまり読書をしません。", "Él no lee mucho.", [], ""),
    (1, "たくさん読書をする？", "¿Lees mucho?", [], ""),
    (1, "一日中読書をしています。", "Leo todo el día.", [], ""),
    # ===== 前置詞：a / de / en / con / para =====
    (1, "彼女は家に帰ります。", "Ella va a casa.", [], ""),
    (1, "カルロスの家に行きます。", "Voy a la casa de Carlos.", [], "la casa de Carlos ＝ カルロスの家"),
    (1, "友達（男性）と一緒に行きます。", "Voy con mi amigo.", [], ""),
    (1, "彼女と一緒に行くの？", "¿Vas con ella?", [], ""),
    (1, "マリアの家です。", "Es la casa de María.", [], ""),
    (1, "カルロスの犬です。", "Es el perro de Carlos.", [], ""),
    (1, "彼女はマリアの友達です。", "Ella es la amiga de María.", [], ""),
    (1, "私の犬の名前はポチです。", "El nombre de mi perro es Pochi.", [], ""),
    (1, "アップルティーが欲しいです。", "Quiero un té de manzana.", [], "té de manzana ＝ りんごのお茶"),
    (1, "彼女は家にいます。", "Ella está en casa.", [], ""),
    (1, "その犬は家にいます。", "El perro está en casa.", [], ""),
    (1, "家にいるの？", "¿Estás en casa?", [], ""),
    (1, "カフェオレをお願いします。", "Café con leche, por favor.", [], "café con leche ＝ ミルク入りのコーヒー"),
    (1, "ミルクティーをお願いします。", "Té con leche, por favor.", [], ""),
    (1, "これは彼女にです。（プレゼントなど）", "Es para ella.", [], ""),
    (1, "あなたにです。（丁寧に）", "Es para usted.", [], ""),
    (1, "犬のための水。", "Agua para el perro.", [], ""),
    (1, "私にはコーヒーを1つお願いします。", "Un café para mí, por favor.", [], "前置詞の後の「私」は mí（アクセント記号つき）。"),
    (1, "これはマリアにです。", "Es para María.", [], ""),
    (1, "これはあなたにだよ。（親しい相手に）", "Es para ti.", [], "前置詞の後の「あなた」は ti。"),
    # ===== 接続詞：y / o / pero =====
    (1, "パンと牛乳をお願いします。", "Pan y leche, por favor.", [], ""),
    (1, "カルロスとマリアは友達です。", "Carlos y María son amigos.", [], ""),
    (1, "コーヒーと紅茶を1つずつお願いします。", "Un café y un té, por favor.", [], ""),
    (1, "コーヒー、それとも紅茶？", "¿Café o té?", [], ""),
    (1, "水、それとも牛乳？", "¿Agua o leche?", [], ""),
    (1, "パンとりんご、どっちにする？", "¿Pan o una manzana?", [], ""),
    (1, "パンはあるけど、牛乳はありません。", "Tengo pan, pero no tengo leche.", ["Yo tengo pan, pero no tengo leche."], ""),
    (1, "コーヒーが欲しいけど、牛乳がありません。", "Quiero café, pero no hay leche.", ["Yo quiero café, pero no hay leche."], ""),
    (1, "その犬は大きいけど、いい子です。", "El perro es grande, pero es bueno.", [], ""),
    (1, "私は元気ですが、友達（男性）は具合が悪いです。", "Estoy bien, pero mi amigo está mal.", ["Yo estoy bien, pero mi amigo está mal."], ""),
    (1, "たくさん読書をしますが、あまり寝ません。", "Leo mucho, pero duermo poco.", ["Yo leo mucho, pero duermo poco."], ""),
    # ===== 名詞：nombre / amigo / amiga / hombre / mujer / día =====
    (1, "私の名前はリョウタです。（nombre を使って）", "Mi nombre es Ryota.", [], ""),
    (1, "あなたの名前はカルロス？", "¿Tu nombre es Carlos?", [], "tu（あなたの）はアクセント記号なし。tú（あなたは）と区別する。"),
    (1, "彼女の名前はマリアです。（nombre を使って）", "Su nombre es María.", [], ""),
    (1, "すみません、お名前は？（丁寧に）", "Perdón, ¿su nombre?", [], "店や受付などで名前を聞くときの短い言い方。"),
    (1, "やあ、友達！（男性に）", "¡Hola, amigo!", [], ""),
    (1, "私の友達（男性）は家にいます。", "Mi amigo está en casa.", [], ""),
    (1, "マリアは私の友達です。", "María es mi amiga.", [], ""),
    (1, "その男の人はコーヒーを飲みます。", "El hombre bebe café.", [], ""),
    (1, "その男の人はここにいます。", "El hombre está aquí.", [], ""),
    (1, "その男の人は英語を話しません。", "El hombre no habla inglés.", [], ""),
    (1, "男の人と女の人が家にいます。", "Un hombre y una mujer están en casa.", [], ""),
    (1, "その女の人は家にいます。", "La mujer está en casa.", [], ""),
    (1, "女の人が見えます。", "Veo a una mujer.", [], ""),
    (1, "その女の人はカルロスと話しています。", "La mujer habla con Carlos.", [], ""),
    (1, "その女の人は紅茶を飲みます。", "La mujer bebe té.", [], ""),
    (1, "とてもいい日です。", "Es un día muy bueno.", ["Es un muy buen día."], "día は -a で終わるが男性名詞（el día / un día）。"),
    (1, "一日中、水を飲んでいます。", "Bebo agua todo el día.", [], ""),
    (1, "コーヒーは1日1杯。", "Un café al día.", [], "al día ＝ 1日につき"),
    # ===== 形容詞・副詞：bueno / muy / también / aquí =====
    (1, "その犬はいい子です。", "El perro es bueno.", [], ""),
    (1, "そのコーヒーはとてもおいしいです。", "El café es muy bueno.", ["El café está muy bueno."], "bueno は食べ物・飲み物に使うと「おいしい」。"),
    (1, "その牛乳はおいしいです。", "La leche es buena.", ["La leche está buena."], "女性名詞には buena。"),
    (1, "ここのパンはおいしいです。", "El pan es bueno aquí.", ["Aquí el pan es bueno."], ""),
    (1, "彼女はとても優しいです。", "Ella es muy buena.", [], ""),
    (1, "彼らは良い友達です。", "Son buenos amigos.", [], ""),
    (1, "その家はとても大きいです。", "La casa es muy grande.", [], ""),
    (1, "彼女も英語を話します。", "Ella también habla inglés.", [], ""),
    (1, "私もコーヒーが欲しいです。", "Yo también quiero café.", ["También quiero café."], ""),
    (1, "マリアもここにいます。", "María también está aquí.", [], ""),
    (1, "ここにコーヒーがあります。（どうぞ）", "Aquí está el café.", [], ""),
    (1, "ここにいるの？", "¿Estás aquí?", [], ""),
]

FIRST_PERSON_VERBS = {
    "quiero", "tengo", "bebo", "como", "hablo", "vivo", "voy", "estudio",
    "trabajo", "necesito", "compro", "estoy", "soy", "escucho",
    "hago", "veo", "duermo", "leo",
}

TOOL_DIR = os.path.dirname(os.path.abspath(__file__))
if os.path.isdir(os.path.join(TOOL_DIR, "content")):
    if TOOL_DIR not in sys.path:
        sys.path.insert(0, TOOL_DIR)
    from content import (
        EXTRA_FIRST_PERSON_VERBS,
        EXTRA_GLOSSARY,
        EXTRA_ITEMS,
        EXTRA_NOUNS,
        EXTRA_SENTENCES,
    )

    ITEMS = ITEMS + EXTRA_ITEMS
    NOUNS = {**NOUNS, **EXTRA_NOUNS}
    GLOSSARY = {**GLOSSARY, **EXTRA_GLOSSARY}
    FIRST_PERSON_VERBS = FIRST_PERSON_VERBS | set(EXTRA_FIRST_PERSON_VERBS)
    SENTENCES = SENTENCES + EXTRA_SENTENCES

PUNCT = "¿?¡!.,;:\"'()"

REFLEXIVE_VERB_IDS = {
    "intro_llamarse",
    "verb_sentarse",
    "verb_levantarse",
    "verb_acostarse",
    "verb_despertarse",
    "verb_ducharse",
    "verb_vestirse",
    "verb_sentirse",
    "verb_preocuparse",
    "verb_despedirse",
    "verb_casarse",
    "verb_separarse",
    "verb_quedarse",
    "verb_reunirse",
}

PROTECTED_SPAN_IDS = {
    "intro_mucho_gusto",
    "ask_por_que",
    "adv_a_veces",
    "conj_sin_embargo",
}

GUSTAR_ONLY_VERBS = {
    "gusta", "gustan", "encanta", "encantan", "importa", "importan",
    "interesa", "interesan", "molesta", "molestan", "cuesta", "cuestan",
    "ocurre", "ocurren", "resulta", "resultan",
}

DET_OR_PREP_BEFORE_NOUN = {
    "el", "la", "los", "las", "un", "una", "unos", "unas",
    "mi", "tu", "su", "mis", "tus", "sus", "nuestro", "nuestra",
    "nuestros", "nuestras", "este", "esta", "estos", "estas",
    "ese", "esa", "esos", "esas", "aquel", "aquella", "aquellos", "aquellas",
    "cada", "otro", "otra", "otros", "otras", "algún", "alguna", "ningún",
    "sin", "con", "de", "del", "al", "en", "para", "por", "sobre", "entre",
    "hacia", "desde", "hasta", "mucho", "mucha", "muchos", "muchas",
    "poco", "poca", "buen", "mal", "gran", "qué", "más", "menos",
}

NOUN_TAKING_VERBS = {
    "tengo", "tienes", "tiene", "tenemos", "tienen", "hay",
    "necesito", "necesitas", "necesita", "necesitamos", "necesitan",
    "busco", "buscas", "busca", "buscamos", "buscan",
    "doy", "das", "da", "damos", "dan",
    "quiero", "quieres", "quiere", "queremos", "quieren",
    "preparo", "preparas", "prepara", "preparamos", "preparan",
}

PROPER_NOUNS = {
    "Carlos", "Colombia", "España", "Japón", "María", "Pochi", "Ryota", "Tokio",
    "México", "Argentina", "Perú", "Chile", "Madrid", "Lima", "Bogotá",
    "Buenos", "Aires", "Ana", "Luis", "Pedro", "Elena", "Sofía", "Juan",
    "Mateo", "Lucía", "Carmen", "Diego",
}

VOSOTROS_TOKENS = {
    "vosotros", "vosotras", "vuestro", "vuestra", "vuestros", "vuestras",
    "sois", "estáis", "vais", "dais", "veis", "tenéis", "queréis",
    "podéis", "sabéis", "venís", "decís", "hacéis", "habláis",
    "coméis", "vivís", "os",
}

SPANISH_CONSONANT_PLURALS = set()

ARTICLES = {"el", "la", "los", "las", "un", "una", "unos", "unas"}

EXTRA_TARGET_FORMS = {
    "al": ["prep_a"],
    "del": ["prep_de"],
    "buen": ["adj_bueno"],
    "gran": ["adj_grande"],
    "ti": ["pron_tu"],
    "mí": ["pron_yo"],
    "contigo": ["prep_con", "pron_tu"],
    "conmigo": ["prep_con", "pron_yo"],
}


def _build_token_indexes():
    noun_toks = set()
    verb_toks = set()
    adj_toks = set()
    non_verb_toks = set()
    for _iid, typ, _w, _m, _lv, forms in ITEMS:
        for f in forms:
            fl = f.lower()
            if " " in fl:
                continue
            if typ == "noun":
                noun_toks.add(fl)
            elif typ == "verb":
                verb_toks.add(fl)
            elif typ == "adjective":
                adj_toks.add(fl)
            if typ != "verb":
                non_verb_toks.add(fl)
    for k in GLOSSARY:
        for sub in k.lower().split():
            non_verb_toks.add(sub)
    obj_verb_followers = set()
    skip_non_obj = GUSTAR_ONLY_VERBS | {
        "hay", "es", "son", "soy", "eres", "estoy", "estás", "está",
        "estamos", "están", "voy", "vas", "va", "vamos", "van", "ser", "estar", "ir",
    }
    for _iid, typ, w, _m, _lv, forms in ITEMS:
        if typ != "verb":
            continue
        for f in forms:
            fl = f.lower()
            if " " in fl or fl == w.lower():
                continue
            if fl not in non_verb_toks and fl not in skip_non_obj:
                obj_verb_followers.add(fl)
    adj_preceders = {
        "es", "eres", "soy", "somos", "son",
        "está", "estás", "estoy", "estamos", "están",
        "muy", "tan", "más", "poco", "bastante", "algo",
        "un", "una", "el", "la", "los", "las",
    } | noun_toks
    return (
        noun_toks,
        verb_toks,
        adj_toks,
        noun_toks & verb_toks,
        adj_toks & verb_toks,
        obj_verb_followers,
        adj_preceders,
    )


(
    NOUN_TOKENS,
    VERB_TOKENS,
    ADJ_TOKENS,
    AMBIGUOUS_NOUN_VERB,
    AMBIGUOUS_ADJ_VERB,
    OBJECT_PRONOUN_VERB_FOLLOWERS,
    ADJ_PRECEDERS,
) = _build_token_indexes()


def tokens(text):
    t = text.lower()
    for p in PUNCT:
        t = t.replace(p, " ")
    return t.split()


def find_seq(toks, seq):
    n = len(seq)
    return any(toks[i:i + n] == seq for i in range(len(toks) - n + 1))


def find_positions(toks, seq):
    n = len(seq)
    return [i for i in range(len(toks) - n + 1) if toks[i:i + n] == seq]


def detect_targets(answer, overrides=None):
    """正解文に含まれる学習対象と語形を探す。

    挨拶・再帰動詞・慣用表現などの保護スパンに含まれる語や、
    品詞同形異義語（trabajo/ayuda/limpio/la 等）は文脈で判定する。
    """
    toks = tokens(answer)
    protected_spans = set()
    for item_id, typ, _w, _m, _lv, forms in ITEMS:
        is_protected_item = typ == "greeting" or item_id in PROTECTED_SPAN_IDS or item_id in REFLEXIVE_VERB_IDS
        if not is_protected_item:
            continue
        for f in forms:
            seq = f.lower().split()
            if typ != "greeting" and len(seq) <= 1:
                continue
            for i in find_positions(toks, seq):
                protected_spans.update(range(i, i + len(seq)))

    has_tener_verb = any(t in toks for t in ("tengo", "tienes", "tiene", "tenemos", "tienen", "cuántos"))

    result = {}
    for item_id, typ, _w, _m, _lv, forms in ITEMS:
        is_protected_item = typ == "greeting" or item_id in PROTECTED_SPAN_IDS or item_id in REFLEXIVE_VERB_IDS
        found = []
        for f in forms:
            seq = f.lower().split()
            for i in find_positions(toks, seq):
                inside = all(j in protected_spans for j in range(i, i + len(seq)))
                if inside and not is_protected_item:
                    continue
                if item_id in REFLEXIVE_VERB_IDS and len(seq) == 1 and inside:
                    continue
                prev = toks[i - 1] if i > 0 else ""
                if item_id == "pron_la" and seq == ["la"]:
                    nxt = toks[i + 1] if i + 1 < len(toks) else ""
                    if nxt not in OBJECT_PRONOUN_VERB_FOLLOWERS:
                        continue
                if len(seq) == 1 and seq[0] in AMBIGUOUS_NOUN_VERB:
                    is_single_noun_excl = len(toks) == 1 and seq[0] == "ayuda"
                    is_noun_ctx = is_single_noun_excl or prev in DET_OR_PREP_BEFORE_NOUN or prev in NOUN_TAKING_VERBS
                    if typ == "verb" and is_noun_ctx:
                        continue
                    if typ == "noun" and not is_noun_ctx:
                        continue
                if len(seq) == 1 and seq[0] in AMBIGUOUS_ADJ_VERB:
                    is_adj_ctx = prev in ADJ_PRECEDERS
                    if typ == "verb" and is_adj_ctx:
                        continue
                    if typ == "adjective" and not is_adj_ctx:
                        continue
                if item_id == "noun_ano" and seq == ["años"] and has_tener_verb:
                    continue
                found.append(f)
                break
        if found:
            result[item_id] = found

    for i, tok in enumerate(toks):
        if i in protected_spans:
            continue
        mapped_ids = EXTRA_TARGET_FORMS.get(tok)
        if not mapped_ids:
            continue
        for mapped_id in mapped_ids:
            if mapped_id in {row[0] for row in ITEMS}:
                forms_list = result.setdefault(mapped_id, [])
                if tok not in forms_list:
                    forms_list.append(tok)

    if overrides:
        for rid in overrides.get("remove_targets", []):
            result.pop(rid, None)
        for aid, aforms in overrides.get("add_targets", {}).items():
            result[aid] = list(aforms)
    return result


def strip_accents(s):
    return "".join(c for c in unicodedata.normalize("NFD", s) if unicodedata.category(c) != "Mn")


def _build_verb_plural1():
    out = set()
    for _iid, typ, _w, _m, _lv, forms in ITEMS:
        if typ != "verb":
            continue
        for f in forms:
            fl = f.lower()
            if " " not in fl and (fl.endswith("mos") or fl == "somos"):
                out.add(fl)
    return out


PLURAL1_VERBS = _build_verb_plural1()

MASC_TO_FEM_SELF_ADJ = {
    "cansado": "cansada",
    "ocupado": "ocupada",
    "listo": "lista",
    "contento": "contenta",
    "solo": "sola",
    "enfermo": "enferma",
    "enojado": "enojada",
    "nervioso": "nerviosa",
    "tranquilo": "tranquila",
    "seguro": "segura",
}

MASC_SUBJECT_GUARD_RE = re.compile(
    r"\b(él|padre|hermano|hijo|abuelo|novio|esposo|amigo|hombre|niño|perro|"
    r"carro|jefe|profesor|vecino|compañero|cliente|cuarto|hotel|restaurante|pan)\b",
    re.IGNORECASE,
)

LATAM_SYNONYM_PAIRS = [
    ("carro", ["auto", "coche"]),
    ("carros", ["autos", "coches"]),
    ("manejo", ["conduzco"]),
    ("manejas", ["conduces"]),
    ("maneja", ["conduce"]),
    ("manejamos", ["conducimos"]),
    ("manejan", ["conducen"]),
    ("manejar", ["conducir"]),
    ("plátano", ["banana"]),
    ("plátanos", ["bananas"]),
    ("celular", ["teléfono"]),
    ("celulares", ["teléfonos"]),
]


def _match_case(src, target):
    if src and src[0].isupper():
        return target[0].upper() + target[1:]
    return target


def _strip_subject_prefix(answer, subject_lower):
    """文頭（平叙または ¿）の主語代名詞を省略した形を作る。後続が動詞のときのみ返す。"""
    is_q = answer.startswith("¿")
    body = answer[1:] if is_q else answer
    prefix = subject_lower + " "
    if not body.lower().startswith(prefix):
        return None
    rest = body[len(prefix):]
    rest_toks = tokens(rest)
    if not rest_toks:
        return None
    next_tok = rest_toks[1] if rest_toks[0] == "no" and len(rest_toks) > 1 else rest_toks[0]
    if next_tok not in VERB_TOKENS:
        return None
    cap_rest = rest[0].upper() + rest[1:]
    return ("¿" + cap_rest) if is_q else cap_rest


def _with_feminine_self_adj(sentence):
    toks = tokens(sentence)
    if not any(t in ("estoy", "estás", "soy", "eres", "siento", "sientes") for t in toks):
        return None
    if MASC_SUBJECT_GUARD_RE.search(sentence):
        return None
    updated = sentence
    changed = False
    for masc, fem in MASC_TO_FEM_SELF_ADJ.items():
        pat = re.compile(rf"\b{re.escape(masc)}\b")
        if pat.search(updated):
            updated = pat.sub(fem, updated)
            changed = True
    return updated if changed and updated != sentence else None


def alternatives(answer, accepted):
    base_list = [answer] + list(accepted)
    toks = answer.split()
    first = toks[0].lower().strip(PUNCT)
    second = toks[1].lower().strip(PUNCT) if len(toks) > 1 else ""
    third = toks[2].lower().strip(PUNCT) if len(toks) > 2 else ""

    # 1. Yo 省略・付加
    if answer.startswith("Yo "):
        # 動詞が続くときだけ Yo を省略できる（Yo también. → También. にはしない）
        if second in FIRST_PERSON_VERBS or (second == "no" and third in FIRST_PERSON_VERBS):
            rest = answer[3:]
            base_list.append(rest[0].upper() + rest[1:])
    elif first in FIRST_PERSON_VERBS:
        base_list.append("Yo " + answer[0].lower() + answer[1:])
    elif first == "no" and len(toks) > 1 and toks[1].lower().strip(PUNCT) in FIRST_PERSON_VERBS:
        # 否定文：No quiero café. → Yo no quiero café.
        base_list.append("Yo " + answer[0].lower() + answer[1:])

    # 2. Nosotros / Tú / Ustedes の主語省略・付加
    if answer.startswith("Nosotros ") and (
        second in PLURAL1_VERBS or (second == "no" and third in PLURAL1_VERBS)
    ):
        rest = answer[len("Nosotros "):]
        base_list.append(rest[0].upper() + rest[1:])
    elif not answer.startswith(("¿", "¡")) and (
        first in PLURAL1_VERBS
        or (first == "no" and len(toks) > 1 and second in PLURAL1_VERBS)
    ):
        base_list.append("Nosotros " + answer[0].lower() + answer[1:])

    for subj in ("tú", "ustedes"):
        omitted = _strip_subject_prefix(answer, subj)
        if omitted:
            base_list.append(omitted)

    # 3. 1・2人称の状態形容詞（-o → -a）
    fem_variants = []
    for s in list(base_list):
        fv = _with_feminine_self_adj(s)
        if fv:
            fem_variants.append(fv)
    base_list.extend(fem_variants)

    # 4. 中南米・一般同義表現の語置換（単語境界のみ）
    syn_variants = []
    for s in list(base_list):
        for src_word, repls in LATAM_SYNONYM_PAIRS:
            pat = re.compile(rf"\b{re.escape(src_word)}\b", re.IGNORECASE)
            if pat.search(s):
                for r in repls:
                    syn_variants.append(pat.sub(lambda m, r=r: _match_case(m.group(0), r), s))
    base_list.extend(syn_variants)

    seen, out = set(), []
    for a in base_list:
        if a != answer and a not in seen:
            seen.add(a)
            out.append(a)
    return out


PERSON_LABELS = ["私", "あなた", "彼・彼女"]
SPECIAL_VERB_LABELS = {
    "hay": "ある（haber）",
    "voy": "私", "soy": "私", "estoy": "私", "doy": "私", "sé": "私", "veo": "私", "oigo": "私",
    "eres": "あなた", "vas": "あなた", "ves": "あなた", "das": "あなた",
    "es": "彼・彼女", "va": "彼・彼女", "está": "彼・彼女", "da": "彼・彼女",
    "son": "彼ら／あなたたち", "van": "彼ら／あなたたち", "están": "彼ら／あなたたち",
    "dan": "彼ら／あなたたち", "ven": "彼ら／あなたたち",
}


def form_label(item, form):
    """動詞の語形に「誰の形か」を添える（例: quiero → querer・私）。"""
    _id, typ, word, _m, _lv, forms = item
    if typ != "verb" or word in ("gustar", "encantar", "importar", "interesar", "molestar", "costar", "ocurrir", "resultar"):
        return word
    f = form.lower()
    if f == word or (f.startswith(word[:-2]) and f.endswith(("me", "te", "se", "nos")) and " " not in f):
        return f"{word}の原形"
    if f.startswith("me "):
        return f"{word}・私"
    if f.startswith("te "):
        return f"{word}・あなた"
    if f.startswith("nos "):
        return f"{word}・私たち"
    if f.startswith("se "):
        return f"{word}・彼ら／あなたたち" if f.endswith("n") else f"{word}・彼・彼女"
    if f in SPECIAL_VERB_LABELS:
        lbl = SPECIAL_VERB_LABELS[f]
        return lbl if lbl.startswith("ある") else f"{word}・{lbl}"
    if f.endswith("mos"):
        return f"{word}・私たち"
    if f.endswith("n") and f not in ("pon",):
        return f"{word}・彼ら／あなたたち"
    if form in forms:
        idx = forms.index(form)
        if idx < len(PERSON_LABELS):
            return f"{word}・{PERSON_LABELS[idx]}"
    return word


def explanation(answer, targets, note):
    item_by_id = {i[0]: i for i in ITEMS}
    toks = tokens(answer)

    def position(phrase):
        seq = phrase.lower().split()
        for i in range(len(toks) - len(seq) + 1):
            if toks[i:i + len(seq)] == seq:
                return i
        return len(toks)

    entries = []
    covered = set()
    for item_id, forms in targets.items():
        item = item_by_id[item_id]
        word, meaning = item[2], item[3]
        form = forms[0]
        covered.update(form.lower().split())
        label = form_label(item, form)
        line = f"{form} = {meaning}" if label == form.lower() else f"{form} = {meaning}（{label}）"
        if item_id in NOUNS:
            gender, article = NOUNS[item_id]
            g = "男性名詞" if gender == "masculine" else "女性名詞"
            line += f"［{g}・{article} {word}］"
        entries.append((position(form), line))
    used_words = set()
    for key in sorted(GLOSSARY, key=lambda k: -len(k.split())):
        ks = key.split()
        if not find_seq(toks, ks) or set(ks) <= covered or used_words & set(ks):
            continue
        used_words.update(ks)
        entries.append((position(key), f"{key} = {GLOSSARY[key]}"))
    lines = [line for _pos, line in sorted(entries, key=lambda e: e[0])]
    if note:
        lines.append(note)
    return "\n".join(lines)


def unknown_tokens(answer, targets):
    known = set()
    for forms in targets.values():
        for f in forms:
            known.update(f.lower().split())
    for key in GLOSSARY:
        known.update(key.split())
    out = []
    for raw in answer.split():
        w = raw.strip(PUNCT)
        if not w or w in PROPER_NOUNS:
            continue  # 固有名詞
        if w.lower() not in known:
            out.append(w)
    return out


def question_level(q, item_levels):
    """出題レベル ＝ max(文章レベル, 含まれる単語の難易度)"""
    return max([q["sentenceLevel"]] + [item_levels.get(t, 1) for t in q["targetItemIds"]])


def check_article_gender(answer, targets):
    """冠詞と名詞の性の一致チェック。問題があればエラーメッセージ一覧を返す。"""
    toks = tokens(answer)
    item_by_id = {i[0]: i for i in ITEMS}
    errs = []
    for iid, forms in targets.items():
        if iid not in NOUNS:
            continue
        gender, article = NOUNS[iid]
        word = item_by_id[iid][2].lower()
        for f in forms:
            seq = f.lower().split()
            if len(seq) != 1:
                continue
            tok = seq[0]
            is_singular = tok == word
            for pos in find_positions(toks, seq):
                if pos == 0:
                    continue
                prev = toks[pos - 1]
                if is_singular:
                    if prev in ("el", "un") and article != "el":
                        errs.append(f"冠詞と性の不一致（女性名詞に {prev} {tok}）: {answer}")
                    if prev in ("la", "una") and gender != "feminine":
                        errs.append(f"冠詞と性の不一致（男性名詞に {prev} {tok}）: {answer}")
                else:
                    if prev in ("los", "unos") and gender != "masculine":
                        errs.append(f"複数冠詞と性の不一致（女性名詞に {prev} {tok}）: {answer}")
                    if prev in ("las", "unas") and gender != "feminine":
                        errs.append(f"複数冠詞と性の不一致（男性名詞に {prev} {tok}）: {answer}")
    return errs


def change_report(old_questions, old_items, questions, new_item_levels):
    """既存の問題がどう変わるかをまとめる。(表示する行, 影響のある問題数) を返す。"""
    old_levels = {i["itemId"]: i["difficultyLevel"] for i in old_items}
    old_by_id = {q["questionId"]: q for q in old_questions}
    new_by_id = {q["questionId"]: q for q in questions}

    target_changed = []
    level_changed = []
    added_by_item = {}
    removed_by_item = {}
    for qid, old in sorted(old_by_id.items()):
        new = new_by_id.get(qid)
        if new is None:
            continue
        before, after = set(old["targetItemIds"]), set(new["targetItemIds"])
        if before != after:
            target_changed.append((qid, new["answerEs"], sorted(before), sorted(after)))
            for t in after - before:
                added_by_item.setdefault(t, []).append(qid)
            for t in before - after:
                removed_by_item.setdefault(t, []).append(qid)
        lv_before = question_level(old, old_levels)
        lv_after = question_level(new, new_item_levels)
        if lv_before != lv_after:
            level_changed.append((qid, new["answerEs"], lv_before, lv_after))
    removed_ids = sorted(set(old_by_id) - set(new_by_id))
    new_ids = sorted(set(new_by_id) - set(old_by_id))
    old_item_ids = set(old_levels.keys())
    new_item_ids = set(new_item_levels.keys())
    removed_item_ids = sorted(old_item_ids - new_item_ids)
    added_item_ids = sorted(new_item_ids - old_item_ids)

    lines = ["===== 既存の問題への影響 ====="]
    lines.append(f"なくなる単語ID（学習履歴との紐づきに注意）: {len(removed_item_ids)} 件")
    for iid in removed_item_ids:
        lines.append(f"    {iid}")
    lines.append(f"新しい単語ID: {len(added_item_ids)} 件")
    lines.append(f"対象単語が変わった既存の問題: {len(target_changed)} 問")
    for item_id, qids in sorted(added_by_item.items(), key=lambda kv: -len(kv[1])):
        lines.append(f"  + {item_id} が加わる問題: {len(qids)} 問")
    for item_id, qids in sorted(removed_by_item.items(), key=lambda kv: -len(kv[1])):
        lines.append(f"  - {item_id} が外れる問題: {len(qids)} 問")
    for qid, ans, before, after in target_changed[:30]:
        lines.append(f"    {qid} {ans}  {before} → {after}")
    if len(target_changed) > 30:
        lines.append(f"    ... 他 {len(target_changed) - 30} 問")
    lines.append(f"出題レベルが変わった既存の問題: {len(level_changed)} 問")
    for qid, ans, lb, la in level_changed:
        lines.append(f"    {qid} {ans}  Lv.{lb} → Lv.{la}")
    lines.append(f"なくなる問題ID（文章の学習記録が引き継がれない）: {len(removed_ids)} 件")
    for qid in removed_ids:
        lines.append(f"    {qid} {old_by_id[qid]['answerEs']}")
    lines.append(f"新しい問題: {len(new_ids)} 問")
    impacted = (
        len({q[0] for q in target_changed} | {q[0] for q in level_changed})
        + len(removed_ids)
        + len(removed_item_ids)
    )
    return lines, impacted


def main():
    args = set(sys.argv[1:])
    apply_changes = "--apply" in args
    dry_run = "--dry-run" in args
    old_ids = {}
    old_questions = []
    old_items = []
    old_path = os.path.join(DATA, "questions.json")
    if os.path.exists(old_path):
        old_questions = json.load(open(old_path, encoding="utf-8"))
        for q in old_questions:
            old_ids[q["answerEs"]] = q["questionId"]
    items_path = os.path.join(DATA, "items.json")
    if os.path.exists(items_path):
        old_items = json.load(open(items_path, encoding="utf-8"))

    item_ids = {i[0] for i in ITEMS}
    assert len(item_ids) == len(ITEMS), "itemId が重複しています"

    words_lower = [i[2].lower() for i in ITEMS]
    dup_words = {w for w in words_lower if words_lower.count(w) > 1}
    assert not dup_words, f"word が重複しています: {dup_words}"

    bad_ellipsis = [i[0] for i in ITEMS if "..." in i[2] or "…" in i[2]]
    assert not bad_ellipsis, f"単語問題にできない word（... を含む）があります: {bad_ellipsis}"

    answers = [s[2] for s in SENTENCES]
    dup = {a for a in answers if answers.count(a) > 1}
    assert not dup, f"正解文が重複しています: {dup}"

    prompts = [s[1] for s in SENTENCES]
    dup_prompts = {p for p in prompts if prompts.count(p) > 1}
    assert not dup_prompts, f"問題文が重複しています: {dup_prompts}"

    errors = []
    for iid, _typ, _w, _m, _lv, forms in ITEMS:
        for f in forms:
            for tok in tokens(f):
                if tok in VOSOTROS_TOKENS:
                    errors.append(f"vosotros 表現が語形に含まれています ({iid}): {f}")

    used_ids = set(old_ids.values())
    next_no = 1
    questions = []
    for row in SENTENCES:
        if len(row) == 5:
            level, ja, es, accepted, note = row
            overrides = None
        else:
            level, ja, es, accepted, note, overrides = row
        for marker in ("ではなく", "— ", "？—", "…"):
            if marker in ja:
                errors.append(f"日本語問題文に下書き痕跡 ({marker}): {ja}")
        if "digo," in es.lower():
            errors.append(f"不自然な表現 (digo,): {es}")
        for ans in [es] + list(accepted):
            for tok in tokens(ans):
                if tok in VOSOTROS_TOKENS:
                    errors.append(f"vosotros 表現が含まれています: {ans}")
        targets = detect_targets(es, overrides)
        if not targets:
            errors.append(f"学習対象を含まない文: {es}")
        qid = old_ids.get(es)
        if qid is None:
            while f"q{next_no:03d}" in used_ids:
                next_no += 1
            qid = f"q{next_no:03d}"
            used_ids.add(qid)
        unknown = unknown_tokens(es, targets)
        if unknown:
            errors.append(f"説明のない語 {unknown}: {es}")
        errors.extend(check_article_gender(es, targets))
        es_toks = tokens(es)
        covered_idx = set()
        for forms in targets.values():
            for f in forms:
                seq = tokens(f)
                for pos in find_positions(es_toks, seq):
                    covered_idx.update(range(pos, pos + len(seq)))
        proper_lower = {p.lower() for p in PROPER_NOUNS}
        all_tokens_accounted = all(
            idx in covered_idx or tok in ARTICLES or tok in proper_lower
            for idx, tok in enumerate(es_toks)
        )
        questions.append({
            "questionId": qid,
            "questionType": (
                "word"
                if len(es_toks) <= 2 and len(targets) == 1 and all_tokens_accounted
                else "sentence"
            ),
            "sentenceLevel": level,
            "promptJa": ja,
            "answerEs": es,
            "acceptedAnswers": alternatives(es, accepted),
            "explanationJa": explanation(es, targets, note),
            "targetItemIds": list(targets.keys()),
            "targetWordForms": targets,
        })

    missing_old = set(old_ids.values()) - {q["questionId"] for q in questions}
    if missing_old:
        errors.append(f"既存の問題が見つかりません: {sorted(missing_old)}")

    counts = {i: 0 for i in item_ids}
    for q in questions:
        for t in q["targetItemIds"]:
            counts[t] += 1
    few = {k: v for k, v in counts.items() if v < 5}
    if few:
        errors.append(f"例文が5つ未満の学習対象: {few}")

    # 出題レベル（文章レベルと含まれる単語の難易度の最大値）で、
    # 各学習対象が自分の難易度のうちに5つ以上の例文を持つこと
    item_level = {i[0]: i[4] for i in ITEMS}
    low = {}
    for item_id, lv in item_level.items():
        n = sum(
            1 for q in questions
            if item_id in q["targetItemIds"]
            and max([q["sentenceLevel"]] + [item_level[t] for t in q["targetItemIds"]]) <= lv
        )
        if n < 5:
            low[item_id] = n
    if low:
        errors.append(f"自分の難易度で出題できる例文が5つ未満の学習対象: {low}")

    # 既存の問題への影響（エラーがあっても先に表示する）
    report, impacted = change_report(old_questions, old_items, questions, item_level)
    print("\n".join(report))

    nouns = [i for i, t, *_ in ITEMS if t == "noun"]
    missing = [i for i in nouns if i not in NOUNS]
    unknown = [i for i in NOUNS if i not in nouns]
    bad_articles = [
        (i, NOUNS[i]) for i in NOUNS
        if NOUNS[i][0] not in ("masculine", "feminine") or NOUNS[i][1] not in ("el", "la", "los", "las")
    ]
    if missing or unknown or bad_articles:
        print(f"名詞登録の不備 missing={missing} / unknown={unknown} / bad_articles={bad_articles}")
        sys.exit(1)

    if errors:
        print("\n".join(errors))
        sys.exit(1)

    def qid_sort_key(q):
        qid = q["questionId"]
        if qid.startswith("q") and qid[1:].isdigit():
            return (0, int(qid[1:]), qid)
        return (1, 0, qid)

    questions.sort(key=qid_sort_key)

    def item_json(i, t, w, m, lv, f):
        d = {"itemId": i, "type": t, "word": w, "meaningJa": m, "difficultyLevel": lv, "forms": f}
        if i in NOUNS:
            d["gender"], d["article"] = NOUNS[i]
        return d

    items = [item_json(*row) for row in ITEMS]

    if dry_run:
        print(f"学習対象 {len(items)} 個 / 問題 {len(questions)} 問（--dry-run のため書き込みません）")
        return
    if impacted and not apply_changes:
        print(f"既存の問題 {impacted} 問に影響があるため、反映していません。"
              "上の一覧を確認し、問題なければ --apply を付けて再実行してください。")
        sys.exit(2)

    json.dump(items, open(items_path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    json.dump(questions, open(old_path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print(f"学習対象 {len(items)} 個 / 問題 {len(questions)} 問")
    for lv in sorted({q['sentenceLevel'] for q in questions}):
        print(f"  文レベル{lv}: {sum(1 for q in questions if q['sentenceLevel'] == lv)} 問")
    print(f"  学習対象あたりの例文数: 最小 {min(counts.values())} / 最大 {max(counts.values())}")


if __name__ == "__main__":
    main()
