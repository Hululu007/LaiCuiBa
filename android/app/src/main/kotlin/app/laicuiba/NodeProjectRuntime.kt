package app.laicuiba

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.system.Os
import android.system.OsConstants
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Android host for user-imported Node.js projects (IPTV panels, local M3U
 * exporters, ...). Each project runs in its own process: `libnode_runner.so`
 * (a small executable packaged as a native lib) dlopen()s the libnode.so the
 * user installed for the cat-source runtime and calls node::Start on the
 * project entry script.
 *
 * Dart (NodeProjectManager + AndroidNodeProjectBackend) owns the project list
 * and UI; this object only spawns/kills processes and streams stdout, stderr,
 * exit codes and the port marker back over a MethodChannel/EventChannel.
 */
object NodeProjectRuntime {
    private const val TAG = "LcbNodeProject"
    private const val CHANNEL = "app.laicuiba/node_projects"
    private const val EVENTS = "app.laicuiba/node_projects/events"
    private const val RUNNER_NAME = "libnode_runner.so"
    private const val ERROR_CODE = "NODE_PROJECT"
    private const val STOP_GRACE_MS = 1_200L

    /**
     * ProcessBuilder.start() forks from the calling thread, and the runner's
     * PR_SET_PDEATHSIG(SIGKILL) fires when that parent thread exits — not only
     * when the app process dies. A cached pool retires idle threads after 60s,
     * which SIGKILLed every project exactly one minute after launch. Keep one
     * dedicated spawner thread alive for the app's lifetime; stdout readers,
     * waitFor and stop grace timers use [io] so they never starve it.
     */
    private val spawner = Executors.newSingleThreadExecutor { r ->
        Thread(r, "LcbNodeProjectSpawner")
    }
    private val io = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private val processes = ConcurrentHashMap<String, Running>()
    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private class Running(val process: Process, val pid: Int)

