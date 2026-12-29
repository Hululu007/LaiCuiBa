# All three in-process hosts are reached from Dart only through JNI:
#   JClass.forName("app/laicuiba/<...>/<Name>Bridge")
# R8 cannot see that string reference, so without these rules a release build
# drops the bridge classes (and the @JvmStatic exec method) while keeping the
# third-party catvod/quickjs classes that their consumer-rules.pro protects.
# The symptom is a host that answers "没有应答" on the real device only.
-keep class app.laicuiba.jar.JarBridge { *; }
-keep class app.laicuiba.quickjs.QuickJsBridge { *; }
-keep class app.laicuiba.chaquo.PyBridge { *; }
