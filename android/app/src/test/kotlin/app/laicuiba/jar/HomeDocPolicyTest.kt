package app.laicuiba.jar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The refresh policy behind `JarBridge.homeWithFallback`.
 *
 * These assertions are the reason this code was pulled out of `JarBridge`: the
 * fallback only fires for a handful of csp jars, and a jar cannot be loaded off
 * a device, so the timing rules had no coverage at all before.
 */
class HomeDocPolicyTest {
    private val t0 = 1_000L
    private val docText = """{"class":["直播","剧集"]}"""

    private fun fetched(at: Long = t0): HomeDoc =
        HomeDoc().also { HomeDocPolicy.onFetched(it, docText, at) }

    private fun minutes(n: Long) = n * 60_000L

    @Test
    fun `a jar that failed this document is skipped while the copy is fresh`() {
        val doc = fetched()
        HomeDocPolicy.onJarFailed(doc, t0)
        assertTrue(HomeDocPolicy.skipsJar(doc, t0))
        // Just inside the jar's own retry window.
        assertTrue(HomeDocPolicy.skipsJar(doc, t0 + minutes(5) - 1))
        // The window ends: the jar is tried first again, so a fixed jar is
        // never masked by the cached copy.
        assertFalse(HomeDocPolicy.skipsJar(doc, t0 + minutes(5)))
    }

    @Test
    fun `a fresh copy no longer skips the jar once its ttl runs out`() {
        val doc = fetched()
        // A recent failure, so the jar window is still open when the TTL ends:
        // the copy going stale is then the only reason to try the jar.
        HomeDocPolicy.onJarFailed(doc, t0 + minutes(6))
        assertTrue(HomeDocPolicy.skipsJar(doc, t0 + minutes(10) - 1))
        assertFalse(HomeDocPolicy.skipsJar(doc, t0 + minutes(10)))
    }

    @Test
    fun `an empty document is never fresh, however its timestamps look`() {
        val doc = HomeDoc()
        HomeDocPolicy.onJarFailed(doc, t0)
        assertFalse(HomeDocPolicy.isFresh(doc, t0))
        assertFalse(HomeDocPolicy.skipsJar(doc, t0))
        assertFalse(HomeDocPolicy.servesCached(doc, t0))
    }

    @Test
    fun `a fresh copy is served instead of downloading again`() {
        val doc = fetched()
        assertTrue(HomeDocPolicy.servesCached(doc, t0 + minutes(9)))
        assertFalse(HomeDocPolicy.servesCached(doc, t0 + minutes(10)))
    }

    @Test
    fun `a stale copy is still served when the last refresh failed a moment ago`() {
        val doc = fetched()
        HomeDocPolicy.onFetchFailed(doc, t0 + minutes(10))
        assertTrue(HomeDocPolicy.servesCached(doc, t0 + minutes(10)))
        // 59s after the failure: still cooling down.
        assertTrue(HomeDocPolicy.servesCached(doc, t0 + minutes(10) + 59_000))
        // A minute later the refresh is attempted again.
        assertFalse(HomeDocPolicy.servesCached(doc, t0 + minutes(10) + minutes(1)))
    }

    @Test
    fun `a failure timestamp left at zero never counts as recent`() {
        val doc = fetched()
        // elapsedRealtime() can be small right after boot; a zero stamp must
        // not be read as "failed at time 0", or every refresh would be served
        // from a stale copy for a minute after the device starts.
        assertFalse(HomeDocPolicy.servesCached(doc, t0 + minutes(20)))
        assertFalse(HomeDocPolicy.backsOffFetch(HomeDoc(), 1_000))
    }

    @Test
    fun `with nothing cached a recent failure skips the download attempt`() {
        val doc = HomeDoc()
        assertFalse(HomeDocPolicy.backsOffFetch(doc, t0))
        HomeDocPolicy.onFetchFailed(doc, t0)
        assertTrue(HomeDocPolicy.backsOffFetch(doc, t0))
        assertTrue(HomeDocPolicy.backsOffFetch(doc, t0 + 59_000))
        assertFalse(HomeDocPolicy.backsOffFetch(doc, t0 + minutes(1)))
    }

    @Test
    fun `a cached copy means the failure cooldown is served rather than skipped`() {
        val doc = fetched()
        HomeDocPolicy.onFetchFailed(doc, t0 + minutes(20))
        // There is something to answer with, so the request is never a dead
        // end -- backsOffFetch only applies when there is nothing to serve.
        assertFalse(HomeDocPolicy.backsOffFetch(doc, t0 + minutes(20)))
        assertTrue(HomeDocPolicy.servesCached(doc, t0 + minutes(20)))
    }

    @Test
    fun `an accepted download replaces the copy and clears the failure stamp`() {
        val doc = HomeDoc()
        HomeDocPolicy.onFetchFailed(doc, t0)
        HomeDocPolicy.onFetched(doc, docText, t0 + 5_000)
        assertEquals(docText, doc.text)
        assertEquals(t0 + 5_000, doc.fetchedAt)
        assertEquals(0L, doc.fetchFailedAt)
        assertEquals(t0 + 5_000 + HomeDocPolicy.JAR_RETRY_MILLIS, doc.jarRetryAt)
    }

    @Test
    fun `a rejected download keeps the previous copy and records when it happened`() {
        val doc = fetched()
        HomeDocPolicy.onFetchFailed(doc, t0 + minutes(15))
        assertEquals(docText, doc.text)
        assertEquals(t0, doc.fetchedAt)
        assertEquals(t0 + minutes(15), doc.fetchFailedAt)
        // Stale but usable: the source's own categories beat an empty page.
        assertTrue(HomeDocPolicy.servesCached(doc, t0 + minutes(15)))
    }

    @Test
    fun `a refresh cycle skips the jar, then retries it, then refetches`() {
        // Refresh 1: jar throws, the document parses and is kept.
        val now = t0
        val doc = HomeDoc()
        HomeDocPolicy.onJarFailed(doc, now)
        HomeDocPolicy.onFetched(doc, docText, now)

        // Refresh 2 (a second later): the jar is known to fail, so it is not
        // even called -- the whole point of the cache.
        assertTrue(HomeDocPolicy.skipsJar(doc, now + 1_000))

        // Refresh 3 (six minutes later): the jar gets another chance. It fails
        // again, and the copy is still inside its TTL, so it is served.
        val later = now + minutes(6)
        assertFalse(HomeDocPolicy.skipsJar(doc, later))
        HomeDocPolicy.onJarFailed(doc, later)
        assertTrue(HomeDocPolicy.servesCached(doc, later))

        // Refresh 4 (eleven minutes after the fetch): the copy is stale, the
        // jar is tried and fails, and the document is downloaded again.
        val stale = now + minutes(11)
        assertFalse(HomeDocPolicy.isFresh(doc, stale))
        assertFalse(HomeDocPolicy.servesCached(doc, stale))
        assertFalse(HomeDocPolicy.backsOffFetch(doc, stale))
        HomeDocPolicy.onFetched(doc, docText, stale)
        assertEquals(stale, doc.fetchedAt)
        assertTrue(HomeDocPolicy.skipsJar(doc, stale + 1_000))
    }

    @Test
    fun `the cache limit is high enough for a large config`() {
        // One entry per remote ext.json; a config with more than a few dozen
        // such sources is unusual, and dropping the map is harmless anyway.
        assertTrue(HomeDocPolicy.LIMIT >= 32)
    }
}
