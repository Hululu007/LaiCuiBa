package app.laicuiba.jar

import android.content.Context
import android.net.Uri
import android.util.Base64
import com.fongmi.quickjs.host.Host
import com.github.catvod.crawler.Spider
import com.github.catvod.net.Download
import com.github.catvod.net.Net
import com.github.catvod.net.OkHttp
import com.github.catvod.utils.Crypto
import com.github.catvod.utils.Local
import com.github.catvod.utils.Path
import com.github.catvod.utils.RuntimeModule
import dalvik.system.DexClassLoader
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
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
    private val proxyMethods = ConcurrentHashMap<String, Method>()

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

    /**
     * JNI calls from Dart land on Flutter's UI thread, which on Android is the
     * main thread. Downloading a jar (or any spider network call) there trips
     * StrictMode's NetworkOnMainThreadException -- TV avoids this by calling
     * JarLoader from a background thread.
     *
     * Work runs on a small pool of single-thread executors (the original's
     * Task.executor is fixed(5)). A request is routed by its spider key: the
     * same key always lands on the same executor, so calls into one catvod
     * spider stay serial -- those spiders are not thread-safe -- while different
     * sites/categories can run in parallel. This is what makes a home page with
     * several categories fast instead of queueing them all behind one thread.
     */
    private val workers = Array(WORKER_POOL_SIZE) { idx ->
        Executors.newSingleThreadExecutor { r ->
            Thread(r, "LcbJarBridge-$idx").apply { isDaemon = true }
        }
    }
    // Proxy calls carry no jar and read the global recentJar, so they run on
    // their own single thread: serial among themselves and off the spider pool.
    private val proxyWorker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "LcbJarBridge-proxy").apply { isDaemon = true }
    }
    // Several bundled jars unpack one shared native helper into
    // files/pvideo-x86_64 during spider construction and run it from their own
    // thread. Building spiders in parallel makes that helper be written and
    // executed at the same instant (ETXTBSY, "Text file busy"). Serialize only
    // construction/init; home/category/player calls still fan out across the
    // worker pool so a page with many sites stays fast.
    private val initWorker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "LcbJarBridge-init").apply { isDaemon = true }
    }
    private const val WORKER_POOL_SIZE = 5
    private const val WORKER_TIMEOUT_SECONDS = 22L

    /** Stable route for a spider key; equal keys always pick the same worker. */
    private fun executorFor(route: String, proxy: Boolean = false) =
        if (proxy) proxyWorker
        else workers[(route.hashCode() and Int.MAX_VALUE) % WORKER_POOL_SIZE]

    /** Called once from LcbApplication, where an Android Context exists. */
    @JvmStatic
    fun init(app: Context) {
        context = app.applicationContext
        com.github.catvod.Runtime.set(app.applicationContext)
        com.github.catvod.Runtime.setActivity { null }
        com.github.catvod.Runtime.setToast { }
    }

    private fun argsOf(request: JSONObject): Array<out Any?> {
        val raw = request.optString("args", "[]")
        val array = JSONArray(raw)
        return Array(array.length()) { idx -> array.opt(idx) }
    }

    /** md5(jar) is the loader cache key, matching Path.jar(name)'s file name. */
    private fun loaderKey(jar: String): String = Crypto.md5(jar)

    /**
     * Resolve a jar address to a local file and dex it. Formats mirror
     * FongMi's JarLoader.loadJar: `url;md5;checksum`, a plain http(s) url, a
     * `file://` path, or a bare absolute path. The bare form matters for local
     * zip packages: import freezes `./custom_spider_cat.jar` into an absolute
     * path under the app data dir, and JarBridge receives it verbatim. A cached
     * file whose md5 matches is reused; otherwise the jar is downloaded to
     * `Path.jar()` exactly as TV's JarLoader does, and the DexClassLoader's
     * parent is the catvod spider classloader so
     * `com.github.catvod.crawler.Spider` is the *same* class on both sides.
     */
    private fun loader(jar: String): DexClassLoader {
        val key = loaderKey(jar)
        loaders[key]?.let { return it }
        synchronized(this) {
            loaders[key]?.let { return it }
            val ctx = context ?: error("Jar host has no Android Context")
            val parts = jar.split(";md5;")
            var address = parts[0].trim()
            var expected = if (parts.size > 1) parts[1].trim() else ""
            if (expected.startsWith("http")) expected = OkHttp.string(expected).trim()

            val file = when {
                // Path.local strips "file:/" but never URL-decodes. Older builds
                // froze the jar with Uri.file(), percent-encoding Chinese dirs
                // (%E5%B0%8F...), so decode those stored URIs before resolving;
                // literal Chinese paths (from the current import) decode to
                // themselves. Uri.decode leaves '+' and other literals intact.
                address.startsWith("file") -> Path.local(Uri.decode(address))
                // A bare absolute path (zip imported by an even older build)
                // is already literal -- no URI decoding needed.
                address.startsWith("/") -> Path.local(address)
                address.startsWith("http://") || address.startsWith("https://") -> {
                    val target = Path.jar(address)
                    if (expected.isNotEmpty() && Path.exists(target) && Crypto.equals(target, expected)) {
                        target
                    } else {
                        // Same call as TV's JarLoader.loadJar. Do not add
                        // maxBytes(): Download.handleError wraps IOException in
                        // RuntimeException(null, cause) and hides the reason.
                        Download.create(address, target).get()
                    }
                }
                else -> throw IllegalArgumentException("Unsupported jar address: $address")
            }
            if (!Path.exists(file)) throw IllegalStateException("jar 文件不存在或为空：$address")
            // Android rejects dex loading from a writable file
            // ("Writable dex file ... is not allowed"). TV's JarLoader.openDex
            // marks the jar read-only right before building the DexClassLoader;
            // without this we pass download but fail at openDexFileNative.
            if (!file.setReadOnly()) throw IllegalStateException("Cannot mark JAR read-only: ${file.absolutePath}")
            val cachePath = Path.jar().absolutePath
            val dex = DexClassLoader(
                file.absolutePath,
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

    private fun spider(key: String, jar: String, api: String, ext: String): Spider {
        recentJar = jar
        spiders[key]?.let { return it }
        val future = initWorker.submit<Spider> { createSpider(key, jar, api, ext) }
        return try {
            future.get(WORKER_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (e: TimeoutException) {
            throw IllegalStateException("jar 初始化超时（${WORKER_TIMEOUT_SECONDS}s）", e)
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
        synchronized(this) {
            spiders[key]?.let { return it }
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
     */
    private fun homeWithFallback(spider: Spider, ext: String): String {
        try {
            return spider.homeContent(true)
        } catch (e: Throwable) {
            android.util.Log.w("LcbJarBridge", "homeContent failed, trying ext.json fallback", e)
            // ext reaches JNI as Dart Map.toString() ("{json: https://...}"),
            // not strict JSON, so parse both shapes with a small regex.
            val url = Regex("""json["']?\s*[:=]\s*(https?://[^\s,}\]"']+)""")
                .find(ext)?.groupValues?.getOrNull(1) ?: ""
            if (url.isEmpty()) throw e
            val text = OkHttp.string(url)
            val doc = try {
                JSONObject(text)
            } catch (_: Throwable) {
                throw e
            }
            if (!doc.has("class")) throw e
            return text
        }
    }

    /** `com.github.catvod.spider.Proxy.proxy(Map)` is the jar's localProxy. */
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

    @Suppress("UNCHECKED_CAST")
    private fun proxy(params: Map<String, String>, jar: String): Map<String, Any> {
        val target = jar.ifEmpty { recentJar }
        val method = if (target.isEmpty()) null else proxyMethod(target)
        val result = if (method == null) {
            null
        } else {
            try {
                method.invoke(null, params) as? Array<*>
            } catch (e: InvocationTargetException) {
                val cause = e.cause
                if (cause is Exception) throw cause
                throw e
            }
        }
        if (result == null || result.size < 3) throw IllegalStateException("代理没有返回有效结果")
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
        if (result.size > 3 && result[3] is Map<*, *>) {
            out["headers"] = result[3] as Map<String, String>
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
        // Route by spider key so one spider is never entered concurrently, but
        // distinct spiders/categories run in parallel. proxy is keyed by jar;
        // plumbing ops share a fixed worker.
        var isProxy = false
        val route = try {
            val request = JSONObject(requestJson)
            when (val op = request.optString("op")) {
                "call", "release" -> request.optString("key")
                "proxy" -> {
                    isProxy = true
                    ""
                }
                else -> ""
            }
        } catch (e: Throwable) {
            ""
        }
        val future = executorFor(route, isProxy)
            .submit<String> { execOnWorker(requestJson) }
        return try {
            future.get(WORKER_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (e: TimeoutException) {
            JSONObject()
                .put("ok", false)
                .put("error", "jar 宿主处理超时（${WORKER_TIMEOUT_SECONDS}s）")
                .toString()
        } catch (e: ExecutionException) {
            val cause = e.cause ?: e
            JSONObject()
                .put("ok", false)
                .put("error", "jar 宿主异常: ${cause.javaClass.name}: ${cause.message ?: "(no message)"}")
                .toString()
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            JSONObject()
                .put("ok", false)
                .put("error", "jar 宿主被中断")
                .toString()
        }
    }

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
            "port" -> reply { null }
            "call" -> reply {
                val key = request.optString("key")
                val jar = request.optString("jar")
                val api = request.optString("api")
                val ext = request.optString("ext", "")
                val s = spider(key, jar, api, ext)
                val args = argsOf(request)
                when (request.optString("method")) {
                    "home" -> homeWithFallback(s, ext)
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
                spiders.remove(request.optString("key"))?.close()
                null
            }
            "stop" -> reply {
                spiders.values.forEach { it.close() }
                spiders.clear()
                // A DexClassLoader cannot truly unload on Android; dropping the
                // references is the best we can do until the process restarts.
                proxyMethods.clear()
                loaders.clear()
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
