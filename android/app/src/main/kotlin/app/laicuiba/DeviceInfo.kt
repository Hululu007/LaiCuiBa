package app.laicuiba

import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes the human-readable device model (e.g. "Redmi 22041216C") so LAN
 * peers show the same name the phone does.
 */
object DeviceInfo {
    const val CHANNEL = "app.laicuiba/device"

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "model" -> result.success(Build.MODEL)
                else -> result.notImplemented()
            }
        }
    }
}
