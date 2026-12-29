import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'backup_file_service.dart';

BackupFileService createBackupFileService() => WebBackupFileService();

class WebBackupFileService implements BackupFileService {
  @override
  bool get isSupported =>
      globalContext.has('document') &&
      globalContext.has('Blob') &&
      globalContext.has('URL');

  @override
  Future<bool> saveJsonFile({
    required String fileName,
    required String content,
  }) =>
      saveTextFile(
        fileName: fileName,
        content: content,
        mimeType: 'application/json;charset=utf-8',
      );

  @override
  Future<bool> saveTextFile({
    required String fileName,
    required String content,
    required String mimeType,
  }) async {
    if (!isSupported) {
      return false;
    }
    try {
      final parts = <JSAny>[content.toJS].toJS;
      final options = JSObject()..['type'] = mimeType.toJS;
      final blobCtor = globalContext['Blob'] as JSFunction;
      final blob = blobCtor.callAsConstructor<JSObject>(parts, options);
      final urlObj = globalContext['URL'] as JSObject;
      final url = urlObj.callMethod<JSString>('createObjectURL'.toJS, blob);

      final doc = globalContext['document'] as JSObject;
      final anchor = doc.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
      anchor['href'] = url;
      anchor['download'] = fileName.toJS;
      final body = doc['body'] as JSObject?;
      body?.callMethod<JSAny?>('appendChild'.toJS, anchor);
      anchor.callMethod<JSAny?>('click'.toJS);
      body?.callMethod<JSAny?>('removeChild'.toJS, anchor);
      Timer(const Duration(seconds: 1), () {
        urlObj.callMethod<JSAny?>('revokeObjectURL'.toJS, url);
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> pickJsonFile() {
    final doc = globalContext['document'] as JSObject?;
    if (doc == null || !globalContext.has('FileReader')) {
      return Future.value(null);
    }
    final completer = Completer<String?>();
    final input = doc.callMethod<JSObject>('createElement'.toJS, 'input'.toJS);
    input['type'] = 'file'.toJS;
    input['accept'] = '.json,application/json'.toJS;

    void finish(String? value) {
      if (!completer.isCompleted) {
        completer.complete(value);
      }
    }

    input['onchange'] = ((JSAny? _) {
      final files = input['files'] as JSObject?;
      final length = (files?['length'] as JSNumber?)?.toDartInt ?? 0;
      if (files == null || length == 0) {
        finish(null);
        return;
      }
      final file = files['0'] as JSObject?;
      if (file == null) {
        finish(null);
        return;
      }
      final readerCtor = globalContext['FileReader'] as JSFunction;
      final reader = readerCtor.callAsConstructor<JSObject>();
      reader['onload'] = ((JSAny? _) {
        finish(reader['result']?.dartify() as String?);
      }).toJS;
      reader['onerror'] = ((JSAny? _) => finish(null)).toJS;
      reader.callMethod<JSAny?>('readAsText'.toJS, file, 'utf-8'.toJS);
    }).toJS;

    input['oncancel'] = ((JSAny? _) => finish(null)).toJS;
    input.callMethod<JSAny?>('click'.toJS);
    return completer.future;
  }
}
