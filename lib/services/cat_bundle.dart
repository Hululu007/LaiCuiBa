import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'github_mirrors.dart';
import 'idna_host.dart';
import 'network_settings.dart';

/// The `meta:{key,name,type}` block each spider module in a catvod bundle opens
/// with. The runtime reads these straight from the bundle a user adds, including
/// the `\uXXXX` / `\xNN` escapes the names carry.
final RegExp _catMetaRe = RegExp(
  r'meta:\{key:"([^"]+)",name:"((?:[^"]|\\.)*)",type:([0-9]+)',
);
final RegExp _catEscapeRe = RegExp(
  r'\\(u\{[0-9A-Fa-f]+\}|u[0-9A-Fa-f]{4}|x[0-9A-Fa-f]{2}|.)',
);

/// A `.md5` document is exactly the 32 hex digits of an MD5. Anything else is a
/// proxy error page or a truncated body, never a checksum.
final RegExp _md5HexRe = RegExp(r'^[0-9a-f]{32}$');

/// The type-7 网页入口 is a management page, not a content site.
/// `baseset`「配置」 is deliberately kept: the original ships it as a normal
/// selectable platform in the switcher (its home shows 「通用配置」 and the
/// panel URL), and dropping it here made the panel unreachable after an
/// import or resync.
const Set<String> _catNonSites = {'webpage'};

String _decodeCatName(String raw) => raw.replaceAllMapped(
  _catEscapeRe,
  (m) {
    final token = m.group(1)!;
    if (token.startsWith(r'u{') && token.endsWith('}')) {
      // ES6 brace form `\u{1F349}`: variable length, and emoji codepoints
      // exceed 0xFFFF so fromCharCode would throw -- fromCharCodes emits the
      // surrogate pair correctly.
      //
      // Bounded by hand: the escape comes from a downloaded file, and both
      // `int.parse` and `fromCharCodes` throw on a malformed one, which would
      // take the whole site list down. A character we cannot decode is dropped.
      final cp = int.tryParse(token.substring(2, token.length - 1), radix: 16);
      if (cp == null || cp > 0x10FFFF) return '';
      return String.fromCharCodes([cp]);
    }
    if (token.startsWith('u') || token.startsWith('x')) {
      final code = int.tryParse(token.substring(1), radix: 16);
      // `\u` not followed by hex is not an escape; keep what was written.
      return code == null ? token : String.fromCharCode(code);
    }
    return token;
  },
);

/// Reads the sites declared by a catvod `index.js`, in bundle order.
///
/// Used when a source is added by subscription address only: it has no sites
/// yet, and 检测 must fetch them before it can run anything. Keys get the host's
/// `nodejs_` prefix, matching the keys the runtime stores for that source.
List<SiteInfo> parseCatSites(String indexJs) {
  final sites = <SiteInfo>[];
  final seen = <String>{};
  for (final match in _catMetaRe.allMatches(indexJs)) {
    final key = match.group(1)!;
    if (_catNonSites.contains(key) || !seen.add(key)) continue;
    final storeKey = key == 'baseset' ? kCatConfigSiteKey : 'nodejs_$key';
    sites.add(
      SiteInfo(
        key: storeKey,
        name: key == 'baseset'
            ? kCatConfigSiteName
            : _decodeCatName(match.group(2)!),
        type: match.group(3)!,
        api: storeKey,
      ),
    );
  }
  return sites;
}

/// Downloads and stages a catvod (猫源) bundle, mirroring the original's
/// subscription model.
///
/// A bundle is a directory holding `index.js` (the spider code) plus
/// `index.config.js` (theme/config). The subscription URL points at a `.md5`
/// file whose body is the checksum of the real `index.js`; the bundle is only
/// re-downloaded when that checksum changes, so the app does not re-fetch 9 MB
/// every launch.
///
/// Everything is inert and never throws: failures come back as a result with a
/// message the caller can show.
class CatBundle {
  CatBundle({
    required this.rootDir,
    HttpClient? client,
    List<String> Function(String url)? candidates,
  }) : _client =
           client ??
           NetworkSettings.createHttpClient(
             connectionTimeout: const Duration(seconds: 20),
           ),
       _candidates = candidates ?? GitHubMirrors.documentUrls;

