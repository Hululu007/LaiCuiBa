import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'idna_host.dart' show normalizeUriHost;
import 'source_import.dart' show appDataDirectory;

final Dio _dio = Dio(BaseOptions(
  responseType: ResponseType.bytes,
  connectTimeout: const Duration(seconds: 15),
  receiveTimeout: const Duration(seconds: 20),
));

/// 中文域名（如 `https://hb.小虎斑.site/...`）必须先转 punycode 再交给 dio，
/// 否则 Dart 会把 host 里的 `%E5...` 当成 IPv6 link-local zone id 抛
/// FormatException。复用配置拉取那条链路已有的 IDNA 规范化。
Uri coverUri(String url) => normalizeUriHost(Uri.parse(url));

/// 把封面地址规范成可请求的 [Uri]；明显取不到的地址返回 null。
///
/// 源站数据里偶尔混进 `https://www..com#err...` 这类空标签主机名：
/// [Uri.parse] 会放行，但 DNS 必然失败，既占住串行下载队列又刷出整段
/// DioException。这里在入队前直接挡掉。
Uri? fetchableCoverUri(String url) {
  final Uri parsed;
  try {
    parsed = Uri.parse(url);
  } on FormatException {
    return null;
  }
  if (parsed.scheme != 'http' && parsed.scheme != 'https') return null;
  if (!parsed.hasAuthority || parsed.host.isEmpty) return null;
  final Uri normalized;
  try {
    normalized = normalizeUriHost(parsed);
  } on Object {
    return null;
  }
  final host = normalized.host;
  if (host.isEmpty || host.contains('%') || host.contains(' ')) return null;
  // 结尾的点是合法的绝对域名写法（example.com.），其余空标签都不合法。
  final bare = host.endsWith('.') ? host.substring(0, host.length - 1) : host;
  if (bare.isEmpty) return null;
  if (bare.split('.').any((label) => label.isEmpty)) return null;
  return normalized;
}

Future<List<int>?> _dioFetch(String url, Map<String, String> headers) async {
  final response = await _dio.getUri<List<int>>(
    coverUri(url),
    options: Options(headers: headers),
  );
  if (response.statusCode != 200) return null;
  return response.data;
}

/// 网络海报的磁盘缓存，落盘布局对齐原版的 `libCachedImageData`。
///
/// 原版在数据根保留两份索引：
///   - `libCachedImageData.json`：普通来源的封面；
///   - `tmdbImages.json`：`image.tmdb.org` 的 TMDB 图片。
/// 每份索引是条目数组，字段依次为 `url`、`key`、`relativePath`、`eTag`、
/// `validTill`、`touched`、`length`、`_id`；实体文件按 `relativePath` 存在
/// 系统临时目录下同名子目录（`libCachedImageData/`、`tmdbImages/`）里。
///
/// 实体放在系统临时目录时用的是应用专属子目录：同一台机器上原版也在用临时
/// 目录下那两个同名目录，直接共用会互相清掉或把对方的文件算进占用。
///
/// 豆瓣海报不带来源页与浏览器标识会直接返回 418（单发也如此，补上
/// `Referer: https://movie.douban.com/` 与浏览器 User-Agent 即 200），
/// 连续高频请求还会触发限速。原版把每张图下载一次落到磁盘缓存、之后只读
/// 本地，所以既带对了头也不会在短时间内向豆瓣连发。
///
/// 所以这里保留两件保证，缺一不可：
///   1. 每个 URL 只下载一次并落盘，后续命中的都是本地文件；
///   2. 全局串行下载队列 + in-flight 去重，任意时刻只放一个请求出去，且同一
///      URL 的并发调用共享同一个 Future，避免同一张图被重复请求。
///
/// 只缓存成功（200 且有 body）的响应；失败不写索引，下一次仍可重试。
typedef CoverFetcher = Future<List<int>?> Function(
  String url,
  Map<String, String> headers,
);

/// 索引里的一条图片缓存记录。
class _CacheEntry {
  _CacheEntry({
    required this.url,
    required this.key,
    required this.relativePath,
    required this.eTag,
    required this.validTill,
    required this.touched,
    required this.length,
    required this.id,
  });

  final String url;
  final String key;
  final String relativePath;
  final String? eTag;
  final int validTill;
  final int touched;
  final int length;
  final int id;

  Map<String, Object?> toJson() => {
        'url': url,
        'key': key,
        'relativePath': relativePath,
        'eTag': eTag,
        'validTill': validTill,
        'touched': touched,
        'length': length,
        '_id': id,
      };

