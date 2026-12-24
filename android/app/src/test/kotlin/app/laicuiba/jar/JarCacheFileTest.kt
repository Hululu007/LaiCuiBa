package app.laicuiba.jar

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/**
 * The Android side of the jar cache naming rules. Dart's `jar_cache_status_test`
 * and `jar_stager_test` lock the same rules on the desktop side; both must move
 * together.
 */
class JarCacheFileTest {
    private val filesDir = File("files")
    private val digest = "a".repeat(32)
    private val addressHash = "b".repeat(32)

    @Test
    fun `a declared digest names the cache file by its content`() {
        assertEquals("$digest.jar", JarCacheFile.name(addressHash, digest))
    }

    @Test
    fun `without a declared digest the name comes from the address`() {
        assertEquals("url_$addressHash.jar", JarCacheFile.name(addressHash, null))
    }

    @Test
    fun `the cache lives in the Dart data root under jars`() {
        val expected = File(File(File(File(filesDir, ".config"), "lai_cui_ba"), "jars"), "$digest.jar")
        assertEquals(expected, JarCacheFile.file(filesDir, addressHash, digest))
    }
}
