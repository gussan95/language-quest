library;

export 'reminder_bridge_stub.dart'
    if (dart.library.js_interop) 'reminder_bridge_web.dart'
    if (dart.library.io) 'reminder_bridge_native.dart';
