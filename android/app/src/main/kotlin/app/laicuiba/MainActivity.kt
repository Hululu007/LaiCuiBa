package app.laicuiba

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Same channel as the original APK, so a user-installed nodejs-mobile
        // libnode.so keeps working with our CatVod host.
        NodeRuntime.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // Hands a verified update APK to the system installer.
        ApkInstaller.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // Device model name shown to LAN peers.
        DeviceInfo.attach(flutterEngine.dartExecutor.binaryMessenger)
        // Phone's system cast / screen mirroring entry point.
        CastSettings.attach(this, flutterEngine)
        // Saves backups through the system document picker on Android.
        BackupExport.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (BackupExport.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}
