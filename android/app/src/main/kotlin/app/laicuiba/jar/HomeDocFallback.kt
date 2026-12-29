package app.laicuiba.jar

/**
 * One cached remote home document of a source, plus the timestamps that decide
 * when it may be used again.
 *
 * [text] is the exact JSON the source told us to use. [jarRetryAt] is when the
 * jar gets another chance at its own `homeContent` (it is known to throw on
 * this document); [fetchFailedAt] spaces out re-downloads after a failed
 * refresh so one unreachable document cannot stall every refresh behind a full
 * connect timeout. A zero timestamp means "never happened".
 *
 * Deliberately free of Android API: everything that decides *whether* to use
 * this document lives in [HomeDocPolicy] and is unit-tested on the JVM, which
 * is the only way this path gets coverage -- the project has no instrumented
 * test target and a real jar cannot be loaded off-device.
 */
internal class HomeDoc(
    @Volatile var text: String = "",
    @Volatile var fetchedAt: Long = 0L,
    @Volatile var jarRetryAt: Long = 0L,
    @Volatile var fetchFailedAt: Long = 0L,
)

/**
 * When [HomeDoc] may answer instead of the jar or the network.
 *
 * The jar is always tried first, so a jar that gets fixed is never masked by a
 * cached copy. Only after it has failed *this* document is it skipped, and only
 * for a while; the copy then serves refreshes that would otherwise pay a
 * thrown stack trace plus a download of a document that changes roughly never.
 *
 * Callers pass `SystemClock.elapsedRealtime()`: no clock is read here, so the
 * decisions are testable with plain numbers.
 */
internal object HomeDocPolicy {
    /** How long a downloaded document is served without asking the jar again. */
    const val TTL_MILLIS = 10 * 60 * 1000L

    /** After a failed refresh, wait this long before the network is tried again. */
    const val RETRY_MILLIS = 60 * 1000L

    /** After the jar failed this document, skip the jar for this long. */
    const val JAR_RETRY_MILLIS = 5 * 60 * 1000L

    /** Roughly one document per remote `ext.json` a config can carry. */
    const val LIMIT = 64

    /** The copy is recent enough to hand out without re-checking the source. */
    fun isFresh(doc: HomeDoc, now: Long): Boolean =
        doc.text.isNotEmpty() && now - doc.fetchedAt < TTL_MILLIS

    /**
     * True when the jar is known to fail this document and the copy is still
     * fresh: answer from the cache without a round trip and without a thrown
     * stack trace. Once the copy goes stale the jar is tried again.
     */
    fun skipsJar(doc: HomeDoc, now: Long): Boolean =
        isFresh(doc, now) && now < doc.jarRetryAt

    /**
     * True when the copy in hand should be served instead of downloading again:
     * it is fresh, or the last refresh failed moments ago. A stale document
     * still beats a dead page -- only the refresh failed, the categories we
     * already have are the source's own.
     */
    fun servesCached(doc: HomeDoc, now: Long): Boolean =
        doc.text.isNotEmpty() &&
            (isFresh(doc, now) || recentlyFailedFetch(doc, now))

    /**
     * True when there is nothing to serve and the last download failed moments
     * ago: skip the attempt so an unreachable document cannot put a connect
     * timeout in front of every refresh. The caller rethrows the jar's own
     * failure instead.
     */
    fun backsOffFetch(doc: HomeDoc, now: Long): Boolean =
        doc.text.isEmpty() && recentlyFailedFetch(doc, now)

    /** The jar threw this document again: skip it for a while. */
    fun onJarFailed(doc: HomeDoc, now: Long) {
        doc.jarRetryAt = now + JAR_RETRY_MILLIS
    }

    /** A download landed and parsed: remember it, and let the jar have another go later. */
    fun onFetched(doc: HomeDoc, text: String, now: Long) {
        doc.text = text
        doc.fetchedAt = now
        doc.fetchFailedAt = 0L
        doc.jarRetryAt = now + JAR_RETRY_MILLIS
    }

    /** The download failed, or answered something that is not a document. */
    fun onFetchFailed(doc: HomeDoc, now: Long) {
        doc.fetchFailedAt = now
    }

    private fun recentlyFailedFetch(doc: HomeDoc, now: Long): Boolean =
        doc.fetchFailedAt != 0L && now - doc.fetchFailedAt < RETRY_MILLIS
}

/**
 * Reads the two fields a csp spider's `ext` string can carry.
 *
 * `ext` reaches the bridge as Dart's `Map.toString()` (`{json: https://...}`,
 * unquoted keys and bare values) but a real JSON object is just as valid, so
 * every value's own quote is optional. Both regexes are compiled once: this
 * runs on every `home`, and compiling a pattern per refresh was pure waste.
 */
internal object ExtJson {
    // The URL may carry a query, hence '?' and '&' are part of the value.
    private val URL = Regex("""json["']?\s*[:=]\s*["']?(https?://[^\s,}\]"']+)""")
    private val USER_AGENT = Regex("""(?i)user[-_]?agent["']?\s*[:=]\s*["']?([^\s,}\]"']+)""")

    /** The `ext.json` address the source declared, or "" when it declared none. */
    fun homeUrl(ext: String): String = first(URL, ext)

    /** The `user-agent` the source declared, or "" when it declared none. */
    fun userAgent(ext: String): String = first(USER_AGENT, ext)

    private fun first(pattern: Regex, ext: String): String =
        pattern.find(ext)?.groupValues?.getOrNull(1) ?: ""
}