  /// Where bundles live, e.g. `<appdata>/LaiCuiBa/LaiCuiBa/cat`.
  final Directory rootDir;
  final HttpClient _client;

  /// Candidate addresses to try for one document, in order. Defaults to the
  /// shared GitHub mirror list; injectable so tests can drive the fallback
  /// without depending on a public proxy being up.
  final List<String> Function(String url) _candidates;

  static const _maxBytes = 32 * 1024 * 1024;

  /// Resolves (and downloads if needed) the bundle for [md5Url], returning the
  /// directory that now holds `index.js`. Idempotent: a matching cached copy
  /// is reused without network.
  Future<BundleResult> ensure(String md5Url) async {
    // A locally imported bundle is already on disk. Never fetch a .md5 or
    // copy it into the cache: the ZIP importer froze its extraction path and
    // the runtime only needs that directory to contain index.js.
    final local = _localBundleDir(md5Url);
    if (local != null) {
      final index = File(p.join(local, 'index.js'));
      if (!index.existsSync()) {
        return const BundleResult.failure('本地猫源包缺少 index.js');
      }
      return BundleResult(local, note: '本地猫源包');
    }

    final base = _stripMd5(md5Url);
    final dir = _adoptLegacyBundleDir(base);

    final indexJs = File(p.join(dir.path, 'index.js'));
    final configJs = File(p.join(dir.path, 'index.config.js'));

    final remoteMd5 = await _fetchText(md5Url);
    if (remoteMd5.error != null) {
      // If we already have a cached bundle, a transient md5 failure should not
      // block playback: reuse what is on disk.
      if (indexJs.existsSync()) {
        return BundleResult(dir.path, note: 'md5 拉取失败，用本地缓存（${remoteMd5.error}）');
      }
      return BundleResult.failure(remoteMd5.error!);
    }
    final want = remoteMd5.text!.trim().toLowerCase();
    if (want.isEmpty) return const BundleResult.failure('订阅地址返回空 md5');
    // A mirror answering with its own error page still sends 200, and that body
    // would be taken for the checksum -- the download then fails as "checksum
    // mismatch", pointing at the wrong culprit. Anything that is not 32 hex
    // digits means the document never arrived.
    if (!_md5HexRe.hasMatch(want)) {
      if (indexJs.existsSync()) {
        return BundleResult(dir.path, note: 'md5 无效，用本地缓存');
      }
      return const BundleResult.failure('订阅地址返回的不是 md5');
    }

    if (indexJs.existsSync()) {
      final have = await _md5Of(indexJs);
      if (have == want) {
        _writeDigestSidecar(dir.path, want);
        return BundleResult(dir.path);
      }
    }

    // Download the bundle into a temp dir, then swap it in.
    await dir.create(recursive: true);
    final tmp = Directory(p.join(dir.path, '.tmp-${DateTime.now().millisecondsSinceEpoch}'));
    await tmp.create(recursive: true);
    final js = await _fetchBytes('$base/index.js');
    final cfg = await _fetchBytes('$base/index.config.js');
    if (js.error != null) {
      await tmp.delete(recursive: true);
      if (indexJs.existsSync()) {
        return BundleResult(dir.path, note: '下载失败，用本地缓存（${js.error}）');
      }
      return BundleResult.failure(js.error!);
    }
    // Verify the download matches the advertised checksum before swapping.
    // Compute it from the bytes already in hand instead of reading the whole
    // 20+ MB file back from disk: on a low-memory TV that second copy is what
    // tips the download over into OOM.
    if (crypto.md5.convert(js.bytes!).toString() != want) {
      await tmp.delete(recursive: true);
      return const BundleResult.failure('下载的 index.js 校验和不匹配');
    }
    await File(p.join(tmp.path, 'index.js')).writeAsBytes(js.bytes!);
    if (cfg.error == null) {
      await File(p.join(tmp.path, 'index.config.js')).writeAsBytes(cfg.bytes!);
    }
    if (indexJs.existsSync()) await indexJs.delete();
    if (configJs.existsSync()) await configJs.delete();
    await File(p.join(tmp.path, 'index.js')).rename(indexJs.path);
    final tmpCfg = File(p.join(tmp.path, 'index.config.js'));
    if (tmpCfg.existsSync()) await tmpCfg.rename(configJs.path);
    _writeDigestSidecar(dir.path, want);
    await tmp.delete(recursive: true);
    return BundleResult(dir.path);
  }

