/*
 * Standalone runner for one Node.js project process on Android.
 *
 * Built as an executable named libnode_runner.so so Android packages it with
 * the native libraries and extracts it executable. The app's Kotlin side
 * spawns it via ProcessBuilder with LCB_NODE_LIBRARY pointing at the
 * nodejs-mobile libnode.so the user installed (the same verified runtime used
 * by the cat-source host). We dlopen that library and call node::Start on this
 * process's argv, so every project gets its own OS process and stdout/stderr.
 *
 * Lifecycle guards:
 *   - setsid(): this process becomes its own process-group leader, so a stop
 *     request can kill the whole group (project + any child it spawned);
 *   - PR_SET_PDEATHSIG(SIGKILL): if the app process dies, the runner dies too
 *     instead of lingering as an orphan holding a port.
 */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <unistd.h>

typedef int (*node_start_fn)(int, char **);

/* Android's java.lang.Process does not expose the child PID, so the app passes
 * a private pid-file path; writing it here gives Kotlin the real PID and
 * process-group id (after setsid() the group id equals the PID). */
static void write_pid_file(void) {
    const char *path = getenv("LCB_PID_FILE");
    if (path == NULL || *path == '\0') return;
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return;
    char buffer[32];
    int length = snprintf(buffer, sizeof(buffer), "%d\n", (int)getpid());
    if (length > 0) {
        ssize_t ignored = write(fd, buffer, (size_t)length);
        (void)ignored;
    }
    close(fd);
}

int main(int argc, char **argv) {
    if (argc < 1) {
        fprintf(stderr, "缺少 Node.js 启动参数\n");
        return 126;
    }
    write_pid_file();

    const pid_t owner = getppid();
    const char *owner_text = getenv("LCB_OWNER_PID");
    if (owner_text != NULL && *owner_text != '\0' &&
        atoi(owner_text) != (int)owner) {
        fprintf(stderr, "项目宿主进程已退出，取消启动\n");
        return 137;
    }

    if (setsid() < 0 && getpgrp() != getpid()) {
        fprintf(stderr, "无法创建独立任务进程组: %s\n", strerror(errno));
        return 126;
    }
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) != 0 || getppid() != owner) {
        fprintf(stderr, "项目宿主进程已退出，取消启动\n");
        return 137;
    }

    const char *library_path = getenv("LCB_NODE_LIBRARY");
    if (library_path == NULL || *library_path == '\0') {
        fprintf(stderr, "缺少 Node.js 运行库路径\n");
        return 126;
    }
    /* libnode.so links against the app's libc++_shared.so; load it explicitly
     * from the extracted native lib dir so dlopen doesn't depend on the child
     * process linker's search path. */
    const char *native_dir = getenv("LCB_NATIVE_LIB_DIR");
    if (native_dir != NULL && *native_dir != '\0') {
        char cxx_path[4096];
        int cxx_len = snprintf(cxx_path, sizeof(cxx_path),
                               "%s/libc++_shared.so", native_dir);
        if (cxx_len > 0 && (size_t)cxx_len < sizeof(cxx_path)) {
            dlopen(cxx_path, RTLD_NOW | RTLD_GLOBAL);
        }
    }
    void *library = dlopen(library_path, RTLD_NOW | RTLD_GLOBAL);
    if (library == NULL) {
        fprintf(stderr, "Node.js 运行库加载失败: %s\n", dlerror());
        return 126;
    }
    node_start_fn start = (node_start_fn)dlsym(library, "_ZN4node5StartEiPPc");
    if (start == NULL) {
        fprintf(stderr, "Node.js 运行库缺少 node::Start: %s\n", dlerror());
        return 126;
    }

    /* Node 的 child_process.fork/spawn 用 process.execPath（即 /proc/self/exe，
     * 本进程为 libnode_runner.so）启动子进程，并继承整套环境变量。若把宿主
     * 校验变量留给子进程，项目自己拉起的工作进程会再次进入 main()，发现
     * getppid() 是项目守护进程而不是应用进程，于是打印「项目宿主进程已退出」
     * 并以 137 退出，导致带守护进程的项目反复重启。这两个变量只用于
     * Kotlin 启动的顶层 runner，进入 Node 之前必须清掉；运行库路径、
     * LD_LIBRARY_PATH 等仍保留，供子进程加载 libnode.so。 */
    unsetenv("LCB_OWNER_PID");
    unsetenv("LCB_PID_FILE");

    // Node 按 argv[0] 识别为 node；其余参数（--require/入口/启动参数）原样传入。
    argv[0] = (char *)"node";
    return start(argc, argv);
}
