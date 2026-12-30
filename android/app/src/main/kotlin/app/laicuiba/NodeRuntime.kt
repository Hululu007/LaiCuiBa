package app.laicuiba

import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.ServerSocket
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.zip.ZipFile

/*
 * Android host for user-installed Node.js, ported from the original BieCuiLe
 * APK's com.langhuan.tv.NodeRuntime (verified by dexdumping classes5.dex).
 *
 * The APK bundles no Node runtime. Instead the user installs a nodejs-mobile
 * 18.20.4 libnode.so; `install(path)` verifies its SHA256, stores it under
 * filesDir/plugins/node/<abi>/libnode.so, and `nativeStart` dlopen()s it via
 * our libnodeshim.so and runs assets/cat_host.js. Every source is then driven
 * over the same token-guarded HTTP control port as the desktop CatHost
 * (`/ping`, `/load`, `/unload`, `/call`), so the Dart side needs no new
 * protocol -- only a different way to launch the host.
 *
 * Channel name and method names intentionally match the original
 * ("langhuan/node": install/state/load/unload/call/uninstall) so an original
 * install of libnode.so keeps working unchanged.
 */
object NodeRuntime {
    private const val TAG = "CatNode"
    const val CHANNEL = "langhuan/node"
    const val NODE_VERSION = "18.20.4"

    // SHA256 of nodejs-mobile 18.20.4 libnode.so, from the original APK's
    // NodeRuntime.<clinit>. Restricting to these exact bytes is what keeps an
    // arbitrary user-supplied .so from being dlopen()ed in-process.
    private val LIB_HASHES = mapOf(
        "arm64-v8a" to "7c907316beb6e78e34495926c9ac1befe079369b14650d508ea812929258250c",
        "armeabi-v7a" to "d60451f64718354b1a3d4857d20fbe56cc3a3dbe2c319c2911342aea2bbef92d",
    )

    private val worker = Executors.newCachedThreadPool()
    private var controlPort = 0
    private var token: String = ""
    @Volatile private var messagePort = 0
    @Volatile private var messageToken = ""
    private var started = false
    private var exited: String? = null

    @JvmStatic
    private external fun nativeStart(libPath: String, argv: Array<String>): Int

