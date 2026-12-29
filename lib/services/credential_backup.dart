import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import '../core/app_info.dart';
import '../models/models.dart';
import 'webdav_sync.dart';

/// One source's mount credentials, keyed by the source's stable id.
@immutable
class CredentialBackupEntry {
  const CredentialBackupEntry({
    required this.sourceId,
    required this.name,
    required this.type,
    this.username = '',
    this.password = '',
    this.token = '',
    this.tokenUserId = '',
  });

  final String sourceId;
  final String name;
  final String type;
  final String username;
  final String password;
  final String token;
  final String tokenUserId;

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'name': name,
    'type': type,
    'username': username,
    'password': password,
    'token': token,
    'tokenUserId': tokenUserId,
  };

  static CredentialBackupEntry fromJson(Map<String, dynamic> json) =>
      CredentialBackupEntry(
        sourceId: json['sourceId'] is String ? json['sourceId'] as String : '',
        name: json['name'] is String ? json['name'] as String : '',
        type: json['type'] is String ? json['type'] as String : '',
        username: json['username'] is String ? json['username'] as String : '',
        password: json['password'] is String ? json['password'] as String : '',
        token: json['token'] is String ? json['token'] as String : '',
        tokenUserId:
            json['tokenUserId'] is String ? json['tokenUserId'] as String : '',
      );
}

/// Minimal store surface for applying restored credentials.
abstract class CredentialBackupStore {
  List<SourceInfo> get sources;

  /// 设置里的 TMDB API Key；只进加密凭据包，不进普通备份主包。
  String get tmdbApiKey;
  Future<void> applyCredentials(CredentialBackupEntry entry);
  Future<void> applyTmdbApiKey(String key);

  /// 豆瓣登录 Cookie；与 TMDB Key 一样只进加密凭据包。
  String get doubanCookie;
  Future<void> applyDoubanCookie(String cookie);
}

/// Error raised when the passphrase is wrong or the envelope was tampered with.
class CredentialDecryptException implements Exception {
  const CredentialDecryptException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Encrypted backup of WebDAV / Emby / Jellyfin mount credentials.
///
/// The envelope is AES-256-GCM with a random 16-byte salt and 12-byte nonce;
/// the key comes from PBKDF2-HMAC-SHA256 over the user's passphrase. When no
/// separate passphrase is configured, the WebDAV account password is used, so
/// two devices pointed at the same WebDAV share can decrypt each other's file
/// without managing another secret.
class CredentialBackup {
  const CredentialBackup._();

  static const fileName = 'lcb-credentials.json';
  static const kind = 'lcb-credentials-v1';
  static const iterations = 100000;
  static const _keyBytes = 32;
  static const _saltBytes = 16;
  static const _nonceBytes = 12;
  static const _tagBits = 128;

  /// Passphrase used to encrypt/decrypt credentials for [config].
  static String passphraseOf(WebDavSyncConfig config) =>
      config.credentialPassphrase.isNotEmpty
          ? config.credentialPassphrase
          : config.password;

  /// Collects every source that actually carries a mount credential.
  static List<CredentialBackupEntry> collect(List<SourceInfo> sources) => [
    for (final source in sources)
      if (source.username.isNotEmpty ||
          source.password.isNotEmpty ||
          source.token.isNotEmpty ||
          source.tokenUserId.isNotEmpty)
        CredentialBackupEntry(
          sourceId: source.id,
          name: source.name,
          type: source.type,
          username: source.username,
          password: source.password,
          token: source.token,
          tokenUserId: source.tokenUserId,
        ),
  ];

  /// Removes credentials from a bundle before uploading it, so enabling
  /// credential backup leaves only the encrypted copy on the server.
  /// 普通设置导出本来就去掉了 tmdbApiKey；这里再兜底清一次，避免旧包或调用方
  /// 自带 settings 把 Key、豆瓣 Cookie 漏进明文主备份。
  static Map<String, dynamic> stripCredentials(Map<String, dynamic> bundle) {
    final out = Map<String, dynamic>.from(bundle);
    final settings = out['settings'];
    if (settings is Map &&
        (settings.containsKey('tmdbApiKey') ||
            settings.containsKey('doubanCookie'))) {
      final clean = Map<String, dynamic>.from(settings)
        ..remove('tmdbApiKey')
        ..remove('doubanCookie');
      out['settings'] = clean;
    }
    final raw = out['sources'];
    if (raw is! List) return out;
    out['sources'] = [
      for (final item in raw)
        if (item is Map) ...[
          {
            ...Map<String, dynamic>.from(item),
            'username': '',
            'password': '',
            'token': '',
            'tokenUserId': '',
          },
        ],
    ];
    return out;
  }

  /// Encrypts [payload] into the JSON envelope stored on WebDAV.
  static String encrypt(Map<String, dynamic> payload, String passphrase) {
    if (passphrase.isEmpty) {
      throw const CredentialDecryptException('请先设置凭据备份密码');
    }
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(_saltBytes, (_) => random.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      List<int>.generate(_nonceBytes, (_) => random.nextInt(256)),
    );
    final key = _deriveKey(passphrase, salt);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(key), _tagBits, nonce, Uint8List(0)),
      );
    final encrypted = cipher.process(
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    return jsonEncode({
      'app': LcbAppInfo.name,
      'kind': kind,
      'cipher': 'aes-256-gcm',
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'payload': base64Encode(encrypted),
    });
  }

