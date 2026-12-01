/// 実行環境に合ったアプリ内アップデートサービスを選ぶ。
library;

export 'app_update_stub.dart'
    if (dart.library.js_interop) 'app_update_web.dart'
    if (dart.library.io) 'app_update_native.dart';
