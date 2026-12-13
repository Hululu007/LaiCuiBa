package app.laicuiba

import android.app.Activity
import android.app.Application
import android.util.Log

/**
 * The resumed Activity exposed to spider runtimes through `Runtime.setActivity`.
 *
 * Catvod jars build their own panels/toasts/resources with this Activity. The
 * original app keeps it in a plain volatile field (a strong reference): an
 * Activity is held by the framework until it is destroyed, so a strong ref
 * cannot leak it and always yields a valid Context, including from a jar's
 * background thread. A WeakReference used to drop the Activity mid-action (or
 * on a permission dialog) and made csp_ConfigCAT's action NPE on
 * `Context.getResources()`/`getTheme()`.
 */
object LcbActivityRef {
    @Volatile
    private var current: Activity? = null

    // Some jars (csp_ConfigCAT) call ActivityThread reflection themselves and
    // skip every ActivityClientRecord whose `paused` flag is true. A permission
    // dialog -- raised by the jar's own Init.checkPermission() during startup
    // -- pauses our Activity for a moment; a panel opened in that window gets
    // a null Context and dies on getResources(). Track the real resumed state
    // so a spider action can wait for the foreground before calling the jar.
    @Volatile
    private var resumed = false

    @JvmStatic
    fun get(): Activity? = current?.takeUnless { it.isDestroyed }

    /** False while a system dialog (e.g. permissions) owns the foreground. */
    @JvmStatic
    fun isResumed(): Boolean = resumed && get() != null

    /**
     * Blocks the calling worker thread until our Activity is resumed again.
     * Used only for source actions, never for home/category fetches.
     */
    @JvmStatic
    fun awaitResumed(timeoutMs: Long): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (!isResumed() && System.currentTimeMillis() < deadline) {
            Thread.sleep(20)
        }
        return isResumed()
    }

    /**
     * csp_ConfigCAT finds its Activity by walking `ActivityThread.mActivities`
     * and skipping records with `paused == true`. A short-lived system
     * permission request leaves a stale record whose `activity` is null but
     * whose `paused` flag is false; the jar returns that null as the Context
     * and its dialog dies on getTheme()/getResources(). Hide such records by
     * marking them paused before the jar walks the map.
     */
    @JvmStatic
    fun prepareForJarAction() {
        try {
            val threadClass = Class.forName("android.app.ActivityThread")
            val currentThread = threadClass.getDeclaredMethod("currentActivityThread")
                .apply { isAccessible = true }.invoke(null)
            val activities = threadClass.getDeclaredField("mActivities")
                .apply { isAccessible = true }.get(currentThread) as? Map<*, *> ?: return
            for (record in activities.values) {
                val recordClass = record?.javaClass ?: continue
                val paused = recordClass.getDeclaredField("paused").apply { isAccessible = true }
                val activityField = recordClass.getDeclaredField("activity")
                    .apply { isAccessible = true }
                val activity = activityField.get(record)
                if (activity === get()) {
                    Log.d(TAG, "host record paused=${paused.getBoolean(record)}")
                } else if (activity == null && !paused.getBoolean(record)) {
                    paused.setBoolean(record, true)
                    Log.w(TAG, "hid stale ActivityClientRecord with no activity")
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "prepareForJarAction failed: ${t.javaClass.simpleName}: ${t.message}")
        }
    }

    private const val TAG = "LcbActivityRef"

    @JvmStatic
    fun set(activity: Activity?) {
        current = activity
    }

    /** Call once from [LcbApplication.onCreate]. */
    @JvmStatic
    fun install(app: Application) {
        app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(activity: Activity, savedInstanceState: android.os.Bundle?) = Unit
            override fun onActivityStarted(activity: Activity) = Unit
            override fun onActivityResumed(activity: Activity) {
                set(activity)
                resumed = true
            }
            // A system permission/page can briefly take the foreground. Keep the
            // last host Activity (as Runtime.activity() does) so a jar's async
            // thread can still read its Resources instead of NPE-ing.
            override fun onActivityPaused(activity: Activity) {
                if (get() === activity) resumed = false
            }
            override fun onActivityStopped(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, outState: android.os.Bundle) = Unit
            override fun onActivityDestroyed(activity: Activity) {
                // Compare the field, not get(): get() already filters out a
                // destroyed Activity, so `get() === activity` is false here and
                // the stale reference would survive the Activity it points at.
                if (current === activity) {
                    current = null
                    resumed = false
                }
            }
        })
    }
}
