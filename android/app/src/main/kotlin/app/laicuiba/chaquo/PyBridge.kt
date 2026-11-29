package app.laicuiba.chaquo

import com.chaquo.python.Python
import org.json.JSONObject

/// In-process Python host for TVBox `.py` sources, reached from Dart through
/// `dart_lang.jni`. There is no subprocess on Android: `runner.dispatch` takes
/// one JSON request and returns one JSON reply, exactly the wire format the
/// desktop host uses on stdin/stdout.
object PyBridge {
    private val runner by lazy {
        Python.getInstance().getModule("runner")
    }

    /// Mirrors `SourceHost._send`: {'id':n,'ok':bool,'result'|'error':...}.
    /// All exceptions are caught here so a broken source never surfaces as a
    /// JNI exception (which would abort the Dart isolate).
    @JvmStatic
    fun exec(requestJson: String): String {
        return try {
            runner.callAttr("dispatch", requestJson).toString()
        } catch (e: Throwable) {
            JSONObject()
                .put("id", JSONObject.NULL)
                .put("ok", false)
                .put("error", "PyBridge: ${e.message ?: "unknown error"}")
                .toString()
        }
    }
}