  static _CacheEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    final relative = raw['relativePath'];
    if (url is! String || url.isEmpty) return null;
    if (relative is! String || relative.isEmpty) return null;
    // 索引文件可被手工改坏：relativePath 只能是普通文件名，不能指到目录外。
    if (relative.contains('/') ||
        relative.contains('\\') ||
        relative.contains('..')) {
      return null;
    }
    int intOf(Object? value) => value is num ? value.toInt() : 0;
    final key = raw['key'];
    final eTag = raw['eTag'];
    return _CacheEntry(
      url: url,
      key: key is String && key.isNotEmpty ? key : url,
      relativePath: relative,
      eTag: eTag is String ? eTag : null,
      validTill: intOf(raw['validTill']),
      touched: intOf(raw['touched']),
      length: intOf(raw['length']),
      id: intOf(raw['_id']),
    );
  }
}

/// 一份索引（普通封面 / TMDB 图片）在内存里的副本。
class _CacheBucket {
  _CacheBucket({required this.tmdb, required this.entries}) {
    var maxId = 0;
    for (final entry in entries) {
      if (entry.id > maxId) maxId = entry.id;
    }
    _nextId = maxId + 1;
  }

  final bool tmdb;
  final List<_CacheEntry> entries;
  late int _nextId;

  int takeId() => _nextId++;

  _CacheEntry? find(String url) {
    for (final entry in entries) {
      if (entry.url == url) return entry;
    }
    return null;
  }

  /// 同一 URL 只留一条：返回被替换的旧条目，供调用方删掉旧实体。
  _CacheEntry? put(_CacheEntry entry) {
    final old = remove(entry.url);
    entries.add(entry);
    return old;
  }

  _CacheEntry? remove(String url) {
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].url == url) return entries.removeAt(i);
    }
    return null;
  }
}

class ImageDiskCache {
  ImageDiskCache({
    this.dataRootOverride,
    this.tempRootOverride,
    CoverFetcher? fetcher,
    Duration? gapOverride,
  })  : _fetch = fetcher ?? _dioFetch,
        gap = gapOverride ?? (fetcher == null ? downloadGap : Duration.zero);

  /// 测试接缝：默认走 dio，测试可注入假下载器而不碰真实网络。
  final CoverFetcher _fetch;

  static ImageDiskCache? _instance;
  static ImageDiskCache get instance {
    final existing = _instance;
    if (existing != null) return existing;
    final fetcher = testFetcher;
    if (Platform.environment['FLUTTER_TEST'] == 'true' && fetcher == null) {
      // 测试套件会渲染带真实封面地址的页面；默认实例既不联网也不读写用户
      // 数据根，否则测试进程会把临时图片写进用户真实目录。
      final scratch = Directory(
        p.join(Directory.systemTemp.path, 'lcb_test_image_cache_disabled'),
      );
      return _instance = ImageDiskCache(
        fetcher: (_, _) async => null,
        dataRootOverride: scratch,
        tempRootOverride: scratch,
      );
    }
    return _instance = ImageDiskCache(fetcher: fetcher);
  }

  /// Widget 测试接缝：PosterArt 走全局 instance，测试注入假下载器后才不会
  /// 让真实 dio 请求留下 pending timer。
  @visibleForTesting
  static CoverFetcher? testFetcher;

  /// 测试间重置单例，让新的 fetcher/目录接缝立即生效。
  @visibleForTesting
  static void resetForTesting() => _instance = null;

  /// 测试接缝：与 TmdbCache / ShortDramaPreloader 同一模式。
  static Directory? testDataRoot;
  static Directory? testTempRoot;
  final Directory? dataRootOverride;
  final Directory? tempRootOverride;

  static const libIndexName = 'libCachedImageData.json';
  static const tmdbIndexName = 'tmdbImages.json';
  static const libFolderName = 'libCachedImageData';
  static const tmdbFolderName = 'tmdbImages';

  /// 原版条目的有效期来自响应缓存策略（从两天到一年都有）；我们只拿到字节、
  /// 没有响应头，统一给一年，与 TMDB / 豆瓣那批长期封面的有效期一致。
  static const validFor = Duration(days: 365);

  /// 数据根：两份索引文件所在目录。
  Directory get dataRoot =>
      dataRootOverride ?? testDataRoot ?? appDataDirectory();

  /// 系统临时目录根；实体文件落在其下的应用专属子目录。
  Directory get tempRoot =>
      tempRootOverride ?? testTempRoot ?? Directory.systemTemp;

  /// 豆瓣按短时请求次数风控 Dart 客户端：实测 dio 串行且每张间隔 ≥200ms 时
  /// 20 张里 19 张成功，无间隔连发则全 418。所以队列里每次下载后留一个间隔。
  static const downloadGap = Duration(milliseconds: 220);

  /// 测试用假下载器时不必节流，避免 widget 测试留下 220ms pending timer。
  final Duration gap;

  final Map<String, Future<File?>> _inFlight = {};
  final Map<bool, _CacheBucket> _buckets = {};
  Future<void> _tail = Future.value();

