package com.fongmi.quickjs;

import com.github.catvod.Runtime;
import com.github.catvod.utils.Path;

import java.io.InputStream;

/**
 * Reads QuickJS bridge assets straight from the host APK.
 *
 * Upstream FongMi/TV ships the QuickJS runtime as a separately installed
 * plugin APK and resolves these assets through RuntimeModule, which verifies
 * that plugin's manifest and signature. LaiCuiBa bundles the runtime in its
 * own APK instead, so there is no plugin metadata to verify: the assets are
 * ordinary entries under assets/js/ and are read through the app Context.
 *
 * Kept in the com.fongmi.quickjs package so the two upstream call sites (the
 * Spider bootstrap and the module loader) need only a one-line change.
 */
public final class BundledAssets {

    private BundledAssets() {
    }

    public static String read(String path) {
        String asset = path.replace("assets://", "");
        InputStream input = null;
        try {
            input = Runtime.context().getAssets().open(asset);
            return Path.readOrThrow(input);
        } catch (Exception e) {
            throw new IllegalStateException("Unable to read bundled QuickJS asset: " + asset, e);
        } finally {
            if (input != null) {
                try {
                    input.close();
                } catch (Exception ignored) {
                }
            }
        }
    }
}
