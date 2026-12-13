package app.laicuiba.quickjs

import android.content.Context
import app.laicuiba.LcbActivityRef
import app.laicuiba.ProxyPort
import app.laicuiba.dialog.SpiderDialog
import com.fongmi.quickjs.crawler.Spider
import com.github.catvod.Runtime
import com.github.catvod.utils.Task
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeoutException

/**
 * In-process QuickJS host for single-file TVBox `.js` sources.
 *
 * Mirrors `PyBridge`: one JSON request in, one JSON reply out, driven from Dart
 * through `dart_lang.jni`. The wire protocol is the same one [SourceHost] uses
 * on desktop stdin/stdout, so the Dart side only swaps the transport and keeps
 * every caller (home/category/detail/search/player/proxy) unchanged.
 *
 * The GPLv3 runtime itself lives in the :quickjs and :catvod modules. This
 * bridge only wires it to the app's Context and exposes the shared protocol.
 */
object QuickJsBridge {
    private var context: Context? = null
    private val spiders = ConcurrentHashMap<String, Spider>()

    // JNI calls arrive on Flutter's UI thread; script spiders make network
    // calls, so work is dispatched through catvod's Task.submit exactly like
    // BieCuiLe's SiteViewModel: global fixed(5) pool + CallTimeout entered on
    // the worker. Dialog.show() suspends that timeout while a panel is open,
    // so a login/QR panel never trips the 30s network budget. This replaces
    // the old per-key serial workers + cached action pool that starved later
    // actions on a site whose panel was still open.
    // Matches BieCuiLe Constant.TIMEOUT_VOD (30s).
    private const val CALL_TIMEOUT_MILLIS = 30_000L
    // Panels that build their own AlertDialog cannot suspend catvod's timeout,
    // so the budget must cover the whole user wait; ten minutes still bounds a
    // script that never manages to open one.
    private const val ACTION_TIMEOUT_MILLIS = 10 * 60 * 1000L

    /** Called once from LcbApplication, where an Android Context exists. */
    @JvmStatic
    fun init(app: Context) {
        context = app.applicationContext
        Runtime.set(app.applicationContext)
        Runtime.setActivity { LcbActivityRef.get() }
        Runtime.setToast { text ->
            val activity = LcbActivityRef.get()
            activity?.runOnUiThread {
                android.widget.Toast.makeText(activity, text, android.widget.Toast.LENGTH_SHORT).show()
            }
        }
        Runtime.setDialog { options, callback ->
            SpiderDialog.show(options, callback)
        }
    }

    private fun spider(key: String, path: String, ext: String): Spider {
        // `initialized` used to be an AtomicBoolean flipped here with
        // compareAndSet(false, true), which only succeeds once: the second call
        // for any key threw "QuickJS runtime not prepared" and every request
        // after the first was swallowed into ok:false. The real precondition is
        // the Context handed over by init().
        check(context != null) { "QuickJS runtime not prepared" }
        return spiders.computeIfAbsent(key) {
            val ctx = context ?: error("QuickJS host has no Android Context")
            Spider(path, null).also { it.siteKey = key; it.init(ctx, ext) }
        }
    }

    private fun argsOf(request: JSONObject): Array<out Any?> {
        val raw = request.optString("args", "[]")
        val array = JSONArray(raw)
        return Array(array.length()) { idx -> array.opt(idx) }
    }

    /**
     * Mirrors SourceHost._send: {'id':n,'ok':bool,'result'|'error':...}.
     * Every failure is caught and returned as JSON so a broken source can
     * never raise a JNI exception into the Dart isolate.
     */
    @JvmStatic
    fun exec(requestJson: String): String {
        // Same call site as BieCuiLe's SiteViewModel.execute -> Task.submit.
        // Jars/scripts with their own native dialog cannot suspend catvod's
        // CallTimeout, so give action panels the same 30-minute budget as the
        // Dart side; ordinary spider calls keep the 30s network budget.
        val isAction = try {
            JSONObject(requestJson).optString("method") == "action"
        } catch (e: Throwable) {
            false
        }
        val budget = if (isAction) ACTION_TIMEOUT_MILLIS else CALL_TIMEOUT_MILLIS
        // Same split as JarBridge: an action can block inside the script for
        // minutes, and catvod's shared fixed(5) pool is what home/category/
        // detail/player run on. Actions take the large pool so one waiting
        // panel cannot starve the catalogue.
        val future = if (isAction) {
            Task.submitLarge(Callable { execOnWorker(requestJson) }, budget)
        } else {
            Task.submit(Callable { execOnWorker(requestJson) }, budget)
        }
        return try {
            future.get()
        } catch (e: ExecutionException) {
            val cause = e.cause ?: e
            // Task.submit expires its future with an exception, so the timeout
            // arrives wrapped here and the bare catch below never sees it.
            if (cause is TimeoutException) timeoutReply(isAction, budget) else errorReply(cause)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            JSONObject()
                .put("ok", false)
                .put("error", "QuickJS 宿主被中断")
                .toString()
        } catch (e: TimeoutException) {
            timeoutReply(isAction, budget)
        }
    }

