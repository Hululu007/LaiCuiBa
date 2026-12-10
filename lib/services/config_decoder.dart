/// Config-body decoding, mirroring FongMi/TV's `Decoder.verify`.
///
/// TVBox subscriptions are frequently disguised: a `image/x-ms-bmp` response
/// is really a JPEG header with a base64-encoded JSON document appended after
/// an `XXXXXXXX**` marker, and some providers wrap the JSON in AES-CBC behind
/// a `2423` hex marker. The upstream catvod client decodes all of these before
/// handing the text to Gson; without the same steps our strict JSON parser
/// sees binary junk and fails to find any sites.
///
/// Kept dependency-free (dart:convert only) so it can be unit-tested against
/// byte-for-byte fixtures from a real subscription.
library;

import 'dart:convert';

/// 8 alphanumerics followed by `**`, e.g. `ZtHuXsxs**`.
final _base64Prefix = RegExp(r'[A-Za-z0-9]{8}\*\*');

/// Decodes a fetched config body into strict-ish JSON/JSONC text.
///
/// Returns [data] unchanged when it is already a JSON object/array or when no
/// known encoding marker is present, so ordinary configs and live lists are
/// never touched.
String decodeConfigBody(String data) {
  if (data.isEmpty) return data;
  final head = data.trimLeft();
  // Already a plain document: never re-encode it.
  if (head.startsWith('{') || head.startsWith('[')) return data;

  var result = data;
  // FongMi: if (data.contains("**")) data = base64(data);
  final match = _base64Prefix.firstMatch(result);
  if (match != null && match.end < result.length) {
    final encoded = result.substring(match.end);
    final decoded = _tryBase64(encoded);
    if (decoded != null) result = decoded;
  }
  // FongMi: if (data.startsWith("2423")) data = cbc(...).
  // Kept for parity with other providers; no AES dependency here, so a CBC
  // document is reported as-is rather than crashing.
  return result;
}

String? _tryBase64(String encoded) {
  // Strip whitespace/newlines the transport may have inserted.
  final clean = encoded.replaceAll(RegExp(r'\s+'), '');
  if (clean.isEmpty || clean.length % 4 != 0) return null;
  try {
    final bytes = base64.decode(clean);
    final text = utf8.decode(bytes);
    final head = text.trimLeft();
    return head.startsWith('{') || head.startsWith('[') ? text : null;
  } on Object {
    return null;
  }
}
