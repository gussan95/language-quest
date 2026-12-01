/// 実行環境に合ったバックアップファイル保存・読み込みサービスを選ぶ。
library;

export 'backup_file_stub.dart'
    if (dart.library.js_interop) 'backup_file_web.dart'
    if (dart.library.io) 'backup_file_native.dart';
