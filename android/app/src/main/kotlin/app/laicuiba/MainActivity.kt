package app.laicuiba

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
    }
}
