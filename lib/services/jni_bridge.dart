import 'dart:isolate';

import 'package:jni/jni.dart';

/// Runs one synchronous JNI bridge call off the UI isolate.
///
/// `package:jni` calls are synchronous FFI: awaiting a wrapper that contains a
/// raw `JClass...call` still blocks the calling isolate until the native method
/// returns. On Android every Python host call (home/detail/player/proxy) goes
/// through here, and the Kotlin side does real work, so calling it on the UI
/// isolate froze the whole app.
///
/// Moving the call into [Isolate.run] keeps the UI isolate free. This is safe
/// because jni initializes itself per isolate and all JNI objects are created
/// and released inside the closure -- only Strings cross the isolate boundary.
Future<String> callJniBridge(String className, String request) {
  return Isolate.run(
    () => _callSync(className, request),
    debugName: 'LcbJniBridge',
  );
}

String _callSync(String className, String request) {
  final bridge = JClass.forName(className);
  final jRequest = request.toJString();
  try {
    const signature = '(Ljava/lang/String;)Ljava/lang/String;';
    final result = bridge.staticMethodId('exec', signature).call(
          bridge,
          JString.type,
          [jRequest],
        );
    return result.toDartString(releaseOriginal: true);
  } finally {
    jRequest.release();
    bridge.release();
  }
}
