/*
 * Minimal JNI bridge that starts a user-installed nodejs-mobile libnode.so.
 *
 * Mirrors the original BieCuiLe APK's `libnodeshim.so`: it dlopen()s libnode.so,
 * resolves the C++-mangled `node::Start(int, char**)`, and runs it on a detached
 * thread. There is no bundled Node runtime here -- the user supplies
 * libnode.so (nodejs-mobile 18.20.4); Kotlin verifies its SHA256 before we get
 * this far. argv[0] is "node" so Node treats the rest as script + arguments.
 *
 * Only the JNI symbol name differs from the original (their package was
 * com.langhuan.tv, ours is app.laicuiba).
 */
#include <jni.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <android/log.h>

#define LOG_TAG "CatNode"

typedef int (*node_start_fn)(int, char **);

typedef struct {
    node_start_fn start;
    int argc;
    char **argv;
} node_args;

static void *run_node(void *data) {
    node_args *args = (node_args *)data;
    int rc = args->start(args->argc, args->argv);
    __android_log_print(ANDROID_LOG_WARN, LOG_TAG, "node exited with %d", rc);
    free(args->argv);
    free(args);
    return NULL;
}

/*
 * nativeStart(libnodePath, argv) -> exit code placeholder (0 = thread started).
 * argv[0] must be "node"; the Kotlin side passes script path, control port,
 * token and temp dir as the remaining entries, exactly like the original.
 */
JNIEXPORT jint JNICALL
Java_app_laicuiba_NodeRuntime_nativeStart(JNIEnv *env, jclass clazz,
                                          jstring lib_path, jobjectArray argv) {
    (void)clazz;
    const char *path = (*env)->GetStringUTFChars(env, lib_path, NULL);
    if (path == NULL) {
        return -1;
    }

    void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "dlopen: %s", dlerror());
        (*env)->ReleaseStringUTFChars(env, lib_path, path);
        return -2;
    }

    node_start_fn start = (node_start_fn)dlsym(handle, "_ZN4node5StartEiPPc");
    if (start == NULL) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "dlsym: node::Start not found: %s",
                            dlerror());
        (*env)->ReleaseStringUTFChars(env, lib_path, path);
        return -3;
    }
    (*env)->ReleaseStringUTFChars(env, lib_path, path);

    jsize count = (*env)->GetArrayLength(env, argv);
    char **c_argv = (char **)calloc((size_t)count + 1, sizeof(char *));
    if (c_argv == NULL) {
        return -4;
    }
    for (jsize i = 0; i < count; i++) {
        jstring item = (jstring)(*env)->GetObjectArrayElement(env, argv, i);
        const char *chars = (item == NULL) ? NULL : (*env)->GetStringUTFChars(env, item, NULL);
        c_argv[i] = (char *)calloc(strlen(chars ? chars : "") + 1, sizeof(char));
        if (c_argv[i] != NULL && chars != NULL) {
            strcpy(c_argv[i], chars);
        }
        if (item != NULL) {
            (*env)->ReleaseStringUTFChars(env, item, chars);
            (*env)->DeleteLocalRef(env, item);
        }
    }
    c_argv[count] = NULL;

    node_args *args = (node_args *)calloc(1, sizeof(node_args));
    args->start = start;
    args->argc = count;
    args->argv = c_argv;

    pthread_t thread;
    if (pthread_create(&thread, NULL, run_node, args) != 0) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "pthread_create failed");
        free(c_argv);
        free(args);
        return -5;
    }
    pthread_detach(thread);
    return 0;
}
