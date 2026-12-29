package com.fongmi.quickjs;

public final class QuickJSLoader {

    private static boolean loaded;

    private QuickJSLoader() {
    }

    public static synchronized void init() {
        if (loaded) return;
        // Upstream loads libquickjs-wrapper.so out of a separately installed
        // plugin APK. LaiCuiBa bundles it in the host APK's jniLibs, so the
        // normal System.loadLibrary path is all that is needed.
        System.loadLibrary("quickjs-wrapper");
        loaded = true;
    }
}
