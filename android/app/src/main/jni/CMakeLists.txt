cmake_minimum_required(VERSION 3.22.1)
project(lcb_node_shim C)

# Mirrors the original APK's libnodeshim.so: a thin JNI shim that dlopen()s the
# user-installed libnode.so and calls node::Start on a thread. Built for both
# arm64-v8a and armeabi-v7a, matching abiFilters in build.gradle.kts.
add_library(nodeshim SHARED node_shim.c)
find_library(log-lib log)
target_link_libraries(nodeshim ${log-lib})

# Executable runner for Node.js projects (one OS process per project). Android
# packages executables only when they are named lib*.so; Gradle stages this
# target into generated jniLibs per build variant.
add_executable(node_runner node_project_runner.c)
set_target_properties(node_runner PROPERTIES OUTPUT_NAME "libnode_runner.so")
target_link_libraries(node_runner dl)
if (NODE_RUNNER_STAGE)
    add_custom_command(TARGET node_runner POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory "${NODE_RUNNER_STAGE}/${ANDROID_ABI}"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "$<TARGET_FILE:node_runner>"
            "${NODE_RUNNER_STAGE}/${ANDROID_ABI}/libnode_runner.so"
        COMMENT "Staging the Node.js project runner for Android packaging")
endif()
