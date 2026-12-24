package app.laicuiba.jar

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.util.Base64
import app.laicuiba.LcbActivityRef
import app.laicuiba.ProxyPort
import app.laicuiba.dialog.SpiderDialog
import com.fongmi.quickjs.host.Host
import com.github.catvod.crawler.Spider
import com.github.catvod.net.Download
import com.github.catvod.net.Net
import com.github.catvod.net.OkHttp
import com.github.catvod.utils.Crypto
import com.github.catvod.utils.Local
import com.github.catvod.utils.Path
import com.github.catvod.utils.RuntimeModule
import com.github.catvod.utils.Task
import dalvik.system.DexClassLoader
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * In-process host for jar-backed TVBox spiders (`api: "csp_XXXGuard"`).
 *
 * Mirrors `QuickJsBridge`: one JSON request in, one JSON reply out, driven from
 * Dart through `dart_lang.jni` with the same `{id, ok, result|error}` envelope.
 * The jar itself is downloaded, cached and loaded with the classes already in
 * the GPLv3 :catvod module -- no FongMi/TV app-private classes are needed here.
 *
 * Two caches, both keyed so that a config with many sites sharing one jar does
 * not download or dex it once per site:
 *   - `loaders` by md5(jar address) -- the DexClassLoader holds the jar's dex;
 *   - `spiders` by `sourceId|siteKey` -- each site keeps its own spider/login.
 */
object JarBridge {
    private var context: Context? = null
    private val loaders = ConcurrentHashMap<String, DexClassLoader>()
    private val spiders = ConcurrentHashMap<String, Spider>()
    /** The `api` each cached spider was constructed for. */
    private val spiderApis = ConcurrentHashMap<String, String>()
    private val proxyMethods = ConcurrentHashMap<String, Method>()

    /**
     * One in-flight initialization per spider key, joined by every later caller.
     *
     * `future.get(22s)` alone used to be the whole contract: on timeout the
     * caller got an error while the task kept occupying [initWorker], so the
     * user's retry queued behind it and repeated the jar download instead of
     * continuing the one already running. Now a retry joins this entry -- it
     * either gets the finished spider or keeps waiting on the same download --
     * and a genuine failure removes its own entry so the next tap starts over.
     */
    private class JarInit {
        lateinit var future: Future<Spider>
    }

    private val inits = ConcurrentHashMap<String, JarInit>()

    /**
     * One monitor per jar (md5 of its address) instead of one global lock.
     *
     * Resolving a jar is slow: a 32 MB download, `Path.setReadOnly`, the dex
     * build and the jar's own `Init.init`. Held on `this`, that serialized
     * every other jar's spider construction and every proxy request behind it;
     * per-jar it only serializes work on the *same* jar, which is all the
     * duplicate-dex protection ever needed.
     */
    private val jarLocks = ConcurrentHashMap<String, Any>()

    private fun lockFor(loaderKey: String): Any = jarLocks.computeIfAbsent(loaderKey) { Any() }

    /** A source's own remote home document, per (spider key, url). */
    private val homeDocs = ConcurrentHashMap<String, HomeDoc>()

    /**
     * A real in-memory cookie jar for the spiders, mirroring catvod's own
     * SessionCookies. Host.NONE returned "" / false for get/setCookie, which
     * silently dropped every Set-Cookie -- sites such as Bili need the cookie
     * from an earlier request on later ones, and without it the source answers
     * with a partial JSON (the NPE at Bili.homeContent). Keep one jar per spider
     * so logins/cookies never leak between sites.
     */
    private class MemoryCookies : Host {
        private val values = mutableListOf<Cookie>()

        @Synchronized
        override fun getCookie(url: String): String {
            val target = url.toHttpUrlOrNull() ?: return ""
            values.removeAll { it.expiresAt <= System.currentTimeMillis() }
            return values.filter { it.matches(target) }
                .sortedByDescending { it.path.length }
                .joinToString("; ") { "${it.name}=${it.value}" }
        }

        @Synchronized
        override fun setCookie(url: String, cookie: String): Boolean {
            val target = url.toHttpUrlOrNull() ?: return false
            val parsed = Cookie.parse(target, cookie) ?: return false
            val index = values.indexOfFirst {
                it.name == parsed.name && it.domain == parsed.domain && it.path == parsed.path
            }
            if (index >= 0) {
                if (parsed.expiresAt <= System.currentTimeMillis()) values.removeAt(index)
                else values[index] = parsed
            } else if (parsed.expiresAt > System.currentTimeMillis()) {
                values.add(parsed)
            }
            return true
        }
    }

