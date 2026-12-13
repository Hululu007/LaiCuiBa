package app.laicuiba

import com.github.catvod.Proxy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The handshake that makes `Spider.proxyUrl` / `Global.proxyUrl` usable.
 *
 * Both build their address from the static `Proxy` port, which starts at -1.
 * The `port` op used to answer `reply { null }` without reading the request, so
 * the Dart listener's port never landed and every proxy address pointed at
 * `127.0.0.1:-1` -- silently, because the reply was still ok:true.
 */
class ProxyPortTest {
    @After
    fun reset() {
        ProxyPort.accept(0)
    }

    @Test
    fun `a reported listener port reaches the runtime`() {
        assertTrue(ProxyPort.accept(4321))
        assertEquals(4321, ProxyPort.current)
        assertEquals(4321, Proxy.getPort())
    }

    @Test
    fun `the proxy address uses the reported port instead of minus one`() {
        // The state before any report is what every spider used to see.
        Proxy.set(-1)
        assertEquals("http://127.0.0.1:-1/proxy", Proxy.getUrl(true))

        ProxyPort.accept(4321)
        assertEquals("http://127.0.0.1:4321/proxy", Proxy.getUrl(true))
    }

    @Test
    fun `a non-positive port clears the previous one`() {
        ProxyPort.accept(4321)

        assertFalse(ProxyPort.accept(0))
        assertEquals(0, ProxyPort.current)
        assertEquals(-1, Proxy.getPort())

        assertFalse(ProxyPort.accept(-5))
        assertEquals(-1, Proxy.getPort())
    }

    @Test
    fun `a port outside the 16-bit range is rejected without disturbing the last one`() {
        ProxyPort.accept(4321)

        assertFalse(ProxyPort.accept(65536))
        assertEquals(4321, ProxyPort.current)
        assertEquals(4321, Proxy.getPort())
    }

    @Test
    fun `the listener port is accepted again after a clear`() {
        // One listener serves every runtime, so a second bridge publishing the
        // same port must not be mistaken for a change.
        ProxyPort.accept(4321)
        ProxyPort.accept(0)
        assertTrue(ProxyPort.accept(4321))
        assertEquals("http://127.0.0.1:4321/proxy", Proxy.getUrl(true))
    }
}
