package app.laicuiba.jar

import java.io.File

/**
 * Where downloaded jars live on Android, matching Dart's `jar_cache_status.dart`
 * and the desktop `JarStager` (and the original app's layout):
 *
 *  - directory: `<filesDir>/.config/lai_cui_ba/jars` -- Dart's data root, so
 *    the source card can inspect the same folder from Dart;
 *  - name: a digest written in the config itself -> `<md5>.jar`; anything else
 *    (no digest, or a digest behind a checksum document) -> `url_<hash>.jar`.
 *
 * Pure path work so the JVM tests can cover it without an Android `Context`;
 * the directory is created by the caller before a download.
 */
internal object JarCacheFile {
    fun dir(filesDir: File): File =
        File(File(File(filesDir, ".config"), "lai_cui_ba"), "jars")

    fun name(addressHash: String, declaredMd5: String?): String =
        if (declaredMd5 == null) "url_$addressHash.jar" else "$declaredMd5.jar"

    fun file(filesDir: File, addressHash: String, declaredMd5: String?): File =
        File(dir(filesDir), name(addressHash, declaredMd5))
}
