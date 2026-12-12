package app.laicuiba

import android.app.Application
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform

/// Starts Chaquopy once, before any Dart code can reach the Python bridge.
/// The runtime needs an Android Context, which is only available here; doing
/// it in the bridge would require Dart to pass a Context through JNI.
class LcbApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Catvod jars need the resumed Activity (not the Application Context)
        // to build their own panels and toasts.
        LcbActivityRef.install(this)
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(this))
        }
        // QuickJS sources need an Android Context for the catvod Spider base.
        app.laicuiba.quickjs.QuickJsBridge.init(this)
        // Jar-backed spiders (`csp_*`) share the same Runtime/Context setup.
        app.laicuiba.jar.JarBridge.init(this)
    }
}
