# 第三方组件与许可证声明

## GPLv3 组件：Android TVBox js 运行时

LaiCuiBa 的安卓端为支持单文件 TVBox `.js` 站点，内置了以下源自
[FongMi/TV](https://github.com/FongMi/TV) 的运行时代码（GPLv3）：

- `android/catvod/` — catvod Spider 接口、网络栈与运行时基础（`com.github.catvod.*`）
- `android/quickjs/` — QuickJS Java 绑定、`libquickjs-wrapper.so`、JS 爬虫桥
  （`com.fongmi.quickjs.*` 及 `assets/js/`）
- `android/app/src/main/kotlin/app/laicuiba/quickjs/QuickJsBridge.kt` — 将上述
  运行时接入本应用的桥接层

这些代码在 GPLv3 下使用、修改和分发。FongMi/TV 上游源码获取地址：
https://github.com/FongMi/TV 。本应用中对应的修改是：

- 作为 Gradle module 接入（`android/catvod`、`android/quickjs`）；
- 由 `QuickJsBridge` 提供 Android Context 与 JSON 协议入口；
- `QuickJSLoader` 改为直接加载主 APK 内的 `libquickjs-wrapper.so`，
  `BundledAssets` 改为直接从主 APK 读取 `assets/js/` 桥资源
  （上游原本从单独安装的插件 APK 读取并校验其签名）；
- Java 编译目标提升到 21，`compileSdk` 提升到 37 以满足 okhttp 5.5.1。

完整对应源码随本项目一同提供，上游许可证全文见根目录 [LICENSE](LICENSE)。

依据 GPLv3 的要求：这些组件以 GPLv3 授权；因此整个 LaiCuiBa 项目按 GPLv3
分发（见 [LICENSE](LICENSE) 与 [README](README.md) 的许可证段落）。

## 其他第三方组件

以下组件保留各自原有许可证，不因上述 GPLv3 组件而改变：

- `libmpv`（经 media_kit 分发）— LGPL
- 标题字体 — SIL Open Font License，见 `assets/fonts/OFL-LICENSE.txt`
- Node.js 运行时 — 由用户在设备端自行安装，见下方分发策略；许可遵循上游
- Python 3.11 — 由 Chaquopy 编译进 APK，许可遵循上游（PSF License）
- Flutter SDK 与 Dart 运行时 — BSD-style，见 Flutter 官方声明

## Node 运行时的分发策略（与 FongMi/TV 的差异）

猫源（catvod `.js` / `node:` 单文件源）依赖 Node 18 运行时。上游 FongMi/TV
的做法是**随 APK 内置**：独立的 `nodejs` 模块既包含 `libnodebridge.so`
（`node_bridge.cpp` 提供 `startNodeWithArguments()` JNI 入口），也包含
`libnode.so` 本体（`arm64-v8a` 约 47 MB、`armeabi-v7a` 约 41 MB）。
`NodeService` 经 `RuntimeModule.NODEJS` 从 APK 解出后用 `System.load` 载入，
运行在独立进程，通过 NanoHTTPD 的 `/msg` 与主线程通信；其 `abiFilters`
只列 ARM 两个架构。

LaiCuiBa **不内置** `libnode.so`：`android/app/src/main/jni/node_shim.c`
只是一个 `dlopen` 壳，用户从「猫源配置与网盘登录」入口安装 18.20.4 的
`libnode.so`（按 ABI 校验 SHA256）后由 shim 加载，设置页的「安装 Node.js」
入口即由此而来。这样每个 ABI 不再增加 40–47 MB 包体，运行时的获取留在
用户侧。

由此产生的行为差异是预期内的，并非缺陷：

- 猫源在 x86 设备上不可用（`android/app/build.gradle.kts` 注明
  "x86_64 has no Node shim"）；FongMi/TV 本身也只发布 ARM 包。
- jar（`csp_*`）与 Python（Chaquopy）源不依赖 `libnode`：jar 在 x86_64
  调试包上也能加载，但这只说明架构兼容，不代表翻译层模拟器能访问源站。

## 上游项目与原版的关系

LaiCuiBa 是从零重写的客户端，与「别催了」（BieCuiLe）1.0.6 原版不共享代码。
上述 GPLv3 组件来自独立的开源项目 FongMi/TV，不是从原版反编译所得。
