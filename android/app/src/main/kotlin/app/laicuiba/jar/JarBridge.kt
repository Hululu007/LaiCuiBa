package app.laicuiba.jar

import android.content.Context
import android.net.Uri
import android.util.Base64
import app.laicuiba.LcbActivityRef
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
        synchronized(lockFor(key)) {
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
                val key = request.optString("key")
                spiders.remove(key)?.close()
                // Drop the init entry too: it may already hold a completed
                // future, and joining it on the next call would hand back the
                // spider we just closed.
                inits.remove(key)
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