  /// TMDB 图片按 URL 主机路由到 tmdbImages，其余进 libCachedImageData。
  static bool _isTmdbUrl(String url) {
    try {
      return Uri.parse(url).host.toLowerCase() == 'image.tmdb.org';
    } on Object {
      return false;
    }
  }

  File _indexFile(bool tmdb) => File(p.join(
      dataRoot.path, tmdb ? tmdbIndexName : libIndexName));

  Directory _entityDirectory(bool tmdb) => Directory(p.join(
        tempRoot.path,
        'LaiCuiBa',
        tmdb ? tmdbFolderName : libFolderName,
      ));

  File _entityFile(bool tmdb, String relativePath) =>
      File(p.join(_entityDirectory(tmdb).path, relativePath));

  _CacheBucket _bucketFor(String url) => _bucket(_isTmdbUrl(url));

  _CacheBucket _bucket(bool tmdb) =>
      _buckets[tmdb] ??= _loadBucket(tmdb);

  _CacheBucket _loadBucket(bool tmdb) {
    final entries = <_CacheEntry>[];
    final file = _indexFile(tmdb);
    if (file.existsSync()) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is List) {
          for (final raw in decoded) {
            final entry = _CacheEntry.tryParse(raw);
            if (entry != null) entries.add(entry);
          }
        }
      } on Object {
        // 索引损坏按空处理：缓存没了重新下，不阻塞看图。
      }
    }
    return _CacheBucket(tmdb: tmdb, entries: entries);
  }

  void _saveBucket(_CacheBucket bucket) {
    try {
      if (!dataRoot.existsSync()) {
        dataRoot.createSync(recursive: true);
      }
      final file = _indexFile(bucket.tmdb);
      final payload = jsonEncode([for (final e in bucket.entries) e.toJson()]);
      final tmp = File('${file.path}.tmp-$pid');
      tmp.writeAsStringSync(payload, flush: true);
      tmp.renameSync(file.path);
    } on Object catch (e) {
      debugPrint('LcbImageCache index save failed: $e');
    }
  }

  void _deleteEntityQuietly(bool tmdb, String relativePath) {
    try {
      final file = _entityFile(tmdb, relativePath);
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // 删不掉的这次跳过。
    }
  }

  /// 取一张图：命中索引且实体文件仍在、未过期就直接返回文件；否则排队下载
  /// 一次并落盘。任何失败都返回 null（由调用方画占位图），不抛给 UI。
  Future<File?> get(String url, Map<String, String> headers) {
    if (fetchableCoverUri(url) == null) return Future.value(null);
    final hit = _inFlight[url];
    if (hit != null) return hit;

    final bucket = _bucketFor(url);
    final existing = bucket.find(url);
    if (existing != null) {
      final file = _entityFile(bucket.tmdb, existing.relativePath);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (file.existsSync() && now < existing.validTill) {
        return Future.value(file);
      }
      // 过期或实体文件被清掉了：丢掉旧索引，重新走下载。
      bucket.remove(url);
      if (existing.validTill <= now) {
        _deleteEntityQuietly(bucket.tmdb, existing.relativePath);
      }
      _saveBucket(bucket);
    }

    final task = _enqueue(url, headers);
    _inFlight[url] = task;
    task.whenComplete(() => _inFlight.remove(url));
    return task;
  }

  /// 串行下载：把这次下载接在上一次之后，保证任意时刻只有一个网络请求。
  Future<File?> _enqueue(String url, Map<String, String> headers) {
    final next = _tail.then((_) => _download(url, headers));
    // 队列不能被一次失败打断：无论成功失败都把尾巴续上，并留出发图片间隔。
    _tail = next
        .then(
          (_) => gap == Duration.zero ? null : Future<void>.delayed(gap),
          onError: (_) {},
        )
        .then((_) {}, onError: (_) {});
    return next;
  }

  Future<File?> _download(String url, Map<String, String> headers) async {
    final bucket = _bucketFor(url);
    // 排队期间可能已被另一次同键请求落盘，复查一次。
    final existing = bucket.find(url);
    if (existing != null) {
      final file = _entityFile(bucket.tmdb, existing.relativePath);
      if (file.existsSync()) return file;
    }
    try {
      final bytes = await _fetchWithRetry(url, headers);
      if (bytes == null || bytes.isEmpty) {
        debugPrint('LcbImageCache skip $url');
        return null;
      }
      final directory = _entityDirectory(bucket.tmdb);
      if (!directory.existsSync()) {
        await directory.create(recursive: true);
      }
      final relativePath = _newRelativePath(url);
      final file = File(p.join(directory.path, relativePath));
      await file.writeAsBytes(bytes, flush: true);

      final touched = DateTime.now().millisecondsSinceEpoch;
      final entry = _CacheEntry(
        url: url,
        key: url,
        relativePath: relativePath,
        eTag: null,
        validTill: touched + validFor.inMilliseconds,
        touched: touched,
        length: bytes.length,
        id: bucket.takeId(),
      );
      final replaced = bucket.put(entry);
      if (replaced != null) {
        _deleteEntityQuietly(bucket.tmdb, replaced.relativePath);
      }
      _saveBucket(bucket);
      return file;
    } on Object catch (e) {
      debugPrint('LcbImageCache error $url: ${_fetchErrorSummary(e)}');
      return null;
    }
  }

  /// 本地源（如猫源）刚被拉起时，封面请求可能先收到一次「连接被拒」；
  /// 对这类瞬时网络错误静默重试几次，否则封面会一直停在占位胶片图标。
  Future<List<int>?> _fetchWithRetry(
    String url,
    Map<String, String> headers,
  ) async {
    const delays = [Duration(milliseconds: 800), Duration(milliseconds: 1600)];
    for (var attempt = 0; ; attempt++) {
      try {
        return await _fetch(url, headers);
      } on Object catch (error) {
        final transient = _isTransientFetchError(error);
        if (!transient || attempt >= delays.length) rethrow;
        await Future<void>.delayed(delays[attempt]);
      }
    }
  }

  static bool _isTransientFetchError(Object error) {
    if (error is DioException) {
      return switch (error.type) {
        DioExceptionType.connectionError ||
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout => true,
        _ => false,
      };
    }
    return error is SocketException;
  }

  /// 只留一行可读摘要，避免 DioException 把整段嵌套异常刷进日志。
  static String _fetchErrorSummary(Object error) {
    if (error is DioException) {
      final detail = error.error ?? error.message;
      return '${error.type.name}: $detail';
    }
    return '$error';
  }

  /// 相对路径沿用原版的 UUID 文件名：随机 UUID + 原 URL 的扩展名。
  static String _newRelativePath(String url) {
    var extension = '.img';
    try {
      final name = p.posix.basename(Uri.parse(url).path).toLowerCase();
      final dot = name.lastIndexOf('.');
      if (dot > 0 && dot < name.length - 1) {
        final candidate = name.substring(dot);
        if (RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(candidate)) {
          extension = candidate;
        }
      }
    } on Object {
      // 解析不了 URL 就用通用扩展名。
    }
    return '${_uuidV4()}$extension';
  }

  static String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  /// 命中数（按索引里实体文件仍在的条目统计），供设置页显示真实缓存占用。
  ({int files, int bytes}) stats() {
    var files = 0;
    var bytes = 0;
    for (final tmdb in [false, true]) {
      for (final entry in _bucket(tmdb).entries) {
        try {
          final file = _entityFile(tmdb, entry.relativePath);
          if (!file.existsSync()) continue;
          bytes += file.lengthSync();
          files++;
        } on Object {
          // 文件在读取期间被删除：跳过这一份。
        }
      }
    }
    return (files: files, bytes: bytes);
  }

  /// 清空两份索引与对应实体文件；返回清掉的文件数。内存里的 in-flight 请求
  /// 不取消，它们写回时若索引已被清空，下次 get 会重新下载。
  int clear() {
    final before = stats().files;
    for (final tmdb in [false, true]) {
      final bucket = _bucket(tmdb);
      final hadEntries = bucket.entries.isNotEmpty;
      for (final entry in List.of(bucket.entries)) {
        _deleteEntityQuietly(tmdb, entry.relativePath);
      }
      bucket.entries.clear();
      // 本来就没有条目、索引文件也不存在时不落盘，避免无端在数据根建空文件。
      if (hadEntries || _indexFile(tmdb).existsSync()) {
        _saveBucket(bucket);
      }
    }
    return before;
  }

  /// 测试与外部诊断用：某份索引文件路径。
  @visibleForTesting
  String indexFilePath({required bool tmdb}) => _indexFile(tmdb).path;

  /// 测试与外部诊断用：某份索引实体目录路径。
  @visibleForTesting
  String entityDirectoryPath({required bool tmdb}) =>
      _entityDirectory(tmdb).path;
}

/// 旧版把网络海报缓存在数据根 `image_cache/<md5>.img`。对齐原版布局后数据根
/// 只保留两份索引、实体放到系统临时目录；旧 `.img` 没有反推 URL 的信息，只能
/// 整体丢弃（缓存丢了会重新下载）。返回是否真的删掉了旧目录。
bool migrateLegacyImageCache({Directory? dataRootOverride}) {
  final root = dataRootOverride ?? appDataDirectory();
  final legacy = Directory(p.join(root.path, 'image_cache'));
  if (!legacy.existsSync()) return false;
  try {
    legacy.deleteSync(recursive: true);
    return true;
  } on Object catch (e) {
    debugPrint('LcbImageCache legacy cleanup failed: $e');
    return false;
  }
}
