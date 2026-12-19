package app.laicuiba.jar

/**
 * One parsed `spider` jar address. Mirrors Dart's
 * `lib/services/jar_address.dart`; the vectors in `JarAddressTest` and
 * `test/jar_address_test.dart` must stay in sync.
 *
 * Shapes a config can carry:
 *  - `http(s)://…` -- remote jar downloaded into the jar cache;
 *  - `url;md5;<32 hex>` -- remote jar pinned to one content digest;
 *  - `url;md5;http(s)://…` -- remote jar whose digest lives in a checksum
 *    document (catvod's JarLoader form);
 *  - `file://<path>`, `file:/<path>` and bare paths -- local jar.
 */
data class JarAddress(
    val raw: String,
    val location: String,
    val md5: String? = null,
    val md5Url: String? = null,
) {
    /** Scheme matching is case-insensitive; [location] keeps its original case. */
    val isRemote: Boolean
        get() {
            val lower = location.lowercase()
            return lower.startsWith("http://") || lower.startsWith("https://")
        }

    /** True when the address pins a digest, directly or through a checksum URL. */
    val hasDeclaredDigest: Boolean
        get() = md5 != null || md5Url != null

    /**
     * Local filesystem path for a non-remote address. Mirrors Dart's
     * `JarAddress.localPath`: `file://` and `file:/` lose the scheme, and
     * `file:///C:/x` / `file:/C:/x` normalise to `C:/x` while Unix absolute
     * paths keep their leading slash. No percent-decoding.
     */
    val localPath: String
        get() {
            val lower = location.lowercase()
            if (lower.startsWith("file://")) {
                return withoutWindowsDriveSlash(location.substring(7))
            }
            if (lower.startsWith("file:/")) {
                return withoutWindowsDriveSlash(location.substring(5))
            }
            return location
        }

    companion object {
        private val MD5 = Regex("^[0-9a-f]{32}$")
        private val WHITESPACE = Regex("\\s+")
        const val MD5_DOCUMENT_MAX_BYTES = 4096

        private fun isAsciiLetter(ch: Char): Boolean =
            ch in 'A'..'Z' || ch in 'a'..'z'

        private fun withoutWindowsDriveSlash(path: String): String {
            if (path.length >= 3 &&
                path[0] == '/' &&
                isAsciiLetter(path[1]) &&
                path[2] == ':' &&
                (path.length == 3 || path[3] == '/' || path[3] == '\\')
            ) {
                return path.substring(1)
            }
            return path
        }

        /**
         * Extracts the digest from a checksum document, mirroring Dart's
         * `JarAddress.parseMd5Document`: `hash` or `md5sum`-style
         * `hash  filename` are both accepted, up to [MD5_DOCUMENT_MAX_BYTES],
         * BOM ignored, first token lower-cased and validated.
         */
        fun parseMd5Document(text: String): String {
            require(text.length <= MD5_DOCUMENT_MAX_BYTES) { "jar 的 md5 文件内容过长" }
            val cleaned = text.removePrefix("\uFEFF").trim()
            require(cleaned.isNotEmpty()) { "jar 的 md5 文件内容为空" }
            val token = cleaned.split(WHITESPACE).first().lowercase()
            require(isMd5(token)) { "jar 的 md5 文件内容不是 32 位十六进制：$token" }
            return token
        }

        /**
         * Parses [input]. A malformed declared digest is rejected before any
         * download starts, with a message that names the offending value.
         */
        fun parse(input: String): JarAddress {
            val raw = input.trim()
            require(raw.isNotEmpty()) { "jar 地址为空" }
            val mark = raw.indexOf(";md5;")
            val location = (if (mark < 0) raw else raw.substring(0, mark)).trim()
            require(location.isNotEmpty()) { "jar 地址为空" }
            if (mark < 0) return JarAddress(raw, location)

            val declared = raw.substring(mark + 5).trim()
            // An empty suffix means no digest at all, not an invalid one.
            if (declared.isEmpty()) return JarAddress(raw, location)

            val lower = declared.lowercase()
            if (lower.startsWith("http://") || lower.startsWith("https://")) {
                return JarAddress(raw, location, md5Url = declared)
            }
            require(isMd5(lower)) {
                "jar 地址声明的 md5 不是 32 位十六进制：$declared"
            }
            return JarAddress(raw, location, md5 = lower)
        }

        fun isMd5(value: String): Boolean = MD5.matches(value.trim().lowercase())
    }
}
