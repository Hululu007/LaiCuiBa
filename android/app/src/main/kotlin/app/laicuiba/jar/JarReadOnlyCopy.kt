package app.laicuiba.jar

/**
 * Where the read-only copy of a jar lives and which older copies may be pruned.
 *
 * A jar on a filesystem that ignores file modes cannot be marked read-only in
 * place, and Android refuses to dex a writable file -- so `JarBridge` rebuilds
 * that one jar inside the app's private cache and marks the copy. These are the
 * naming rules that make the copy safe to reuse; they are pure string work and
 * unit-tested on the JVM, since the copy itself needs a real filesystem and an
 * Android `Context`.
 */
internal object JarReadOnlyCopy {
    /** One owner per source path, so replacing a jar cannot collide with another. */
    fun owner(pathDigest: String): String = "local-$pathDigest"

    /**
     * Length and mtime are part of the name, so a replaced jar maps to a new
     * name and a stale copy can never be served. No mtime comparison is needed
     * on the copy itself: a copy's own mtime is when it was written, not the
     * source's.
     */
    fun name(owner: String, length: Long, mtime: Long): String = "$owner-$length-$mtime.jar"

    /**
     * One in-flight write per thread. Two loaders resolving the same jar never
     * share a `.tmp`, so neither can move a half-written file into place.
     */
    fun tmpName(copyName: String, threadId: Long): String = "$copyName.$threadId.tmp"

    /**
     * True for a finished copy of [owner] that may be deleted once [keep] is in
     * place -- the cache keeps one copy per source, not one per replacement.
     *
     * A `.tmp` of this owner never matches (it may still be written by another
     * thread), and another owner never matches: the separator after the digest
     * is what keeps `local-<md5>` apart from a longer digest.
     */
    fun isPrunable(fileName: String, owner: String, keep: String): Boolean =
        fileName != keep && fileName.startsWith("$owner-") && fileName.endsWith(".jar")
}
