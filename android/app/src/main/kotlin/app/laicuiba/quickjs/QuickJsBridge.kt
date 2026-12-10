package app.laicuiba.quickjs

import android.content.Context
import com.fongmi.quickjs.crawler.Spider
import com.github.catvod.Runtime
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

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
    private val initialized = java.util.concurrent.atomic.AtomicBoolean(false)

    /** Called once from LcbApplication, where an Android Context exists. */
    @JvmStatic
    fun init(app: Context) {
        context = app.applicationContext
        Runtime.set(app.applicationContext)
        Runtime.setActivity { null }
        Runtime.setToast { }
    }

    private fun spider(key: String, path: String, ext: String): Spider {
        check(initialized.compareAndSet(false, true)) { "QuickJS runtime not prepared" }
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
            "port" -> reply { null }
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
