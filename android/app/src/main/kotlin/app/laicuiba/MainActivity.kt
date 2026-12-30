package app.laicuiba

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Same channel as the original APK, so a user-installed nodejs-mobile
        // libnode.so keeps working with our CatVod host.
        NodeRuntime.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // Node.js projects run as separate processes via libnode_runner.so.
        NodeProjectRuntime.attach(this, flutterEngine.dartExecutor.binaryMessenger)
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

    // CatVod jars (csp_ConfigCAT and friends) call
    // Activity.checkSelfPermission(READ/WRITE_EXTERNAL_STORAGE) at the start of
    // every action and request the permission when it is denied. The original
    // app targets SDK 28, where these are install-time permissions, so the
    // check always passes and no dialog is ever raised. On our higher targetSdk
    // the two permissions are not even declared in the manifest, so the system
    // permission controller rejects the request instantly ("None of [...] in
    // {}"), the dialog flashes and pauses this Activity; the jar's
    // Init.getActivity() then skips the paused record, gets a null Context and
    // dies in AlertDialog.Builder(null).getTheme(). Report them as granted, as
    // the original SDK-28 app does, so the jar never starts that cycle. We
    // keep our files in app-private storage, so no real storage permission is
    // needed. Every other permission still uses the platform behaviour.
    override fun checkSelfPermission(permission: String): Int {
        if (permission == Manifest.permission.READ_EXTERNAL_STORAGE ||
            permission == Manifest.permission.WRITE_EXTERNAL_STORAGE
        ) {
            return PackageManager.PERMISSION_GRANTED
        }
        return super.checkSelfPermission(permission)
    }
}