    /** An expired action counts as delivered, exactly as the jar host and Dart treat it. */
    private fun timeoutReply(isAction: Boolean, budget: Long): String = if (isAction) {
        JSONObject().put("ok", true).put("result", JSONObject.NULL).toString()
    } else {
        JSONObject()
            .put("ok", false)
            .put("error", "QuickJS 宿主处理超时（${budget / 1000}s）")
            .toString()
    }

    private fun errorReply(cause: Throwable): String = JSONObject()
        .put("ok", false)
        .put("error", "QuickJS 宿主异常: ${cause.javaClass.name}: ${cause.message ?: "(no message)"}")
        .toString()

    /** Runs on a pooled worker, never on the JNI/main thread. */
    private fun execOnWorker(requestJson: String): String {
        val request = try {
            JSONObject(requestJson)
        } catch (e: Throwable) {
            return JSONObject()
                .put("ok", false)
                .put("error", "QuickJsBridge: bad request - ${e.message}")
                .toString()
        }
        val id = request.opt("id")
        fun reply(block: () -> Any?): String = try {
            JSONObject()
                .put("id", id ?: JSONObject.NULL)
                .put("ok", true)
                .put("result", block() ?: JSONObject.NULL)
                .toString()
        } catch (e: Throwable) {
            JSONObject()
                .put("id", id ?: JSONObject.NULL)
                .put("ok", false)
                .put("error", e.message ?: "unknown error")
                .toString()
        }

        return when (request.optString("op")) {
            "ping" -> reply { "quickjs-1.1.9" }
            // Same handshake as JarBridge: the static port behind
            // `Global.proxyUrl` (`do=js`) is only useful once Dart's listener
            // port lands here.
            "port" -> reply {
                val port = request.optInt("port", 0)
                ProxyPort.accept(port)
                // Kept off ProxyPort itself: this class is exercised by plain
                // JVM tests, where android.util.Log is not mocked.
                android.util.Log.i(
                    "LcbProxyPort",
                    "js accept $port -> ${com.github.catvod.Proxy.getUrl(true)}",
                )
                null
            }
            "call" -> reply {
                val key = request.optString("key")
                val path = request.optString("path")
                val ext = request.optString("ext", "")
                val s = spider(key, path, ext)
                val args = argsOf(request)
                when (request.optString("method")) {
                    "home" -> s.homeContent(true)
                    "category" -> {
                        val tid = args.getOrNull(0)?.toString() ?: ""
                        val pg = args.getOrNull(1)?.toString() ?: "1"
                        s.categoryContent(tid, pg, true, HashMap())
                    }
                    "detail" -> {
                        val ids = args.map { it.toString() }
                        s.detailContent(ids)
                    }
                    "search" -> {
                        val q = args.getOrNull(0)?.toString() ?: ""
                        val pg = args.getOrNull(2)?.toString() ?: "1"
                        s.searchContent(q, false, pg)
                    }
                    "player" -> {
                        val flag = args.getOrNull(0)?.toString() ?: ""
                        val vid = args.getOrNull(1)?.toString() ?: ""
                        s.playerContent(flag, vid, emptyList())
                    }
                    "live" -> s.liveContent(args.getOrNull(0)?.toString() ?: "")
                    // Verbatim catvod action verb: the shell hands the card's
                    // `action` string to the source, which owns its meaning.
                    "action" -> {
                        // Same guard as JarBridge: config-panel scripts can
                        // build native dialogs while a permission page pauses
                        // the host Activity; clean stale records and wait.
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
            "release" -> reply {
                spiders.remove(request.optString("key"))?.close()
                null
            }
            "stop" -> reply {
                spiders.values.forEach { it.close() }
                spiders.clear()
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