  /// Resolves the site list a subscription declares, fetching the bundle only
  /// if it is not cached yet. This is what breaks the "no sites -> cannot probe
  /// -> no sites" deadlock when a cat source is added by address alone.
  ///
  /// Inert like [ensure]: a dead subscription returns an empty list, never an
  /// exception. [note] says why when the bundle came from cache or the parse
  /// found nothing.
  Future<CatSitesResult> resolveSites(String md5Url) async {
    final resolved = await ensure(md5Url);
    if (!resolved.ok) {
      return CatSitesResult(const [], error: resolved.error);
    }
    final indexJs = File(p.join(resolved.dir, 'index.js'));
    if (!indexJs.existsSync()) {
      return const CatSitesResult([], error: 'bundle 里没有 index.js');
    }
    final sites = parseCatSites(indexJs.readAsStringSync());
    if (sites.isEmpty) {
      return const CatSitesResult([], error: '没有解析到站点');
    }
    return CatSitesResult(sites, note: resolved.note);
  }

  /// The bundle's directory name: md5 of its `index.js` URL, 32 hex digits.
  ///
  /// Same rule as the original app (`cat/<32hex>/`): the directory a bundle
  /// lands in is named by its address, not by its bytes, so the same
  /// subscription always maps to the same folder and a cached copy is found
  /// without the network.
  static String _bundleId(String base) =>
      crypto.md5.convert(utf8.encode('$base/index.js')).toString();

  /// The directory [base] maps to, adopting a pre-md5 cache directory if one
  /// is still on disk.
  ///
  /// Old versions named the folder with an 8-hex FNV hash of the base URL.
  /// Renaming that folder to the current name on first sight keeps a bundle
  /// already downloaded from being fetched again on upgrade; a folder that
  /// cannot be renamed (a file inside is locked) is simply left behind and a
  /// fresh copy is downloaded under the new name.
  Directory _adoptLegacyBundleDir(String base) {
    final dir = Directory(p.join(rootDir.path, _bundleId(base)));
    if (dir.existsSync()) return dir;
    final legacy = Directory(p.join(rootDir.path, _legacyBundleId(base)));
    if (!legacy.existsSync()) return dir;
    try {
      legacy.renameSync(dir.path);
    } on FileSystemException {
      // Fall through: the download below writes a fresh copy.
    }
    return dir;
  }

