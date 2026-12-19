/// One parsed `spider` jar address, shared by every Dart-side caller.
///
/// Both platforms follow the same rules for the shapes a config can carry:
///
/// * `http(s)://…` -- a remote jar downloaded into a local cache;
/// * `url;md5;<32 hex>` -- a remote jar pinned to one content digest;
/// * `url;md5;http(s)://…` -- a remote jar whose digest lives in a checksum
///   document (catvod's JarLoader form);
/// * `file://<path>`, `file:/<path>` and bare paths -- a local jar.
///
/// The Android side mirrors these rules in
/// `android/app/src/main/kotlin/app/laicuiba/jar/JarAddress.kt`; the two test
/// vectors (`test/jar_address_test.dart` and `JarAddressTest.kt`) must be
/// kept in sync when a rule changes.
class JarAddress {
  const JarAddress({
    required this.raw,
    required this.location,
    this.md5,
    this.md5Url,
  });

  /// The trimmed address exactly as configured, including any `;md5;` suffix.
  final String raw;

  /// The URL or local path with the `;md5;` suffix stripped.
  final String location;

  /// Declared md5, normalised to lower-case 32 hex digits. Null when the
  /// address declares no digest (or declares a remote checksum document).
  final String? md5;

  /// Declared md5 reference when it is itself an `http(s)` URL.
  final String? md5Url;

  /// True for an `http(s)` address. Scheme matching is case-insensitive; the
  /// original case is preserved for fetching.
  bool get isRemote {
    final lower = location.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  /// True for a config/package-relative path (`./…`, `../…`).
  bool get isRelative =>
      location.startsWith('./') || location.startsWith('../');

  /// True when the address pins a digest, directly or through a checksum URL.
  bool get hasDeclaredDigest => md5 != null || md5Url != null;

  /// Local filesystem path for a non-remote address. `file://x` and `file:/x`
  /// lose only the scheme; deliberately no percent-decoding (FongMi/TVBox never
  /// decodes either, and a Chinese directory would break if we did).
  String get localPath {
    final lower = location.toLowerCase();
    if (lower.startsWith('file://')) return location.substring(7);
    if (lower.startsWith('file:/')) {
      final rest = location.substring(5);
      // `file:/C:\…` is a Windows drive with one slash; keep a Unix absolute
      // path's leading slash (`file:/data/…`) intact.
      if (rest.length >= 3 && rest[2] == ':') return rest.substring(1);
      return rest;
    }
    return location;
  }

  /// The address with any declared digest re-attached in canonical form.
  String toAddress() {
    if (md5 != null) return '$location;md5;$md5';
    if (md5Url != null) return '$location;md5;$md5Url';
    return location;
  }

  /// Resolves a relative address against [baseUrl] (the subscription URL),
  /// keeping the declared digest suffix.
  JarAddress resolveAgainstUrl(String baseUrl) {
    if (!isRelative) return this;
    final resolved = Uri.parse(baseUrl).resolve(location).toString();
    return JarAddress(
      raw: resolved,
      location: resolved,
      md5: md5,
      md5Url: md5Url,
    );
  }

  /// Parses [input], throwing a [FormatException] with a user-readable message
  /// when the address is empty or its declared digest is malformed.
  ///
  /// A malformed declared digest is rejected before any download starts: the
  /// old code path produced a confusing checksum mismatch after fetching a
  /// multi-megabyte jar.
  static JarAddress parse(String input) {
    final raw = input.trim();
    if (raw.isEmpty) throw const FormatException('jar 地址为空');
    final mark = raw.indexOf(';md5;');
    final location = (mark < 0 ? raw : raw.substring(0, mark)).trim();
    if (location.isEmpty) throw const FormatException('jar 地址为空');
    if (mark < 0) return JarAddress(raw: raw, location: location);

    final declared = raw.substring(mark + 5).trim();
    // An empty suffix means no digest at all, not an invalid one.
    if (declared.isEmpty) return JarAddress(raw: raw, location: location);

    final lower = declared.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return JarAddress(raw: raw, location: location, md5Url: declared);
    }
    if (!isMd5(lower)) {
      throw FormatException('jar 地址声明的 md5 不是 32 位十六进制：$declared');
    }
    return JarAddress(raw: raw, location: location, md5: lower);
  }

  /// Lenient variant for call sites that only want a parsed shape and leave
  /// malformed input untouched for the runtime layer to report.
  static JarAddress? tryParse(String input) {
    try {
      return parse(input);
    } on FormatException {
      return null;
    }
  }

  /// True when [value] is exactly a 32-digit hexadecimal md5 (case-insensitive).
  static bool isMd5(String value) =>
      RegExp(r'^[0-9a-f]{32}$').hasMatch(value.trim().toLowerCase());
}
