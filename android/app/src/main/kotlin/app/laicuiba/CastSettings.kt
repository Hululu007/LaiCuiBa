package app.laicuiba

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Opens the phone's built-in cast / wireless display screen so the user can
/// pick a Miracast or vendor screen-mirroring receiver. Same channel and method
/// name as the original 1.1.9 Android app.
object CastSettings {
    private const val CHANNEL = "app.laicuiba/cast"
    private const val ACTION_CAST_SETTINGS = "android.settings.CAST_SETTINGS"
    // Removed from android.provider.Settings on recent compileSdk levels;
    // keep the literal action used by the original Android app.
    private const val ACTION_WIFI_DISPLAY_SETTINGS = "android.settings.WIFI_DISPLAY_SETTINGS"

    fun attach(activity: Activity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openCastSettings" -> result.success(open(activity))
                    else -> result.notImplemented()
                }
            }
    }

    private fun open(activity: Activity): Boolean {
        val actions = listOf(ACTION_CAST_SETTINGS, ACTION_WIFI_DISPLAY_SETTINGS)
        for (action in actions) {
            val intent = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                activity.startActivity(intent)
                return true
            } catch (_: Exception) {
                // Try the next known system cast entry point.
            }
        }
        return false
    }
}