  /// The pre-md5 directory name, kept only so [_adoptLegacyBundleDir] and
  /// [migrateLegacyDirs] can find and rename an old cache folder.
  static String _legacyBundleId(String base) {
    final bytes = utf8.encode(base);
    var hash = 0x811c9dc5;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// The shape of a pre-md5 bundle folder, `cat/<8 hex>`.
  static final RegExp _legacyDirNameRe = RegExp(r'^[0-9a-f]{8}$');

  /// Moves every pre-md5 bundle folder under [rootDir] onto the current naming
  /// rule, using the cat subscription [addresses] that are known.
  ///
  /// [ensure] already adopts an old folder the first time a subscription is
  /// used. This sweep runs at launch instead, so a source the user has not
  /// opened since an upgrade is adopted too, and the residue goes with it:
  ///
  /// - legacy folder, no current folder: renamed to the md5 name, so the
  ///   bundle already on disk is reused rather than downloaded again;
  /// - legacy folder and current folder both present: the old one is removed
  ///   once the current one holds `index.js` -- two copies of one bundle are
  ///   residue, not a cache;
  /// - legacy folder that is empty: removed. It is a failed download or the
  ///   cache of a source that no longer exists.
  ///
  /// A folder with content that no address claims is left alone: an 8-hex
  /// hash cannot be reversed without its address, and guessing could discard a
  /// bundle that is still wanted. Only the legacy shape is considered at all,
  /// so current 32-hex folders and unrelated entries stay untouched. Returns
  /// how many folders were renamed or removed.
  static int migrateLegacyDirs(Directory rootDir, Iterable<String> addresses) {
    if (!rootDir.existsSync()) return 0;
    var changed = 0;
    final claimed = <String>{};
    for (final raw in addresses) {
      final address = raw.trim();
      final lower = address.toLowerCase();
      if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
        continue;
      }
      final base = _stripMd5(address);
      if (base.isEmpty) continue;
      final current = Directory(p.join(rootDir.path, _bundleId(base)));
      final legacy = Directory(p.join(rootDir.path, _legacyBundleId(base)));
      if (!legacy.existsSync()) continue;
      claimed.add(p.normalize(legacy.path));
      final legacyIndex = File(p.join(legacy.path, 'index.js'));
      final currentIndex = File(p.join(current.path, 'index.js'));
      if (current.existsSync()) {
        // The current folder wins; drop the old copy unless it is the only
        // one holding a bundle.
        if (currentIndex.existsSync() || !legacyIndex.existsSync()) {
          if (_deleteQuietly(legacy)) changed++;
        }
        continue;
      }
      if (!legacyIndex.existsSync()) continue;
      try {
        legacy.renameSync(current.path);
        changed++;
      } on FileSystemException {
        // A locked file: leave it for the next launch or for [ensure].
      }
    }
    // Empty legacy folders that no address claims.
    for (final entity in rootDir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      if (claimed.contains(p.normalize(entity.path))) continue;
      if (!_legacyDirNameRe.hasMatch(p.basename(entity.path))) continue;
      final List<FileSystemEntity> inside;
      try {
        inside = entity.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      if (inside.isEmpty && _deleteQuietly(entity)) changed++;
    }
    changed += _sweepStaleTempDirs(rootDir);
    return changed;
  }

  /// Download temp folders (`.tmp-<millis>`) live inside each bundle folder.
  /// A finished download deletes its own temp folder; one left behind by a
  /// crash or an interrupted process is never cleaned up otherwise. Only
  /// folders old enough that no download can still be writing to them are
  /// removed, so a launch sweep cannot race a page that is downloading.
  static int _sweepStaleTempDirs(Directory rootDir) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final maxAge = const Duration(hours: 1).inMilliseconds;
    var removed = 0;

    void sweep(Directory parent) {
      final List<FileSystemEntity> children;
      try {
        children = parent.listSync(followLinks: false);
      } on FileSystemException {
        return;
      }
      for (final child in children) {
        if (child is! Directory) continue;
        final name = p.basename(child.path);
        if (!name.startsWith('.tmp-')) continue;
        // The folder name carries the millisecond it was created; a non-numeric
        // suffix is not ours, so leave it alone.
        final stamp = int.tryParse(name.substring('.tmp-'.length));
        if (stamp == null) continue;
        if (now - stamp < maxAge) continue;
        if (_deleteQuietly(child)) removed++;
      }
    }

    sweep(rootDir);
    for (final entity in rootDir.listSync(followLinks: false)) {
      if (entity is Directory) sweep(entity);
    }
    return removed;
  }

