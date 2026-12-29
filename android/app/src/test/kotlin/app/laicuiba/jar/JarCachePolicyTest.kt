package app.laicuiba.jar

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Both branches of the shared freshness contract. Dart's `jar_stager_test`
 * exercises the same rule against a real HTTP server.
 */
class JarCachePolicyTest {
    @Test
    fun `a declared digest hits on matching content regardless of age`() {
        assertTrue(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = true,
                contentMatches = true,
                ageMillis = Long.MAX_VALUE,
            ),
        )
    }

    @Test
    fun `a declared digest misses when content does not match`() {
        assertFalse(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = true,
                contentMatches = false,
                ageMillis = 0,
            ),
        )
    }

    @Test
    fun `without a digest a file is reused for a day`() {
        assertTrue(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = false,
                contentMatches = false,
                ageMillis = 0,
            ),
        )
        assertTrue(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = false,
                contentMatches = false,
                ageMillis = JarCachePolicy.TTL_MILLIS - 1,
            ),
        )
        assertFalse(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = false,
                contentMatches = false,
                ageMillis = JarCachePolicy.TTL_MILLIS,
            ),
        )
        // A future mtime (clock skew) must not pin the cache forever.
        assertFalse(
            JarCachePolicy.isFresh(
                exists = true,
                hasDeclaredDigest = false,
                contentMatches = false,
                ageMillis = -1000,
            ),
        )
    }

    @Test
    fun `a missing file never hits`() {
        assertFalse(JarCachePolicy.isFresh(false, true, true, 0))
        assertFalse(JarCachePolicy.isFresh(false, false, false, 0))
    }
}
