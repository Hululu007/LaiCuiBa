package app.laicuiba.jar

/**
 * Freshness contract for a downloaded jar, kept in sync with Dart's
 * `JarStager` (`lib/services/jar_stager.dart`):
 *
 *  - A declared md5 pins one immutable version: the cache hits when the file
 *    exists and its bytes match the digest, never by age. A tampered or
 *    half-replaced file fails the check and is downloaded again.
 *  - Without a declared digest there is nothing to verify, so a cached file
 *    is reused for 24 hours.
 *
 * Pure arithmetic so the JVM unit tests can cover both branches without an
 * Android `Context`.
 */
object JarCachePolicy {
    const val TTL_MILLIS = 24L * 60 * 60 * 1000

    fun isFresh(
        exists: Boolean,
        hasDeclaredDigest: Boolean,
        contentMatches: Boolean,
        ageMillis: Long,
    ): Boolean {
        if (!exists) return false
        if (hasDeclaredDigest) return contentMatches
        return ageMillis in 0 until TTL_MILLIS
    }
}
