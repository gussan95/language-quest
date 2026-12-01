import 'speech_engine.dart';

/// 音声機能の設定。中南米のスペイン語を基本とする。
/// 地域の優先順はここを変えれば切り替えられる。
class SpeechConfig {
  const SpeechConfig({
    this.spanishVoiceLocales = const [
      'es-419',
      'es-MX',
      'es-US',
      'es-CO',
      'es-AR',
      'es',
    ],
    this.recognitionLocales = const ['es-419', 'es-MX', 'es-US', 'es-ES'],
    this.spanishRate = 0.9,
    this.maxListenDuration = const Duration(seconds: 15),
  });

  /// スペイン語の読み上げ音声の優先順（先頭ほど優先。'es' は es 系すべてに一致）。
  /// 一致する音声がなければ、中南米の音声 → その他（スペインなど）の順に探す。
  final List<String> spanishVoiceLocales;

  /// 音声認識で試す言語の順（対応していない言語なら次を試す）
  final List<String> recognitionLocales;

  /// 読み上げ速度（1.0 が標準。学習用に少しゆっくり）
  final double spanishRate;

  /// 録音を自動で止めるまでの最長時間（止め忘れ・連続録音の防止）
  final Duration maxListenDuration;
}

/// 中南米（スペイン語圏の米州）の地域コード。419 はラテンアメリカ全体。
const Set<String> latinAmericaRegions = {
  '419', 'mx', 'us', 'co', 'ar', 'cl', 'pe', 've', 'ec', 'gt', 'cu', 'bo', //
  'do', 'hn', 'py', 'sv', 'ni', 'cr', 'pa', 'uy', 'pr',
};

/// 優先順に従って音声を選ぶ。
///
/// 1. 優先リストの地域に完全一致する音声（リストの順。同じ地域なら端末内の音声を優先）
/// 2. 同じ言語で、中南米の地域の音声（端末の一覧の順に関係なく中南米を優先）
/// 3. 同じ言語のその他の音声（es-ES、地域なしの es など）
/// 該当がなければ null（その言語の音声がない）。
SpeechVoice? pickVoice(List<SpeechVoice> voices, List<String> preferred) {
  String norm(String tag) => tag.replaceAll('_', '-').toLowerCase();
  String language(String tag) => norm(tag).split('-').first;
  String region(String tag) {
    final parts = norm(tag).split('-');
    return parts.length > 1 ? parts[1] : '';
  }

  // 端末内の音声（オフラインでも使える）を先にする
  final ordered = [
    ...voices.where((v) => v.localService),
    ...voices.where((v) => !v.localService),
  ];

  for (final want in preferred) {
    final w = norm(want);
    if (!w.contains('-')) {
      continue;
    }
    for (final v in ordered) {
      if (norm(v.lang) == w) {
        return v;
      }
    }
  }
  final languages = preferred.map(language).toSet();
  final sameLanguage =
      ordered.where((v) => languages.contains(language(v.lang))).toList();
  for (final v in sameLanguage) {
    if (latinAmericaRegions.contains(region(v.lang))) {
      return v;
    }
  }
  return sameLanguage.isEmpty ? null : sameLanguage.first;
}
