cmake_minimum_required(VERSION 3.22.1)
project(lcb_node_shim C)

# Mirrors the original APK's libnodeshim.so: a thin JNI shim that dlopen()s the
# user-installed libnode.so and calls node::Start on a thread. Only arm64-v8a
# is built, matching abiFilters in build.gradle.kts.
add_library(nodeshim SHARED node_shim.c)
find_library(log-lib log)
target_link_libraries(nodeshim ${log-lib})