    /** 当前运行中的项目数，供前台服务更新通知。 */
    fun runningCount(): Int = processes.size

    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        EventChannel(messenger, EVENTS).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> respond(result) { state(app) }
                "start" -> respond(result) { start(app, call) }
                "stop" -> respond(result) {
                    val id = call.argument<String>("id")?.trim().orEmpty()
                    if (id.isEmpty()) throw IOException("缺少项目 ID")
                    stop(id)
                }
                "stopAll" -> respond(result) {
                    stopAll()
                    true
                }
                else -> result.error("UNKNOWN", "未知方法：${call.method}", null)
            }
        }
    }

    private fun respond(result: MethodChannel.Result, block: () -> Any?) {
        spawner.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (t: Throwable) {
                val message = t.message?.takeIf { it.isNotBlank() } ?: "Node.js 项目操作失败"
                mainHandler.post { result.error(ERROR_CODE, message, null) }
            }
        }
    }

    private fun emit(event: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(event) }
    }

    private fun state(context: Context): Map<String, Any?> {
        val info = NodeRuntime.projectRuntimeInfo(context)
        return mapOf(
            "installed" to info.installed,
            "supported" to info.supported,
            "abi" to info.abi,
            "version" to info.version,
            "running" to processes.size,
        )
    }

    private fun runnerFile(context: Context): File? {
        val file = File(context.applicationInfo.nativeLibraryDir, RUNNER_NAME)
        if (!file.isFile) return null
        if (!file.canExecute()) {
            try {
                file.setExecutable(true, false)
            } catch (_: Throwable) {
                // 下面按 canExecute 再判断一次。
            }
        }
        return if (file.canExecute()) file else null
    }

    private fun start(context: Context, call: MethodCall): Map<String, Any?> {
        val id = call.argument<String>("id")?.trim().orEmpty()
        if (id.isEmpty() || !id.matches(Regex("[A-Za-z0-9_.-]{1,100}"))) {
            throw IOException("无效的项目 ID")
        }
        val rawDirectory = call.argument<String>("directory")?.trim().orEmpty()
        if (rawDirectory.isEmpty()) throw IOException("项目目录不存在")
        val directory = File(rawDirectory).canonicalFile
        if (!directory.isDirectory) throw IOException("项目目录不存在")

        val rawEntry = call.argument<String>("entry")?.trim().orEmpty()
        if (rawEntry.isEmpty()) throw IOException("入口脚本不存在")
        val entry = File(if (File(rawEntry).isAbsolute) rawEntry else File(directory, rawEntry).path).canonicalFile
        if (entry.path != directory.path && !entry.path.startsWith(directory.path + File.separator)) {
            throw IOException("入口脚本不在项目目录内")
        }
        if (!entry.isFile) throw IOException("入口脚本不存在：$rawEntry")

        val rawMonitor = call.argument<String>("monitor")?.trim().orEmpty()
        if (rawMonitor.isEmpty()) throw IOException("端口检测脚本不存在")
        val monitor = File(rawMonitor).canonicalFile
        if (!monitor.isFile) throw IOException("端口检测脚本不存在")

        val rawArgs = call.argument<List<*>>("args") ?: emptyList<Any>()
        val args = rawArgs.map { it.toString() }
        if (args.any { '\u0000' in it }) throw IOException("启动参数包含无效字符")

        val info = NodeRuntime.projectRuntimeInfo(context)
        if (!info.supported) {
            throw IOException("这台设备的架构（${info.abi}）没有对应的 Node.js")
        }
        val libnode = info.library
        if (!info.installed || libnode == null) {
            throw IOException("还没有安装 Node.js 运行环境，可到设置里下载安装")
        }
        val runner = runnerFile(context)
            ?: throw IOException("当前安装包缺少 Node.js 项目执行器（$RUNNER_NAME）")

        val command = mutableListOf(
            runner.absolutePath,
            entry.absolutePath,
        )
        command.addAll(args)

        val builder = ProcessBuilder(command)
        builder.directory(directory)
        builder.redirectErrorStream(false)
        val env = builder.environment()
        // Via NODE_OPTIONS rather than argv so child_process.spawn() inherits
        // the port monitor too: supervisor panels and service processes can
        // each report their listening port and the host picks the one serving
        // the declared output path.
        env["NODE_OPTIONS"] = "--require ${monitor.absolutePath}"
        env["LCB_NODE_LIBRARY"] = libnode.absolutePath
        env["LCB_NATIVE_LIB_DIR"] = context.applicationInfo.nativeLibraryDir
        env["LCB_OWNER_PID"] = android.os.Process.myPid().toString()
        val pidFile = File(File(context.cacheDir, "node_projects_tmp/pids"), "$id-${System.nanoTime()}.pid")
        pidFile.parentFile?.mkdirs()
        pidFile.delete()
        env["LCB_PID_FILE"] = pidFile.absolutePath
        env["LD_LIBRARY_PATH"] = listOfNotNull(
            libnode.parentFile?.absolutePath,
            context.applicationInfo.nativeLibraryDir,
            env["LD_LIBRARY_PATH"]?.takeIf { it.isNotBlank() },
        ).joinToString(":")
        env["HOME"] = context.filesDir.absolutePath
        val tmp = File(context.cacheDir, "node_projects_tmp").apply { mkdirs() }
        env["TMPDIR"] = tmp.absolutePath

        val running: Running
        synchronized(lock) {
            if (processes.containsKey(id)) throw IOException("项目已经在运行")
            val process = try {
                builder.start()
            } catch (error: IOException) {
                throw IOException("无法启动 Node.js 项目：${error.message}")
            }
            val pid = readPid(pidFile, process)
            pidFile.delete()
            if (pid <= 1) {
                try {
                    process.destroyForcibly()
                } catch (_: Throwable) {
                    // 进程可能已退出。
                }
                throw IOException("无法获取 Node.js 项目进程号")
            }
            running = Running(process, pid)
            processes[id] = running
        }
        Log.i(TAG, "started project $id pid=${running.pid}")
        NodeProjectService.sync(context, processes.size)

        val readers = CountDownLatch(2)
        pump(id, running.process.inputStream, "stdout", readers)
        pump(id, running.process.errorStream, "stderr", readers)
        io.execute {
            val code = try {
                running.process.waitFor()
            } catch (_: Throwable) {
                -1
            }
            // 等输出读完再上报退出，避免最后几行日志/端口标记排在 exit 之后。
            try {
                readers.await(1_500, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                // 继续上报退出。
            }
            processes.remove(id, running)
            emit(mapOf("id" to id, "type" to "exit", "code" to code))
            NodeProjectService.sync(context, processes.size)
        }
        return mapOf("pid" to running.pid)
    }

    /** runner 启动后会立刻把真实 PID 写进 [pidFile]；轮询取回。 */
    private fun readPid(pidFile: File, process: Process): Int {
        val deadline = System.currentTimeMillis() + 2_000
        while (System.currentTimeMillis() < deadline) {
            if (pidFile.isFile) {
                val pid = try {
                    pidFile.readText().trim().toIntOrNull()
                } catch (_: Throwable) {
                    null
                }
                if (pid != null && pid > 1) return pid
            }
            val exited = try {
                process.exitValue()
                true
            } catch (_: IllegalThreadStateException) {
                false
            }
            if (exited) break
            try {
                Thread.sleep(15)
            } catch (_: InterruptedException) {
                break
            }
        }
        return 0
    }

    private fun pump(
        id: String,
        input: InputStream,
        type: String,
        done: CountDownLatch,
    ) {
        io.execute {
            try {
                input.bufferedReader(Charsets.UTF_8).use { reader ->
                    while (true) {
                        val line = try {
                            reader.readLine()
                        } catch (_: Throwable) {
                            null
                        } ?: break
                        emit(mapOf("id" to id, "type" to type, "line" to line))
                    }
                }
            } catch (_: Throwable) {
                // 读流失败不影响退出状态上报。
            } finally {
                done.countDown()
            }
        }
    }

    private fun stop(id: String): Boolean {
        val running = processes[id] ?: return false
        val pid = running.pid
        signalGroup(pid, OsConstants.SIGTERM)
        io.execute {
            val deadline = System.currentTimeMillis() + STOP_GRACE_MS
            while (processes[id] === running && System.currentTimeMillis() < deadline) {
                try {
                    Thread.sleep(80)
                } catch (_: InterruptedException) {
                    break
                }
            }
            if (processes[id] === running) {
                signalGroup(pid, OsConstants.SIGKILL)
                try {
                    running.process.destroyForcibly()
                } catch (_: Throwable) {
                    // 进程可能已经退出。
                }
            }
        }
        return true
    }

    private fun stopAll() {
        val snapshot = processes.entries.toList()
        if (snapshot.isEmpty()) return
        for ((_, running) in snapshot) {
            signalGroup(running.pid, OsConstants.SIGTERM)
        }
        waitEmpty(STOP_GRACE_MS)
        for ((_, running) in processes.entries.toList()) {
            signalGroup(running.pid, OsConstants.SIGKILL)
            try {
                running.process.destroyForcibly()
            } catch (_: Throwable) {
                // 进程可能已经退出。
            }
        }
        waitEmpty(800)
    }

    private fun waitEmpty(timeoutMs: Long) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (processes.isNotEmpty() && System.currentTimeMillis() < deadline) {
            try {
                Thread.sleep(60)
            } catch (_: InterruptedException) {
                return
            }
        }
    }

    private fun signalGroup(pid: Int, signal: Int) {
        if (pid <= 1) return
        try {
            Os.kill(-pid, signal)
        } catch (_: Throwable) {
            try {
                Os.kill(pid, signal)
            } catch (_: Throwable) {
                // 进程已经退出。
            }
        }
    }
}
