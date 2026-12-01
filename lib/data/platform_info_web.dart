import 'package:flutter/foundation.dart';

/// Web 環境でスマートフォン・タブレット系OS（Android / iOS）かどうかを判定する。
bool isMobileDevice() =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;
