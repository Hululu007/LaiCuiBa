package app.laicuiba

import com.github.catvod.Proxy

/**
 * The Dart-side proxy listener's port, published to the catvod runtime.
 *
 * Both spider runtimes build their proxy addresses through
 * `com.github.catvod.Proxy.getUrl()` -- `Spider.proxyUrl` (`do=jar`) and quickjs
 * `Global.proxyUrl` (`do=js`) -- which reads a static port that starts at -1.
 * Nothing ever called `Proxy.set`, so every such address came out as
 * `http://127.0.0.1:-1/proxy`: the `port` op answered `reply { null }` (ok:true,
 * result:null, so Dart saw no error), and the failure only surfaced later as an
 * unreachable proxy. Dart does hand the real port over -- `SourceHost.start`
 * sends `{op: port, port: <listener>}` once the listener is bound -- it was
 * simply dropped on the floor.
 *
 * One listener serves every runtime, so both bridges may publish the same value;
 * the last write wins and they agree.
 */
internal object ProxyPort {
    /** 0 until the Dart side reports a listener. */
    @Volatile
    var current: Int = 0
        private set

    /**
     * Publishes [port] to the catvod runtime.
     *
     * A non-positive [port] clears the previous value: it means the Dart side has
     * no listener, and keeping a stale port would point spiders at a closed
     * socket. Returns whether a usable port was installed.
     */
    @JvmStatic
    fun accept(port: Int): Boolean {
        if (port > MAX_PORT) return false
        if (port <= 0) {
            current = 0
            Proxy.set(-1)
            return false
        }
        current = port
        Proxy.set(port)
        return true
    }

    private const val MAX_PORT = 65535
}
