package app.laicuiba.jar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Naming rules for the read-only copy of a jar that cannot be chmod-ed in
 * place. The copy itself needs a real filesystem and an Android `Context`;
 * what can be wrong without one is the naming, and a wrong name is silent:
 * it either serves stale bytes or deletes a copy another loader is reading.
 */
class JarReadOnlyCopyTest {
    private val digest = "0123456789abcdef0123456789abcdef"
    private val owner = JarReadOnlyCopy.owner(digest)

    @Test
    fun `the owner keeps every source apart`() {
        assertEquals("local-$digest", owner)
        assertNotEquals(owner, JarReadOnlyCopy.owner("ffffffffffffffffffffffffffffffff"))
    }

    @Test
    fun `the same jar maps to the same copy`() {
        assertEquals(
            JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000),
            JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000),
        )
    }

    @Test
    fun `a replaced jar maps to a different copy`() {
        val before = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        // Same size, newer mtime: the file was replaced by another build.
        assertNotEquals(before, JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_999_000))
        // Different size, same mtime.
        assertNotEquals(before, JarReadOnlyCopy.name(owner, 40_000_001, 1_700_000_000_000))
    }

    @Test
    fun `a copy is a jar and its temporary file is not`() {
        val copy = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        assertTrue(copy.endsWith(".jar"))
        val tmp = JarReadOnlyCopy.tmpName(copy, 7)
        assertTrue(tmp.endsWith(".tmp"))
        // A `.tmp` must never look like a finished copy, or the prune below
        // could delete a file another thread is still writing.
        assertFalse(JarReadOnlyCopy.isPrunable(tmp, owner, copy))
    }

    @Test
    fun `each thread gets its own temporary file`() {
        val copy = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        assertNotEquals(JarReadOnlyCopy.tmpName(copy, 1), JarReadOnlyCopy.tmpName(copy, 2))
    }

    @Test
    fun `older copies of the same source are prunable, the current one is not`() {
        val keep = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        val older = JarReadOnlyCopy.name(owner, 39_000_000, 1_600_000_000_000)
        assertTrue(JarReadOnlyCopy.isPrunable(older, owner, keep))
        assertFalse(JarReadOnlyCopy.isPrunable(keep, owner, keep))
    }

    @Test
    fun `another source's copy is never pruned`() {
        val keep = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        val otherOwner = JarReadOnlyCopy.owner("ffffffffffffffffffffffffffffffff")
        val other = JarReadOnlyCopy.name(otherOwner, 40_000_000, 1_700_000_000_000)
        assertFalse(JarReadOnlyCopy.isPrunable(other, owner, keep))
    }

    @Test
    fun `a longer digest is not mistaken for a longer name of this source`() {
        // The separator after the digest is what separates them: without it,
        // `local-abc` would claim every file of `local-abcd...`.
        val keep = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        val longer = JarReadOnlyCopy.name(JarReadOnlyCopy.owner(digest + "ff"), 1, 1)
        assertFalse(JarReadOnlyCopy.isPrunable(longer, owner, keep))
    }

    @Test
    fun `unrelated files in the cache are left alone`() {
        val keep = JarReadOnlyCopy.name(owner, 40_000_000, 1_700_000_000_000)
        assertFalse(JarReadOnlyCopy.isPrunable("custom_spider.jar", owner, keep))
        assertFalse(JarReadOnlyCopy.isPrunable("$owner-notes.txt", owner, keep))
        assertFalse(JarReadOnlyCopy.isPrunable("local-other.jar", owner, keep))
    }
}
