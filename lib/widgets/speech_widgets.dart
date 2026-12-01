import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../speech/recognition_controller.dart';
import '../speech/speech_services.dart';
import '../speech/tts_controller.dart';

/// スピーカーアイコン。押すと [text] だけを読み上げる（解説や訳は読まない）。
/// 読み上げ中は停止アイコンになり、もう一度押すと止まる。
class SpeakButton extends StatelessWidget {
  const SpeakButton({
    super.key,
    required this.text,
    this.label,
    this.iconSize = 22,
    this.onDone,
  });

  final String text;

  /// 読み上げ・ツールチップに使う名前（省略時は読み上げる文）
  final String? label;
  final double iconSize;

  /// 押した後に呼ぶ（入力欄にフォーカスを戻すなど）
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final services = SpeechScope.maybeOf(context);
    if (services == null) {
      return const SizedBox.shrink();
    }
    final tts = services.tts;
    final key = TtsController.keyFor(text);
    final name = label ?? text;
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) {
        final speaking = tts.speakingKey == key;
        final tooltip = speaking ? '読み上げを停止' : '「$name」を読み上げ';
        return IconButton(
          tooltip: tooltip,
          iconSize: iconSize,
          // スマホでも押しやすいよう、48x48 の押せる範囲を確保する
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          color: Theme.of(context).colorScheme.primary,
          isSelected: speaking,
          icon: Icon(Icons.volume_up_outlined, semanticLabel: tooltip),
          selectedIcon:
              Icon(Icons.stop_circle_outlined, semanticLabel: tooltip),
          onPressed: () => _press(context, services),
        );
      },
    );
  }

  Future<void> _press(BuildContext context, SpeechServices services) async {
    // 録音中に読み上げると自分の音声を拾うので、録音は中止する
    if (services.recognition.isActive) {
      services.recognition.cancel();
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    onDone?.call();
    final outcome = await services.tts.toggle(text);
    final message = switch (outcome) {
      TtsOutcome.unsupported =>
        kIsWeb ? 'このブラウザは音声の読み上げに対応していません' : 'この端末は音声の読み上げに対応していません',
      TtsOutcome.noVoice => 'スペイン語の音声が見つかりません。端末やブラウザの設定でスペイン語の音声を追加してください',
      TtsOutcome.failed => '読み上げに失敗しました',
      _ => null,
    };
    if (message != null && messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          key: const Key('speechSnackBar'),
          content: Text(message),
        ));
    }
  }
}

/// 解答入力欄の横のマイクボタン。録音中は停止ボタンになる。
class MicButton extends StatelessWidget {
  const MicButton({super.key, required this.onStart, this.enabled = true});

  /// マイクボタンが押されたとき（録音の開始は呼び出し側で行う）
  final VoidCallback onStart;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final services = SpeechScope.maybeOf(context);
    if (services == null) {
      return const SizedBox.shrink();
    }
    final recognition = services.recognition;
    return ListenableBuilder(
      listenable: recognition,
      builder: (context, _) {
        final active = recognition.isActive;
        final scheme = Theme.of(context).colorScheme;
        if (active) {
          return IconButton.filled(
            key: const Key('micStopButton'),
            tooltip: '録音を停止',
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            style: IconButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.stop, semanticLabel: '録音を停止'),
            onPressed: recognition.stop,
          );
        }
        return IconButton.filledTonal(
          key: const Key('micButton'),
          tooltip: recognition.isSupported
              ? '音声で入力（スペイン語）'
              : (kIsWeb ? '音声入力（このブラウザは非対応）' : '音声入力（この端末は非対応）'),
          iconSize: 28,
          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
          icon: Icon(
            recognition.isSupported ? Icons.mic_none : Icons.mic_off_outlined,
            semanticLabel: '音声で入力',
            color: recognition.isSupported ? null : scheme.outline,
          ),
          onPressed: enabled ? onStart : null,
        );
      },
    );
  }
}

/// 音声入力の状態（録音中・認識結果・失敗の理由）の表示
class RecognitionStatusText extends StatelessWidget {
  const RecognitionStatusText({super.key});

  @override
  Widget build(BuildContext context) {
    final services = SpeechScope.maybeOf(context);
    if (services == null) {
      return const SizedBox.shrink();
    }
    final recognition = services.recognition;
    return ListenableBuilder(
      listenable: recognition,
      builder: (context, _) {
        final message = recognition.message;
        if (message == null) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final color = recognition.isError
            ? Colors.red.shade700
            : recognition.status == RecognitionStatus.listening
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant;
        final icon = switch (recognition.status) {
          RecognitionStatus.listening => Icons.graphic_eq,
          RecognitionStatus.requestingPermission => Icons.hourglass_top,
          RecognitionStatus.done => Icons.edit_note,
          _ => Icons.error_outline,
        };
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          // 画面読み上げソフトにも状態の変化を伝える
          child: Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    message,
                    key: const Key('recognitionStatus'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 初めてマイクを使う前の説明。続ける場合は true。
Future<bool> showMicNotice(BuildContext context, String locale) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('音声入力について'),
      content: Text(
        kIsWeb
            ? '・このあとブラウザがマイクの使用許可を求めます。「許可」を選んでください。\n'
                '・音声はブラウザの音声認識サービス（$locale・スペイン語）で文字にします。'
                'Chrome・Edge などでは音声がインターネット経由で認識サービスに送られるため、'
                'オンライン接続が必要です。\n'
                '・認識結果は入力欄に入るだけで、自動では採点しません。'
                '確認・修正してから「解答を確認」を押してください。\n'
                '・発音の良し悪しは採点しません。'
            : '・このあと端末がマイクの使用許可を求めます。「許可」を選んでください。\n'
                '・音声は端末の音声認識サービス（$locale・スペイン語）で文字にします。'
                '端末の設定によっては音声がインターネット経由で認識サービスに送られるため、'
                'オンライン接続が必要になる場合があります。\n'
                '・認識結果は入力欄に入るだけで、自動では採点しません。'
                '確認・修正してから「解答を確認」を押してください。\n'
                '・発音の良し悪しは採点しません。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('micNoticeContinue'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('マイクを使う'),
        ),
      ],
    ),
  );
  return ok ?? false;
}
