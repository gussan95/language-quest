import 'dart:io';

/// Android / iOS 実機かどうかを判定する（テスト実行時の Windows 等 VM では false）。
bool isMobileDevice() => Platform.isAndroid || Platform.isIOS;