    /// The jar most recently used by a `call`. A `/proxy` request carries no
    /// jar of its own (the source only passes query params), so -- just like
    /// FongMi's JarLoader.recent -- the last-loaded jar's Proxy class serves it.
    @Volatile
    private var recentJar = ""

    // JNI calls from Dart land on Flutter's UI thread. Every spider call is
    // dispatched like BieCuiLe's SiteViewModel: `Task.submit(callable,
    // TIMEOUT_VOD)` with a CallTimeout entered on that worker, so Dialog.show()
    // suspends the budget while a panel is open and a QR/cookie panel never
    // trips the 30s network budget. Actions use `Task.submitLarge` instead:
    // they can block for minutes inside the jar, and catvod's shared fixed(5)
    // pool is what home/category/detail/player also run on. The per-source
    // action slot (Dart side) is what stops two taps on one site from entering
    // the same Spider instance at once -- catvod makes it non-thread-safe.
    //
    // Several bundled jars unpack one shared native helper into
    // files/pvideo-x86_64 during spider construction and run it from their own
    // thread. Building spiders in parallel writes and executes that helper at
    // the same instant (ETXTBSY, "Text file busy"), so construction/init stays
    // on this single worker. This is host-specific hardening and does not alter
    // the action/timeout model above.
    private val initWorker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "LcbJarBridge-init").apply { isDaemon = true }
    }
    // Matches BieCuiLe Constant.TIMEOUT_VOD (30s). While a source dialog is
    // open, catvod's CallTimeout suspends this budget for the whole wait.
    private const val CALL_TIMEOUT_MILLIS = 30_000L
    // Panels that build their own AlertDialog cannot suspend catvod's
    // CallTimeout, so an action's budget must cover the whole user wait -- a QR
    // code that needs a second scan included. Ten minutes still bounds a jar
    // that never manages to open its panel: that thread can no longer be
    // interrupted (SystemClock.sleep ignores it), so the budget is what keeps
    // one stuck card from holding its site's action slot indefinitely.
    // Dart's channel budget is 30s longer (TvBoxSource._actionChannelTimeout)
    // and also counts an expiry as a completed hand-off, so this side always
    // answers first and the tap never turns into 「源没有响应」.
    private const val ACTION_TIMEOUT_MILLIS = 10 * 60 * 1000L
    private const val WORKER_TIMEOUT_SECONDS = 22L
    // Upper bound for one jar download. TV's JarLoader has none; 32 MB (the
    // value this replaced) rejected legitimate 40-100 MB csp jars, so the cap
    // sits above the ecosystem's largest while still stopping an endless or
    // mistaken response from filling the disk.
    private const val MAX_JAR_BYTES = 128L * 1024 * 1024

    /** Called once from LcbApplication, where an Android Context exists. */
    @JvmStatic
    fun init(app: Context) {
        context = app.applicationContext
        com.github.catvod.Runtime.set(app.applicationContext)
        // Jars build their own panels/toasts with the Activity's Resources;
        // null here makes actions such as 网盘排序 die on getResources().
        com.github.catvod.Runtime.setActivity { LcbActivityRef.get() }
        com.github.catvod.Runtime.setToast { text ->
            val activity = LcbActivityRef.get()
            activity?.runOnUiThread {
                android.widget.Toast.makeText(activity, text, android.widget.Toast.LENGTH_SHORT).show()
            }
        }
        // Catvod's generic panel protocol: the jar sends its own options JSON
        // from action(), the shell renders it and returns the answer verbatim.
        com.github.catvod.Runtime.setDialog { options, callback ->
            SpiderDialog.show(options, callback)
        }
    }

    private fun argsOf(request: JSONObject): Array<out Any?> {
        val raw = request.optString("args", "[]")
        val array = JSONArray(raw)
        return Array(array.length()) { idx -> array.opt(idx) }
    }

    /** md5(jar address) is the key of the loader cache. */
    private fun loaderKey(jar: String): String = Crypto.md5(jar)

    /**
     * The jar handed to `DexClassLoader`, guaranteed non-writable.
     *
     * Files under [Path.jar] live on internal storage and always accept the
     * chmod. A jar addressed directly -- a shared config's absolute path, or
     * anything on external storage where FUSE ignores file modes -- may not:
     * `setReadOnly()` then returns false and used to abort the whole source.
     * Instead, rebuild that jar once inside [Path.jar] and mark the copy, so the
     * original keeps its own permissions and the retry always succeeds. The
     * copy is reused while the source keeps the same length and mtime, so
     * replacing the jar re-copies instead of dexing stale bytes.
     *
     * The copy goes through a `.tmp` + rename, never [Path.copy] (which
     * swallows IOException): a half-written copy would otherwise be marked
     * read-only and handed to the dex loader as if it were complete.
     */
    private fun markReadOnly(file: File, address: String): File {
        if (file.setReadOnly()) return file
        val owner = JarReadOnlyCopy.owner(loaderKey(file.absolutePath))
        val copy = File(Path.jar(), JarReadOnlyCopy.name(owner, file.length(), file.lastModified()))
        if (!copy.exists()) {
            Path.requireSpace(Path.jar(), file.length())
            val tmp = File(Path.jar(), JarReadOnlyCopy.tmpName(copy.name, Thread.currentThread().id))
            Path.deleteIfExists(tmp)
            file.inputStream().use { input ->
                FileOutputStream(tmp).use { output -> input.copyTo(output) }
            }
            if (tmp.length() != file.length()) {
                tmp.delete()
                throw IllegalStateException("jar 复制不完整：$address")
            }
            Path.move(tmp, copy)
            // Keep one copy per source: replacing a jar three times must not
            // leave three of them in the cache. A copy another loader still
            // holds open stays readable -- an unlinked inode lives on. Only
            // finished `.jar` copies are pruned, never a racing `.tmp`.
            Path.jar().listFiles()?.forEach { old ->
                if (JarReadOnlyCopy.isPrunable(old.name, owner, copy.name)) old.delete()
            }
        }
        if (!copy.setReadOnly()) throw IllegalStateException("jar 无法标记为只读，dex 无法加载：$address")
        return copy
    }

    /**
     * Moves a jar cached by an older build (`cacheDir/jar/<md5(address)>.jar`)
     * to its new name so an upgrade does not download it again. Only a file
     * whose bytes match a known digest is moved; with no digest declared the
     * move is safe as well, the freshness check still reads the file's mtime.
     * Best effort: any failure leaves the normal download path to run.
     */
    private fun adoptLegacyCache(address: String, expected: String, target: File) {
        if (target.exists()) return
        val legacy = File(Path.jar(), Crypto.md5(address) + ".jar")
        if (!legacy.exists() || legacy.length() == 0L) return
        if (expected.isNotEmpty() && !Crypto.equals(legacy, expected)) return
        try {
            target.parentFile?.mkdirs()
            Path.move(legacy, target)
        } catch (_: Exception) {
            // Fall through to a fresh download.
        }
    }

    /**
     * Resolve a jar address to a local file and dex it. The address shapes
     * (`url;md5;checksum`, a checksum URL, plain http(s), `file://`, bare
     * absolute path) are parsed by [JarAddress], shared with Dart's
     * `JarAddress`. The bare form matters for local zip packages: import
     * freezes `./custom_spider_cat.jar` into an absolute path under the app
     * data dir, and JarBridge receives it verbatim.
     *
     * Remote jars follow [JarCachePolicy], the same contract as Dart's
     * `JarStager`: a declared digest hits only while the cached bytes match
     * (no age expiry); without one the cached file is reused for 24 hours.
     * Downloads land in the same folder and under the same names the desktop
     * cache uses ([JarCacheFile]), so the source card sees the same files;
     * `Path.jar()` stays the scratch area for dex output and read-only copies.
     * The DexClassLoader's parent is the catvod spider classloader so
     * `com.github.catvod.crawler.Spider` is the *same* class on both sides.
     */
    private fun loader(jar: String): DexClassLoader {
        val key = loaderKey(jar)
        loaders[key]?.let { return it }
        synchronized(lockFor(key)) {
            loaders[key]?.let { return it }
            val ctx = context ?: error("Jar host has no Android Context")
            val parsed = JarAddress.parse(jar)
            val address = parsed.location
            var expected = parsed.md5 ?: ""
            if (parsed.md5Url != null) {
                expected = JarAddress.parseMd5Document(OkHttp.string(parsed.md5Url))
            }

            val file = when {
                // Path.local strips "file:/" but never URL-decodes. Older builds
                // froze the jar with Uri.file(), percent-encoding Chinese dirs
                // (%E5%B0%8F...), so decode those stored URIs before resolving;
                // literal Chinese paths (from the current import) decode to
                // themselves. Uri.decode leaves '+' and other literals intact.
                address.lowercase().startsWith("file") -> Path.local(Uri.decode(address))
                // A bare absolute path (zip imported by an even older build)
                // is already literal -- no URI decoding needed.
                address.startsWith("/") -> Path.local(address)
                parsed.isRemote -> {
                    // Only a digest written in the config itself takes part in
                    // the name; a checksum document needs the network first.
                    val target = JarCacheFile.file(ctx.filesDir, Crypto.md5(address), parsed.md5)
                    adoptLegacyCache(address, expected, target)
                    val exists = Path.exists(target)
                    val hasDigest = expected.isNotEmpty()
                    val matches = hasDigest && exists && Crypto.equals(target, expected)
                    val age = if (exists) System.currentTimeMillis() - target.lastModified() else Long.MAX_VALUE
                    val fresh = JarCachePolicy.isFresh(
                        exists = exists,
                        hasDeclaredDigest = hasDigest,
                        contentMatches = matches,
                        ageMillis = age,
                    )
                    if (fresh) {
                        target
                    } else {
                        // Same call as TV's JarLoader.loadJar, plus a cap: a
                        // config pointing at something huge must not fill the
                        // disk. `Download.checkSize` runs per chunk before every
                        // write and `requireSpace` checks Content-Length, so the
                        // limit bites before the bytes land. Its IOException
                        // carries a message -- handleError() only loses messages
                        // that were already empty -- so this reports
                        // "Download size limit exceeded" rather than "null".
                        // The old cap was 32 MB, which rejected legitimate
                        // jars; 128 MB leaves room without being open-ended.
                        target.parentFile?.mkdirs()
                        Download.create(address, target).maxBytes(MAX_JAR_BYTES).get()
                    }
                }
                else -> throw IllegalArgumentException("Unsupported jar address: $address")
            }
            if (!Path.exists(file)) throw IllegalStateException("jar 文件不存在或为空：$address")
            // Android rejects dex loading from a writable file
            // ("Writable dex file ... is not allowed"). TV's JarLoader.openDex
            // marks the jar read-only right before building the DexClassLoader;
            // without this we pass download but fail at openDexFileNative.
            val dexed = markReadOnly(file, address)
            val cachePath = Path.jar().absolutePath
            val dex = DexClassLoader(
                dexed.absolutePath,
                cachePath,
                cachePath,
                RuntimeModule.getSpiderClassLoader(),
            )
            // Many jars ship a com.github.catvod.spider.Init with a static init.
            try {
                val init = dex.loadClass("com.github.catvod.spider.Init")
                init.getMethod("init", Context::class.java).invoke(null, ctx)
            } catch (ignored: ClassNotFoundException) {
            } catch (e: InvocationTargetException) {
                val cause = e.cause
                if (cause is Exception) throw cause
                if (cause is Error) throw cause
                throw e
            }
            loaders[key] = dex
            return dex
        }
    }

    /** Closes and forgets one key's spider, init and per-spider home document. */
    private fun dropSpider(key: String) {
        spiders.remove(key)?.close()
        inits.remove(key)
        spiderApis.remove(key)
        // The document was fetched with this spider's cookie, so it is no
        // longer ours to serve once the spider is gone.
        homeDocs.keys.removeAll { it.startsWith("$key|") }
    }

    private fun spider(key: String, jar: String, api: String, ext: String): Spider {
        recentJar = jar
        val cached = spiders[key]
        if (cached != null) {
            if (spiderApis[key] == api) return cached
            // Same site key but a different spider class (`api`): the guest
            // has no unload verb, so drop and rebuild instead of answering
            // from the previous class for the rest of the process lifetime.
            dropSpider(key)
        }
        // Join the initialization already running for this key instead of
        // queueing a second one on the single init worker. The task is never
        // interrupted on timeout: an interrupted Download leaves a truncated
        // jar in Path.jar(), and a jar's Init.init ignores interrupts anyway.
        // Joining is what stops retries from multiplying the work.
        var entry = inits[key]
        if (entry == null) {
            val self = JarInit()
            self.future = initWorker.submit<Spider> {
                try {
                    createSpider(key, jar, api, ext)
                } catch (t: Throwable) {
                    // Identity-checked so a slower, older attempt can never
                    // drop an entry that already belongs to a newer one.
                    inits.remove(key, self)
                    throw t
                }
            }
            entry = inits.putIfAbsent(key, self) ?: self
        }
        return try {
            entry.future.get(WORKER_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (e: TimeoutException) {
            throw IllegalStateException(
                "jar 初始化超过 ${WORKER_TIMEOUT_SECONDS}s 仍未完成（首次使用要下载 jar）；" +
                    "稍后重试会接着这次初始化继续等，不会重复下载",
                e,
            )
        } catch (e: ExecutionException) {
            val cause = e.cause ?: e
            if (cause is Exception) throw cause
            if (cause is Error) throw cause
            throw e
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            throw e
        }
    }

    /** Runs only on [initWorker], so shared native helpers are unpacked once at a time. */
    private fun createSpider(key: String, jar: String, api: String, ext: String): Spider {
        // Same per-jar monitor as [loader]: mark read-only + dex + the jar's own
        // Init.init must not overlap with another thread resolving that jar,
        // while construction of a *different* jar is free to proceed.
        synchronized(lockFor(loaderKey(jar))) {
            val existing = spiders[key]
            if (existing != null) {
                if (spiderApis[key] == api) return existing
                existing.close()
                spiders.remove(key, existing)
                spiderApis.remove(key)
            }
            val ctx = context ?: error("Jar host has no Android Context")
            val className = if (api.startsWith("csp_")) api.substring(4) else api
            val dex = loader(jar)
            val spider = try {
                dex.loadClass("com.github.catvod.spider.$className")
                    .getDeclaredConstructor()
                    .newInstance() as Spider
            } catch (e: InvocationTargetException) {
                val cause = e.cause
                if (cause is Exception) throw cause
                if (cause is Error) throw cause
                throw e
            }
            spider.siteKey = key
            spider.net = Net(MemoryCookies(), key)
            spider.local = Local(key)
            spider.init(ctx, ext)
            spiderApis[key] = api
            spiders[key] = spider
            return spider
        }
    }

    /**
     * Some bundled spiders (csp_BiliGuard and friends) point `ext.json` at a
     * remote home document. The jar's own homeContent Gson-parses every filter
     * group's `init` with getAsString(), but several of those documents omit
     * `init` on every group -- the spider NPEs before returning anything, even
     * though `class` is complete. 检测 only needs `class`, so when the jar throws
     * we fetch that very URL ourselves and hand the source's own document back.
     * No data is invented: it is the exact JSON the site told us to use.
     *
     * That fetch used to run on every single refresh: the jar threw (logging a
     * full stack trace), then OkHttp downloaded the same document again -- for
     * a document that changes roughly never. It also went out bare, without the
     * spider's cookie, which is why an `ext.json` behind a site login kept
     * answering empty. So the document is now kept per (spider, url) and only
     * re-downloaded after its TTL, and the request carries what the jar would
     * have sent: the cookie from its own `spider.net`, plus the UA the source
     * declared in `ext`.
     */
    private fun homeWithFallback(key: String, spider: Spider, ext: String): String {
        val url = ExtJson.homeUrl(ext)
        val cacheKey = if (url.isEmpty()) "" else "$key|$url"
        val now = SystemClock.elapsedRealtime()
        val doc = if (cacheKey.isEmpty()) null else homeDocs[cacheKey]
        // A jar that failed this exact document a moment ago fails again. Skip
        // it inside the window so a broken spider no longer costs a thrown
        // stack trace per refresh; after the window the jar is tried first
        // again, so a jar that gets fixed is never masked by the cached copy.
        if (doc != null && HomeDocPolicy.skipsJar(doc, now)) return doc.text
        try {
            return spider.homeContent(true)
        } catch (e: Throwable) {
            // Only a failure the source's own document can paper over belongs
            // here. A VirtualMachineError (OOM, stack overflow) means this
            // process has no room to download and parse another copy of it:
            // rethrowing keeps that a crash at its origin instead of a later,
            // blurrier one inside the fetch.
            if (e is VirtualMachineError) throw e
            android.util.Log.w("LcbJarBridge", "homeContent failed, trying ext.json fallback", e)
            if (cacheKey.isEmpty()) throw e
            val entry = doc ?: HomeDoc().also { homeDocs[cacheKey] = it }
            HomeDocPolicy.onJarFailed(entry, now)
            // Fresh, or the refresh failed a moment ago: hand back the copy we
            // have rather than paying the download again.
            if (HomeDocPolicy.servesCached(entry, now)) return entry.text
            // Nothing cached and the last attempt failed moments ago: the same
            // cooldown applies, so an unreachable document cannot put a connect
            // timeout in front of every refresh.
            if (HomeDocPolicy.backsOffFetch(entry, now)) throw e
            val text = OkHttp.string(url, homeHeaders(spider, ext, url))
            val valid = try {
                JSONObject(text).has("class")
            } catch (_: Throwable) {
                false
            }
            if (!valid) {
                HomeDocPolicy.onFetchFailed(entry, SystemClock.elapsedRealtime())
                // A stale document still beats a dead page: only the refresh
                // failed, the source's categories are the ones we already have.
                if (entry.text.isNotEmpty()) return entry.text
                throw e
            }
            HomeDocPolicy.onFetched(entry, text, SystemClock.elapsedRealtime())
            if (homeDocs.size > HomeDocPolicy.LIMIT) {
                homeDocs.clear()
                homeDocs[cacheKey] = entry
            }
            return text
        }
    }

    /** The headers the jar itself would have sent for this `ext.json`. */
    private fun homeHeaders(spider: Spider, ext: String, url: String): Map<String, String> {
        val headers = HashMap<String, String>()
        val cookie = try {
            spider.net?.getCookie(url) ?: ""
        } catch (_: Throwable) {
            ""
        }
        if (cookie.isNotEmpty()) headers["Cookie"] = cookie
        val ua = ExtJson.userAgent(ext)
        if (ua.isNotEmpty()) headers["User-Agent"] = ua
        return headers
    }

    /**
     * `com.github.catvod.spider.Proxy.proxy(Map)` is the jar's localProxy.
     *
     * Every loaded jar that has one is kept, not just the last one asked for:
     * FongMi's `JarLoader.proxy` asks `recent` first and then every other jar's
     * Proxy before calling the request a failure, because a config can carry
     * several jars whose proxies each handle their own parameters. With one
     * slot, a proxy request that belongs to the other jar failed outright once
     * `recentJar` had been taken over by another site.
     */
    private fun proxyMethod(jar: String): Method? {
        val key = loaderKey(jar)
        proxyMethods[key]?.let { return it }
        return try {
            val dex = loader(jar)
            val method = dex.loadClass("com.github.catvod.spider.Proxy")
                .getMethod("proxy", Map::class.java)
            proxyMethods[key] = method
            method
        } catch (e: Throwable) {
            null
        }
    }

    private fun proxy(params: Map<String, String>, jar: String): Map<String, Any> {
        val preferred = jar.ifEmpty { recentJar }
        val preferredKey = if (preferred.isEmpty()) "" else loaderKey(preferred)
        var failure: Throwable? = null

        // One jar's answer, or null when it declined: either it has no Proxy
        // class, or its proxy threw for parameters it does not own. A jar's
        // proxy is a dispatcher, so FongMi logs the failure and tries the next
        // jar instead of failing the request. `failure` keeps the last one, so
        // when nobody answers the caller still sees why.
        fun ask(method: Method?, key: String): Array<*>? {
            if (method == null) return null
            return try {
                method.invoke(null, params) as? Array<*>
            } catch (e: Throwable) {
                val missing = RuntimeModule.MissingException.find(e)
                if (missing != null) throw missing
                android.util.Log.w("LcbJarBridge", "proxy declined by $key", e)
                failure = e
                null
            }
        }

        var result = if (preferred.isEmpty()) null else ask(proxyMethod(preferred), preferredKey)
        if (result == null) {
            for ((key, method) in proxyMethods) {
                if (key == preferredKey) continue
                result = ask(method, key)
                if (result != null) break
            }
        }
        if (result == null || result.size < 3) {
            val cause = failure
            throw if (cause == null) {
                IllegalStateException("代理没有返回有效结果")
            } else {
                IllegalStateException("代理没有返回有效结果", cause)
            }
        }
        val status = (result[0] as? Number)?.toInt() ?: 200
        val mime = result[1]?.toString() ?: "application/octet-stream"
        val body = when (val raw = result[2]) {
            null -> ByteArray(0)
            is ByteArray -> raw
            is java.io.InputStream -> raw.use { it.readBytes() }
            else -> throw IllegalStateException("代理返回了不支持的正文类型")
        }
        val out = mutableMapOf<String, Any>(
            "status" to status,
            "mime" to mime,
            "body" to Base64.encodeToString(body, Base64.NO_WRAP),
        )
        // catvod's proxies return `Map<String, List<String>>` as often as
        // `Map<String, String>` (FongMi wraps whatever it gets into JSON). Pass
        // the map through as it is: a blind cast to Map<String, String> erased
        // the list-ness and Dart re-stringified `set-cookie` as "[a, b]".
        if (result.size > 3 && result[3] is Map<*, *>) {
            out["headers"] = result[3] as Map<*, *>
        }
        return out
    }

    /**
     * Mirrors SourceHost._send: `{'id':n,'ok':bool,'result'|'error':...}`.
     * Every failure is caught and returned as JSON so a broken jar can never
     * raise a JNI exception into the Dart isolate.
     */
    @JvmStatic
    fun exec(requestJson: String): String {
        // Same call site as BieCuiLe's SiteViewModel.execute -> Task.submit:
        // catvod owns the worker pool and the CallTimeout. Its Dialog.show()
        // suspends that timeout while a source panel is open. Some jars build
        // their own AlertDialog instead (天翼/迅雷 login), which does NOT
        // suspend CallTimeout: a 30s network budget fires while the user is
        // still scanning. Actions wait as long as Dart does -- ten minutes
        // (ACTION_TIMEOUT_MILLIS, 30s under Dart's channel budget); all
        // home/category/player calls keep the original 30s budget.
        val isAction = try {
            JSONObject(requestJson).optString("method") == "action"
        } catch (e: Throwable) {
            false
        }
        val budget = if (isAction) ACTION_TIMEOUT_MILLIS else CALL_TIMEOUT_MILLIS
        // An action can block inside the jar for minutes: csp_ConfigCAT polls
        // in Config.dowork until the user finishes, and while its own panel
        // never opens it keeps polling with no end. On catvod's shared
        // fixed(5) pool one such call starves everything else -- the home
        // screen alone fetches five categories in parallel -- so actions run
        // on the large pool and every ordinary call keeps the shared one.
        // Both pools enter a CallTimeout, so a jar's own Dialog.show() still
        // suspends its budget while its panel is open.
        val future = if (isAction) {
            Task.submitLarge(Callable { execOnWorker(requestJson) }, budget)
        } else {
            Task.submit(Callable { execOnWorker(requestJson) }, budget)
        }
        return try {
            future.get()
        } catch (e: ExecutionException) {
            val cause = e.cause ?: e
            // Task.submit reports its own expiry by completing the future
            // exceptionally, so a timeout arrives wrapped in
            // ExecutionException and the bare catch below never sees it.
            if (cause is TimeoutException) timeoutReply(isAction, budget) else errorReply(cause)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            JSONObject()
                .put("ok", false)
                .put("error", "jar 宿主被中断")
                .toString()
        } catch (e: TimeoutException) {
            timeoutReply(isAction, budget)
        }
    }

    /**
     * An expired action is a completed hand-off, not a failure: the source
     * already had its chance to draw a panel and the user simply never
     * finished. Dart's channel budget sits 30s beyond this one and treats its
     * own expiry the same way, so the tap never turns into 「源没有响应」.
     */
    private fun timeoutReply(isAction: Boolean, budget: Long): String = if (isAction) {
        JSONObject().put("ok", true).put("result", JSONObject.NULL).toString()
    } else {
        JSONObject()
            .put("ok", false)
            .put("error", "jar 宿主处理超时（${budget / 1000}s）")
            .toString()
    }

    private fun errorReply(cause: Throwable): String = JSONObject()
        .put("ok", false)
        .put("error", "jar 宿主异常: ${cause.javaClass.name}: ${cause.message ?: "(no message)"}")
        .toString()

    /** Runs on a pooled worker, never on the JNI/main thread. */
    private fun execOnWorker(requestJson: String): String {
        val request = try {
            JSONObject(requestJson)
        } catch (e: Throwable) {
            return JSONObject()
                .put("ok", false)
                .put("error", "JarBridge: bad request - ${e.message}")
                .toString()
        }
        val id = request.opt("id")
        val op = request.optString("op")
        fun reply(block: () -> Any?): String = try {
            JSONObject()
                .put("id", id ?: JSONObject.NULL)
                .put("ok", true)
                .put("result", block() ?: JSONObject.NULL)
                .toString()
        } catch (e: Throwable) {
            // Download.handleError throws RuntimeException(error.getMessage(), error)
            // with a null message, and InvocationTargetException wraps guard-jar
            // failures the same way. Walking the whole cause chain is the only way
            // to surface the real IOException/NoClassDefFoundError to the user.
            val chain = ArrayList<Throwable>()
            var current: Throwable? = e
            while (current != null && chain.size < 6) {
                chain.add(current)
                current = if (current === current.cause) null else current.cause
            }
            val deepest = chain.last()
            android.util.Log.e("LcbJarBridge", "exec failed: op=$op", e)
            val detail = chain.joinToString(" <- ") { t ->
                "${t.javaClass.simpleName}: ${t.message ?: "(no message)"}"
            } + (deepest.stackTrace?.firstOrNull()?.let {
                " @ ${it.className}.${it.methodName}:${it.lineNumber}"
            } ?: "")
            JSONObject()
                .put("id", id ?: JSONObject.NULL)
                .put("ok", false)
                .put("error", detail)
                .toString()
        }

        return when (op) {
            "ping" -> reply { "jar-1.1.9" }
            // Dart reports the proxy listener it just bound. Forward it to
            // catvod's static Proxy port, which `Spider.proxyUrl` reads; without
            // this every jar proxy address came out as 127.0.0.1:-1.
            "port" -> reply {
                val port = request.optInt("port", 0)
                ProxyPort.accept(port)
                // Kept off ProxyPort itself: this class is exercised by plain
                // JVM tests, where android.util.Log is not mocked.
                android.util.Log.i(
                    "LcbProxyPort",
                    "jar accept $port -> ${com.github.catvod.Proxy.getUrl(true)}",
                )
                null
            }
            "call" -> reply {
                val key = request.optString("key")
                val jar = request.optString("jar")
                val api = request.optString("api")
                val ext = request.optString("ext", "")
                val s = spider(key, jar, api, ext)
                val args = argsOf(request)
                when (request.optString("method")) {
                    "home" -> homeWithFallback(key, s, ext)
                    "category" -> {
                        val tid = args.getOrNull(0)?.toString() ?: ""
                        val pg = args.getOrNull(1)?.toString() ?: "1"
                        @Suppress("UNCHECKED_CAST")
                        val filter = args.getOrNull(2) as? Boolean ?: true
                        @Suppress("UNCHECKED_CAST")
                        val extend = args.getOrNull(3) as? HashMap<String, String> ?: HashMap()
                        s.categoryContent(tid, pg, filter, extend)
                    }
                    "detail" -> s.detailContent(args.map { it.toString() })
                    "search" -> {
                        val q = args.getOrNull(0)?.toString() ?: ""
                        val pg = args.getOrNull(2)?.toString() ?: "1"
                        s.searchContent(q, false, pg)
                    }
                    "player" -> {
                        val flag = args.getOrNull(0)?.toString() ?: ""
                        val vid = args.getOrNull(1)?.toString() ?: ""
                        @Suppress("UNCHECKED_CAST")
                        val vip = (args.getOrNull(2) as? List<*>)?.map { it.toString() } ?: emptyList()
                        s.playerContent(flag, vid, vip)
                    }
                    "live" -> s.liveContent(args.getOrNull(0)?.toString() ?: "")
                    // A source's own action verb (catvod Spider.action): the
                    // shell hands us the raw instruction from a card's `action`
                    // field verbatim and the jar decides what it means. Used by
                    // config panels (csp_ConfigCAT / csp_MyCloudCAT / csp_MarketCAT)
                    // whose instructions are private to the jar -- the shell must
                    // not enumerate or reinterpret them.
                    "action" -> {
                        // csp_ConfigCAT builds its own AlertDialog with
                        // Init.getActivity(), which reflects ActivityThread and
                        // skips paused records. A startup permission request
                        // leaves stale/null records and briefly pauses ours;
                        // clean that view and wait for the foreground so the
                        // first action gets the same Context as the second.
                        LcbActivityRef.prepareForJarAction()
                        LcbActivityRef.awaitResumed(5000)
                        s.action(args.getOrNull(0)?.toString() ?: "")
                    }
                    "init" -> {
                        s.init(context!!, ext)
                        "{}"
                    }
                    else -> throw IllegalArgumentException("Unsupported method: ${request.optString("method")}")
                }
            }
            "proxy" -> reply {
                val raw = JSONObject(request.optString("params", "{}"))
                val params = HashMap<String, String>()
                for (name in raw.keys()) params[name] = "${raw.opt(name)}"
                proxy(params, request.optString("jar"))
            }
            "release" -> reply {
                dropSpider(request.optString("key"))
                null
            }
            "stop" -> reply {
                spiders.values.forEach { it.close() }
                spiders.clear()
                // A DexClassLoader cannot truly unload on Android; dropping the
                // references is the best we can do until the process restarts.
                proxyMethods.clear()
                loaders.clear()
                inits.clear()
                spiderApis.clear()
                homeDocs.clear()
                recentJar = ""
                null
            }
            else -> JSONObject()
                .put("id", id ?: JSONObject.NULL)
                .put("ok", false)
                .put("error", "Unknown op: ${request.optString("op")}")
                .toString()
        }
    }

}
