package app.laicuiba.jar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Shared vectors with Dart's `test/jar_address_test.dart`. Both platforms must
 * agree on every shape a `spider` field can carry.
 */
class JarAddressTest {
    private val digest = "0123456789abcdef0123456789abcdef"

    @Test
    fun `plain remote URL keeps its location and declares no digest`() {
        val parsed = JarAddress.parse("  https://x.example/spider.jar  ")
        assertEquals("https://x.example/spider.jar", parsed.raw)
        assertEquals("https://x.example/spider.jar", parsed.location)
        assertTrue(parsed.isRemote)
        assertNull(parsed.md5)
        assertNull(parsed.md5Url)
        assertFalse(parsed.hasDeclaredDigest)
    }

    @Test
    fun `declared md5 is lower-cased and detached from the location`() {
        val parsed = JarAddress.parse(
            "https://x.example/spider.jar;md5;0123456789ABCDEF0123456789ABCDEF",
        )
        assertEquals("https://x.example/spider.jar", parsed.location)
        assertEquals(digest, parsed.md5)
        assertNull(parsed.md5Url)
    }

    @Test
    fun `empty declared digest means no digest, not invalid`() {
        val parsed = JarAddress.parse("https://x.example/spider.jar;md5;")
        assertEquals("https://x.example/spider.jar", parsed.location)
        assertFalse(parsed.hasDeclaredDigest)
    }

    @Test
    fun `a checksum URL is kept as md5Url`() {
        val parsed = JarAddress.parse(
            "https://x.example/spider.jar;md5;https://x.example/spider.jar.md5",
        )
        assertEquals("https://x.example/spider.jar", parsed.location)
        assertNull(parsed.md5)
        assertEquals("https://x.example/spider.jar.md5", parsed.md5Url)
        assertTrue(parsed.hasDeclaredDigest)
    }

    @Test
    fun `malformed digest is rejected before any download`() {
        val short = runCatching {
            JarAddress.parse("https://x.example/spider.jar;md5;abc")
        }.exceptionOrNull()
        assertTrue(short is IllegalArgumentException)
        val message = short!!.message!!
        assertTrue(message.contains("md5"))
        assertTrue(message.contains("32"))

        val long = runCatching {
            JarAddress.parse(
                "https://x.example/spider.jar;md5;0123456789abcdef0123456789abcdef00",
            )
        }.exceptionOrNull()
        assertTrue(long is IllegalArgumentException)
    }

    @Test
    fun `empty address is rejected`() {
        assertTrue(
            runCatching { JarAddress.parse("   ") }.exceptionOrNull()
                is IllegalArgumentException,
        )
        assertTrue(
            runCatching { JarAddress.parse(";md5;$digest") }.exceptionOrNull()
                is IllegalArgumentException,
        )
    }

    @Test
    fun `local shapes are not remote`() {
        assertFalse(JarAddress.parse("file:///data/user/0/x/spider.jar").isRemote)
        assertFalse(JarAddress.parse("file:/C:/x/spider.jar").isRemote)
        assertFalse(JarAddress.parse("C:/x/spider.jar").isRemote)
        assertTrue(JarAddress.parse("HTTPS://x.example/spider.jar").isRemote)
    }

    @Test
    fun `local paths normalise file urls and windows drive slashes`() {
        assertEquals(
            "/data/user/0/x/spider.jar",
            JarAddress.parse("FILE:///data/user/0/x/spider.jar").localPath,
        )
        assertEquals(
            "C:/x/spider.jar",
            JarAddress.parse("file:///C:/x/spider.jar").localPath,
        )
        assertEquals(
            "C:\\库\\spider.jar",
            JarAddress.parse("file:///C:\\库\\spider.jar").localPath,
        )
        assertEquals(
            "C:\\库\\spider.jar",
            JarAddress.parse("file:/C:\\库\\spider.jar").localPath,
        )
    }

    @Test
    fun `md5 documents accept bare digests and md5sum lines`() {
        assertEquals(digest, JarAddress.parseMd5Document(digest))
        assertEquals(
            digest,
            JarAddress.parseMd5Document("0123456789ABCDEF0123456789ABCDEF  spider.jar\n"),
        )
        assertEquals(
            digest,
            JarAddress.parseMd5Document("\uFEFF$digest\tspider.jar\r\n"),
        )
    }

    @Test
    fun `malformed md5 documents are rejected`() {
        val empty = runCatching { JarAddress.parseMd5Document("  \n") }.exceptionOrNull()
        assertTrue(empty is IllegalArgumentException)

        val tooLong = runCatching {
            JarAddress.parseMd5Document("a".repeat(4097) + digest)
        }.exceptionOrNull()
        assertTrue(tooLong is IllegalArgumentException)
        assertTrue(tooLong!!.message!!.contains("过长"))

        val bad = runCatching {
            JarAddress.parseMd5Document("abc  spider.jar")
        }.exceptionOrNull()
        assertTrue(bad is IllegalArgumentException)
        assertTrue(bad!!.message!!.contains("32 位十六进制"))
    }
}