    fun attach(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            worker.execute {
                try {
                    result.success(dispatch(context, call))
                } catch (e: Throwable) {
                    result.error("NODE", e.message ?: "Node error", null)
                }
            }
        }
    }

    private fun dispatch(context: Context, call: MethodCall): Any? = when (call.method) {
        "install" -> {
            install(context, call.argument<String>("path") ?: "")
            state(context)
        }
        "state" -> state(context)
        "setMessageBridge" -> {
            // Called before the first `load` (and therefore before Node boots),
            // so cat_host.js forwards messageToDart events to Flutter's bridge.
            // Reject an empty/blank token: accepting it as a shared password
            // would let any local process forge messages.
            val port = call.argument<Int>("port") ?: 0
            val token = call.argument<String>("token")?.trim() ?: ""
            if (port > 0 && token.isNotEmpty()) {
                messagePort = port
                messageToken = token
            } else {
                messagePort = 0
                messageToken = ""
            }
            true
        }
        "load" -> {
            ensureStarted(context)
            val body = JSONObject().apply {
                put("id", call.argument<String>("id") ?: "")
                put("dir", call.argument<String>("dir") ?: "")
            }
            request("/load", body.toString()).getInt("port")
        }
        "unload" -> {
            val body = JSONObject().apply {
                put("id", call.argument<String>("id") ?: "")
            }
            request("/unload", body.toString())
            true
        }
        "call" -> {
            // The original exposes `call` for jsrule-style scripts. Our
            // cat_host.js only serves /ping /load /unload, and catvod sources
            // are queried through their own HTTP port (SpiderClient), so there
            // is no /call to forward to. Say so instead of faking a result.
            throw UnsupportedOperationException("call 在本版未接入")
        }
        "uninstall" -> {
            dir(context).deleteRecursively()
            state(context)
        }
        else -> throw IllegalArgumentException("unknown method: ${call.method}")
    }

    /**
     * The ABI the process actually runs, not merely its bitness. MuMu reports
     * arm64-v8a in its ABI list but launches an x86_64 process; the old
     * Process.is64Bit() mapped that to arm64-v8a, so the one-click install put
     * an ARM libnode.so in files/plugins/node/arm64-v8a, state reported
     * 已安装, and the first probe died at System.loadLibrary("c++_shared")
     * with "dlopen failed: library ... not found" — relevant only because an
     * x86_64 process cannot load ARM libraries at all. Only the primary ABI
     * can decide which runtime is supported here.
     */
    private fun abi(): String = Build.SUPPORTED_ABIS.firstOrNull() ?: Build.CPU_ABI

    /** filesDir/plugins/node/<abi>/libnode.so -- same layout as the original. */
    private fun dir(context: Context): File =
        File(context.filesDir, "plugins/node/${abi()}")

    private fun library(context: Context): File = File(dir(context), "libnode.so")

    private fun installed(context: Context): Boolean = library(context).isFile

    private fun digest(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /**
     * Accepts either a raw libnode.so or a nodejs-mobile release zip. The zip
     * path is what the original's "install" expects: it extracts the entry
     * ending `<abi>/libnode.so`, verifies the hash, then moves it in place.
     */
    private fun install(context: Context, path: String) {
        val expected = LIB_HASHES[abi()]
            ?: throw IOException("这台设备的架构（${abi()}）没有对应的 Node.js")
        val source = File(path)
        if (!source.isFile) throw IOException("找不到 Node.js 安装包：$path")

        val staged = File(context.cacheDir, "node_install.so").also { it.delete() }
        if (source.name.endsWith(".zip", ignoreCase = true)) {
            ZipFile(source).use { zip ->
                val entry = zip.entries().asSequence()
                    .firstOrNull { !it.isDirectory && it.name.endsWith("${abi()}/libnode.so") }
                    ?: throw IOException("压缩包里没有 ${abi()} 的 libnode.so")
                zip.getInputStream(entry).use { input ->
                    staged.outputStream().use { output -> input.copyTo(output) }
                }
            }
        } else {
            source.copyTo(staged, overwrite = true)
        }

        if (digest(staged) != expected) {
            staged.delete()
            throw IOException(
                "校验不通过：不是 nodejs-mobile $NODE_VERSION 的 libnode.so，或架构不对（设备是 ${abi()}）"
            )
        }
        val target = library(context)
        target.parentFile?.mkdirs()
        target.delete()
        if (!staged.renameTo(target)) {
            staged.copyTo(target, overwrite = true)
            staged.delete()
        }
        exited = null
    }

    private fun state(context: Context): Map<String, Any?> = mapOf(
        "installed" to installed(context),
        "abi" to abi(),
        "supported" to LIB_HASHES.containsKey(abi()),
        "version" to NODE_VERSION,
        "size" to if (installed(context)) library(context).length() else 0L,
        "running" to (started && exited == null),
        "error" to exited,
    )

    /**
     * 给 Node.js 项目管理器用的运行时快照：是否已安装、当前 ABI 是否有对应
     * 版本，以及安装好的 libnode.so 路径。项目以独立进程启动，不共享上面
     * 的 in-process cat host。
     */
    internal data class ProjectRuntimeInfo(
        val installed: Boolean,
        val supported: Boolean,
        val abi: String,
        val version: String,
        val library: File?,
    )

    internal fun projectRuntimeInfo(context: Context): ProjectRuntimeInfo {
        val currentAbi = abi()
        val lib = library(context)
        val isInstalled = lib.isFile
        return ProjectRuntimeInfo(
            installed = isInstalled,
            supported = LIB_HASHES.containsKey(currentAbi),
            abi = currentAbi,
            version = NODE_VERSION,
            library = if (isInstalled) lib else null,
        )
    }

    @Synchronized
    private fun ensureStarted(context: Context) {
        if (started && exited == null) return
        // Fail with the actionable unsupported-ABI reason before trying to
        // load a runtime that can never work in this process. Otherwise a
        // stale ARM libnode.so installed on an x86_64 emulator produces a
        // bare libc++_shared dlopen error on every source check.
        val currentAbi = abi()
        if (!LIB_HASHES.containsKey(currentAbi)) {
            throw IOException("这台设备的架构（$currentAbi）没有对应的 Node.js")
        }
        if (!installed(context)) throw IOException("还没有安装 Node.js 运行环境")
        exited?.let { throw IOException("Node.js 已经退出（$it），请重启应用") }

        // assets/cat_host.js is copied out so Node can require() it by path.
        val hostScript = File(context.filesDir, "cat_host.js")
        context.assets.open("cat_host.js").use { input ->
            hostScript.outputStream().use { output -> input.copyTo(output) }
        }
        val tmp = File(context.cacheDir, "node_tmp").also { it.mkdirs() }
        controlPort = ServerSocket(0).use { it.localPort }
        token = messageToken.ifEmpty { UUID.randomUUID().toString() }

        System.loadLibrary("c++_shared")
        System.loadLibrary("nodeshim")
        started = true

        val lib = library(context).absolutePath
        val argv = arrayOf(
            "node",                 // argv[0]
            hostScript.absolutePath,
            "$controlPort",
            token,
            tmp.absolutePath,
            // Do NOT pass the stdin watch flag: cat_host.js exits the whole
            // process on stdin 'end'/'error' (desktop-only lifecycle). An
            // Android app has no persistent stdin, so that would kill the app
            // right after Node starts, before /ping can ever answer.
            "none",
            "$messagePort",
        )
        val rc = nativeStart(lib, argv)
        if (rc < 0) throw IOException("node failed to start ($rc)")

        val deadline = System.currentTimeMillis() + 15_000
        while (System.currentTimeMillis() < deadline) {
            try {
                request("/ping", "{}")
                return
            } catch (_: IOException) {
                Thread.sleep(150)
            }
        }
        throw IOException("Node.js 启动超时")
    }

    /** Token-guarded POST to the in-process host, identical to desktop CatHost. */
    private fun request(path: String, body: String): JSONObject {
        val conn = URL("http://127.0.0.1:$controlPort$path").openConnection() as HttpURLConnection
        conn.requestMethod = "POST"
        conn.connectTimeout = 5_000
        conn.readTimeout = 10_000
        conn.setRequestProperty("content-type", "application/json")
        conn.setRequestProperty("x-token", token)
        conn.doOutput = true
        try {
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            if (conn.responseCode != HttpURLConnection.HTTP_OK) {
                throw IOException("Node host HTTP ${conn.responseCode}")
            }
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
            return if (text.isEmpty()) JSONObject() else JSONObject(text)
        } finally {
            conn.disconnect()
        }
    }
}