  /// Decrypts a JSON envelope produced by [encrypt].
  static Map<String, dynamic> decrypt(
    Object? rawEnvelope,
    String passphrase,
  ) {
    if (rawEnvelope is! Map) {
      throw const CredentialDecryptException('凭据备份文件格式不对');
    }
    final map = Map<String, dynamic>.from(rawEnvelope);
    if (map['kind'] != kind || map['cipher'] != 'aes-256-gcm') {
      throw const CredentialDecryptException('这不是凭据备份文件');
    }
    final iterations = map['iterations'] is int
        ? map['iterations'] as int
        : CredentialBackup.iterations;
    if (iterations < 1000 || iterations > 2000000) {
      throw const CredentialDecryptException('凭据备份文件的加密参数无效');
    }
    Uint8List salt;
    Uint8List nonce;
    Uint8List cipherText;
    try {
      salt = base64Decode(map['salt'] as String? ?? '');
      nonce = base64Decode(map['nonce'] as String? ?? '');
      cipherText = base64Decode(map['payload'] as String? ?? '');
    } on Object {
      throw const CredentialDecryptException('凭据备份文件已损坏');
    }
    if (salt.length != _saltBytes || nonce.length != _nonceBytes) {
      throw const CredentialDecryptException('凭据备份文件已损坏');
    }
    if (passphrase.isEmpty) {
      throw const CredentialDecryptException('请先设置凭据备份密码');
    }
    final key = _deriveKey(passphrase, salt, iterations: iterations);
    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(KeyParameter(key), _tagBits, nonce, Uint8List(0)),
        );
      final plain = utf8.decode(cipher.process(cipherText));
      final decoded = jsonDecode(plain);
      if (decoded is! Map) {
        throw const CredentialDecryptException('凭据备份文件内容不对');
      }
      return Map<String, dynamic>.from(decoded);
    } on CredentialDecryptException {
      rethrow;
    } on Object {
      throw const CredentialDecryptException('凭据备份密码不对或文件已损坏');
    }
  }

  static Uint8List _deriveKey(
    String passphrase,
    Uint8List salt, {
    int iterations = CredentialBackup.iterations,
  }) {
    final deriver = PBKDF2KeyDerivator(HMac.withDigest(SHA256Digest()))
      ..init(Pbkdf2Parameters(salt, iterations, _keyBytes));
    final key = Uint8List(_keyBytes);
    deriver.deriveKey(Uint8List.fromList(utf8.encode(passphrase)), 0, key, 0);
    return key;
  }

  /// Uploads the encrypted credentials file for [store].
  static Future<int> upload(
    CredentialBackupStore store,
    WebDavSyncConfig config,
    String passphrase,
  ) async {
    final entries = collect(store.sources);
    final tmdbKey = store.tmdbApiKey.trim();
    final doubanCookie = store.doubanCookie.trim();
    final payload = <String, dynamic>{
      'entries': [for (final entry in entries) entry.toJson()],
      if (tmdbKey.isNotEmpty) 'tmdbApiKey': tmdbKey,
      if (doubanCookie.isNotEmpty) 'doubanCookie': doubanCookie,
    };
    final envelope = encrypt(payload, passphrase);
    final client = WebDavSyncClient(config: config);
    try {
      await client.ensureFolder();
      await client.writeFile(fileName, utf8.encode(envelope));
      return entries.length +
          (tmdbKey.isNotEmpty ? 1 : 0) +
          (doubanCookie.isNotEmpty ? 1 : 0);
    } finally {
      client.close();
    }
  }

  /// Downloads, decrypts and applies credentials to matching source ids.
  /// Sources not present in the encrypted file are left untouched.
  static Future<int> restore(
    CredentialBackupStore store,
    WebDavSyncConfig config,
    String passphrase,
  ) async {
    final client = WebDavSyncClient(config: config);
    String envelope;
    try {
      envelope = utf8.decode(await client.readFile(fileName));
    } finally {
      client.close();
    }
    final payload = decrypt(jsonDecode(envelope), passphrase);
    final raw = payload['entries'];
    if (raw is! List) {
      throw const CredentialDecryptException('凭据备份文件里没有凭据条目');
    }
    var applied = 0;
    for (final item in raw) {
      if (item is! Map) continue;
      final entry = CredentialBackupEntry.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (entry.sourceId.isEmpty) continue;
      await store.applyCredentials(entry);
      applied++;
    }
    // 旧版凭据包没有 tmdbApiKey / doubanCookie 字段：缺省不动本机现有值。
    final tmdbKey = payload['tmdbApiKey'];
    if (tmdbKey is String && tmdbKey.trim().isNotEmpty) {
      await store.applyTmdbApiKey(tmdbKey.trim());
      applied++;
    }
    final cookie = payload['doubanCookie'];
    if (cookie is String && cookie.trim().isNotEmpty) {
      await store.applyDoubanCookie(cookie.trim());
      applied++;
    }
    return applied;
  }
}