  /// Removes [dir] and reports whether it is gone; a locked file leaves it in
  /// place instead of failing the sweep.
  static bool _deleteQuietly(Directory dir) {
    try {
      dir.deleteSync(recursive: true);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Writes the verified checksum beside `index.js` as `index.js.md5`, the
  /// same sidecar the original app keeps.
  ///
  /// Best-effort: the bundle already works without it.
  static void _writeDigestSidecar(String dirPath, String digest) {
    try {
      final file = File(p.join(dirPath, 'index.js.md5'));
      if (file.existsSync() && file.readAsStringSync().trim() == digest) {
        return;
      }
      file.writeAsStringSync(digest);
    } on Object {
      // A bookkeeping file must never fail the bundle.
    }
  }

  /// The bundle's directory URL, derived from a subscription address.
  ///
  /// A catvod subscription points at `.../index.js.md5` (the checksum of the
  /// real `index.js`) or, failing that, at `.../index.js` directly. Both name a
  /// file inside the bundle directory, so this strips the `.md5` suffix and the
  /// trailing `/index.js` segment to leave `.../douer`, which [ensure] then
  /// joins with `/index.js` and `/index.config.js`.
  static String _stripMd5(String url) {
    var base = url.toLowerCase().endsWith('.md5')
        ? url.substring(0, url.length - 4)
        : url;
    const marker = '/index.js';
    if (base.toLowerCase().endsWith(marker)) {
      base = base.substring(0, base.length - marker.length);
    }
    return base;
  }

  /// Turns a staged local `file:///.../index.js` address into its directory.
  /// Returns null for remote subscriptions so the normal md5/download path is
  /// untouched.
  String? _localBundleDir(String address) {
    final trimmed = address.trim();
    if (!trimmed.toLowerCase().startsWith('file:')) return null;
    try {
      final base = _stripMd5(trimmed);
      final path = Uri.parse(base).toFilePath();
      return path.isEmpty ? null : p.normalize(path);
    } on Object {
      return null;
    }
  }

  /// Fetches [url], trying the shared GitHub mirror list first when the address
  /// is a raw.githubusercontent.com/ file. `raw.githubusercontent.com` is
  /// routinely unreachable here while gh-proxy mirrors answer in ~2s, and
  /// every other GitHub download in the app already goes through [GitHubMirrors].
  /// The md5 check downstream guarantees a mirror cannot swap the bytes.
  /// Non-GitHub addresses (local servers, the Android emulator) are fetched
  /// exactly once, untouched.
  Future<_Bytes> _fetchBytes(String url) async {
    final candidates = _candidates(url);
    _Bytes? failure;
    for (var i = 0; i < candidates.length; i++) {
      // A mirror that hangs costs a third of the budget instead of a full
      // minute. The last candidate is the original address, which keeps the
      // long timeout: it is the one that has to carry when no mirror does.
      final isLast = i == candidates.length - 1;
      final result = await _fetchOne(
        candidates[i],
        timeout: Duration(seconds: isLast ? 60 : 20),
      );
      if (result.error == null) return result;
      failure = result;
    }
    return failure ?? const _Bytes(error: '没有可用的下载地址');
  }

  Future<_Bytes> _fetchOne(
    String url, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      final uri = normalizeUriHost(Uri.parse(url));
      final request = await _client.getUrl(uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        NetworkSettings.userAgent(
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) LaiCuiBa/0.1',
        ),
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        return _Bytes(error: 'HTTP ${response.statusCode}');
      }
      // BytesBuilder(copy: false) stores bytes densely (1 byte per element).
      // The old `List<int>` accumulated boxed JS numbers: at 32 MiB that is
      // 128+ MiB of pointers, which can OOM a low-memory TV before the
      // downloaded index.js even reaches disk.
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (bytes.length + chunk.length > _maxBytes) {
          return const _Bytes(
            error: '内容超过 ${_maxBytes ~/ (1024 * 1024)} MB',
          );
        }
        bytes.add(chunk);
      }
      return _Bytes(bytes: bytes.takeBytes());
    } on TimeoutException {
      return const _Bytes(error: '下载超时');
    } on SocketException catch (e) {
      return _Bytes(error: '连不上：${e.osError?.message ?? e.message}');
    } on Object catch (e) {
      return _Bytes(error: '下载失败：$e');
    }
  }

  Future<_Bytes> _fetchText(String url) async {
    final result = await _fetchBytes(url);
    if (result.error != null) return result;
    return _Bytes(text: utf8.decode(result.bytes!, allowMalformed: true).trim());
  }

  /// MD5 over the file bytes, hex-encoded (32 hex chars), matching the source's
  /// `.md5` checksum file. Streamed so checking a large cached bundle never
  /// copies it whole into memory.
  static Future<String> _md5Of(File file) async {
    final collector = _DigestCollector();
    final input = crypto.md5.startChunkedConversion(collector);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return collector.value.toString();
  }
}

class CatSitesResult {
  const CatSitesResult(this.sites, {this.note, this.error});

  final List<SiteInfo> sites;
  final String? note;
  final String? error;

  bool get ok => error == null && sites.isNotEmpty;
}

class BundleResult {
  const BundleResult(this.dir, {this.note, this.error});

  const BundleResult.failure(String message)
    : dir = '',
      note = null,
      error = message;

  final String dir;
  final String? note;
  final String? error;

  bool get ok => error == null && dir.isNotEmpty;
}

class _Bytes {
  const _Bytes({this.bytes, this.text, this.error});

  final List<int>? bytes;
  final String? text;
  final String? error;
}

class _DigestCollector implements Sink<crypto.Digest> {
  crypto.Digest? _value;

  crypto.Digest get value => _value!;

  @override
  void add(crypto.Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
