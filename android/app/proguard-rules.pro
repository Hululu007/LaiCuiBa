# The Python bridge is reached from Dart only through JNI:
#   JClass.forName("app/laicuiba/chaquo/PyBridge")
# R8 cannot see that string reference, so without this rule a release build
# drops PyBridge (and its @JvmStatic exec method) while debug still works.
# The symptom is "Chaquopy Python 宿主没有应答" on a real device only.
-keep class app.laicuiba.chaquo.PyBridge { *; }
