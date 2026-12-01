# -*- coding: utf-8 -*-
"""語彙500+拡充コンテンツの統合モジュール。"""

from content.items_lv1 import FIRST_PERSON_LV1, ITEMS_LV1, NOUNS_LV1
from content.items_lv2 import FIRST_PERSON_LV2, ITEMS_LV2, NOUNS_LV2
from content.items_lv3 import FIRST_PERSON_LV3, ITEMS_LV3, NOUNS_LV3

EXTRA_ITEMS = ITEMS_LV1 + ITEMS_LV2 + ITEMS_LV3
EXTRA_NOUNS = {**NOUNS_LV1, **NOUNS_LV2, **NOUNS_LV3}
EXTRA_FIRST_PERSON_VERBS = FIRST_PERSON_LV1 | FIRST_PERSON_LV2 | FIRST_PERSON_LV3

EXTRA_GLOSSARY = {
    "del": "de + el（〜の／〜から）",
    "unos": "いくつかの（男性名詞・複数）",
    "unas": "いくつかの（女性名詞・複数）",
    "buen": "良い（男性単数名詞の前）",
    "gran": "大きな／偉大な（名詞の前）",
    "mucha": "たくさんの（女性名詞）",
    "muchos": "たくさんの（複数）",
    "poca": "少しの（女性名詞）",
    "pocos": "少しの（複数）",
    "pocas": "少しの（女性・複数）",
    "algún": "ある／いくつかの（男性名詞）",
    "alguna": "ある／いくつかの（女性名詞）",
    "ningún": "少しも〜ない（男性名詞）",
    "ninguna": "少しも〜ない（女性名詞）",
    "juntos": "一緒に（男性・男女）",
    "juntas": "一緒に（女性のみ）",
    "más": "もっと／より〜",
    "menos": "より少ない／〜未満",
    "tan": "そんなに／同じくらい",
    "conmigo": "私と一緒に",
    "contigo": "あなたと一緒に",
    "uno": "1",
    "cuatro": "4",
    "cinco": "5",
    "seis": "6",
    "siete": "7",
    "ocho": "8",
    "nueve": "9",
    "diez": "10",
    "once": "11",
    "doce": "12",
    "quince": "15",
    "cincuenta": "50",
    "cien": "100",
    "mil": "1,000",
    "inglés": "英語",
    "española": "スペイン人の（女性）",
    "mexicano": "メキシコ人の（男性）",
    "mexicana": "メキシコ人の（女性）",
    "japonés": "日本語／日本人の",
    "japonesa": "日本人の（女性）",
    "medicina": "薬／医学",
    "pelota": "ボール",
    "televisión": "テレビ",
    "música": "音楽",
    "fútbol": "サッカー",
    "internet": "インターネット",
    "cuando": "〜するとき",
    "pesos": "ペソ（通貨）",
    "dólares": "ドル",
    "taza": "カップ",
    "tazas": "カップ（複数）",
    "vaso": "コップ",
    "vasos": "コップ（複数）",
    "plato": "お皿",
    "platos": "お皿（複数）",
    "medicinas": "薬（複数）",
    "próximo": "次の／来〜",
    "próxima": "次の／来〜",
    "pasado": "去〜／過去の",
    "último": "最後の",
    "mejor": "より良い／一番良い",
    "peor": "より悪い",
    "mayor": "年上の／より大きい",
    "menor": "年下の／より小さい",
    "primero": "最初に／1番目の",
    "primer": "最初の（男性単数名詞の前）",
    "primera": "1番目の（女性）",
    "mejores": "より良い（複数）",
    "diferente": "違う／異なる",
    "diferentes": "いろいろな／異なる（複数）",
    "toda": "すべての（女性）",
    "todas": "すべての（女性・複数）",
    "todos": "みんな／すべての（複数）",
}

EXTRA_SENTENCES = []
try:
    from content.sentences_lv1_a import SENTENCES_LV1_A

    EXTRA_SENTENCES.extend(SENTENCES_LV1_A)
except ImportError:
    pass

try:
    from content.sentences_lv1_b import SENTENCES_LV1_B

    EXTRA_SENTENCES.extend(SENTENCES_LV1_B)
except ImportError:
    pass

try:
    from content.sentences_lv2_a import SENTENCES_LV2_A

    EXTRA_SENTENCES.extend(SENTENCES_LV2_A)
except ImportError:
    pass

try:
    from content.sentences_lv2_b import SENTENCES_LV2_B

    EXTRA_SENTENCES.extend(SENTENCES_LV2_B)
except ImportError:
    pass

try:
    from content.sentences_lv3 import SENTENCES_LV3

    EXTRA_SENTENCES.extend(SENTENCES_LV3)
except ImportError:
    pass
