/// Single registry of GitHub URL-prefix mirrors and the user's chosen route.
///
/// These are *URL prefixes*, not HTTP proxy settings: callers prepend the
/// prefix to a public GitHub URL. Do not confuse them with [NetworkSettings]'s
/// user-configured proxy, which applies to every HttpClient request.
///
/// Measured 2026-12-21 from this machine:
///   - v4/v6/cdn.gh-proxy.org: API + raw + release assets all reachable, but
///     which one is fastest changes by network (v6 API 0.9s yet asset timeout,
///     cdn TLS failure, axisnow API timeout); hence the runtime speed probe.
///   - gh-proxy.org: API 200/3.8s, raw 0.8s, asset 5s -- reliable default.
///   - ghfast.top: API 403, raw 502, release 502 today; kept last for release
///     downloads only because it worked for release files in the past.
///   - direct GitHub: kept last for users who can reach it without a mirror.
/// gh-proxy.com was evaluated and rejected: it is the same service as
/// gh-proxy.org, so it adds no real redundancy. jsDelivr only serves repo
/// files (`@master/path`), not the Releases API or release assets.
library;

/// One built-in mirror prefix and which GitHub surfaces it can serve.
///
/// Capabilities describe the service, not its current health: a down mirror is
/// still marked capable so the probe can rank it again once it recovers.
class GitHubMirrorPreset {
  const GitHubMirrorPreset(
    this.prefix, {
    this.api = true,
    this.raw = true,
    this.release = true,
  });

  final String prefix;

  /// Whether `api.github.com` can be fetched through the prefix.
  final bool api;

  /// Whether `raw.githubusercontent.com` files can be fetched.
  final bool raw;

  /// Whether `github.com/.../releases/download/...` assets can be fetched.
  final bool release;

  /// Host part shown in the settings UI (e.g. `v4.gh-proxy.org`).
  String get label => GitHubMirrors.labelFor(prefix);
}

/// Prefixes that can serve GitHub release assets and raw files.
///
/// [GitHubMirrors.presets] is the built-in pool shown in settings. Order in the
/// pool is the fallback order when no speed probe has run yet; the active
/// preference is applied at runtime via [GitHubMirrors.apply].
class GitHubMirrors {
  GitHubMirrors._();

  /// Stored value meaning "let the speed probe pick the fastest mirror".
  static const auto = 'auto';

  static const primary = 'https://gh-proxy.org/';
  static const downloadOnly = 'https://ghfast.top/';

  /// Built-in prefix pool, in the order shown in settings before a probe.
  static const presets = <GitHubMirrorPreset>[
    GitHubMirrorPreset('https://v4.gh-proxy.org/'),
    GitHubMirrorPreset('https://v6.gh-proxy.org/'),
    GitHubMirrorPreset(primary),
    GitHubMirrorPreset('https://cdn.gh-proxy.org/'),
    // API was measured timing out at 12s; raw and assets still work.
    GitHubMirrorPreset('https://axisnow.gh-proxy.org/', api: false),
    // API 403 and raw 502; only release-file downloads are supported.
    GitHubMirrorPreset(downloadOnly, api: false, raw: false),
  ];

  static String _selection = auto;
  static String? _autoBest;

  /// User preference: [auto] or a normalized prefix.
  static String get selection => _selection;

  /// Prefix picked by the last speed probe while [selection] is [auto].
  static String? get autoBestPrefix => _autoBest;

  /// Applies the persisted preference (`auto` or a prefix). Called on startup
  /// and whenever settings change, like [NetworkSettings.apply].
  static void apply(String? setting) {
    final value = (setting ?? '').trim();
    if (value.isEmpty || value == auto) {
      _selection = auto;
      return;
    }
    _selection = normalizePrefix(value) ?? auto;
  }

  /// Records the winner of a speed probe. Ignored until the user picks auto.
  static void setAutoBest(String? prefix) {
    _autoBest = prefix == null ? null : normalizePrefix(prefix);
  }

  /// The prefix that should lead every candidate list right now.
  static String get effectivePrefix {
    if (_selection != auto) return _selection;
    return _autoBest ?? primary;
  }

  static GitHubMirrorPreset? presetFor(String prefix) {
    for (final preset in presets) {
      if (preset.prefix == prefix) return preset;
    }
    return null;
  }

  /// Host label for display; falls back to the raw string for odd input.
  static String labelFor(String prefix) {
    final uri = Uri.tryParse(prefix.trim());
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return prefix.trim();
  }

  /// Whether [setting] leaves the route to the speed probe.
  static bool isAuto(String? setting) {
    final value = (setting ?? '').trim();
    return value.isEmpty || value == auto;
  }

  /// Text for the settings row value, e.g. `自动（v6.gh-proxy.org）`.
  static String describeSelection(String? setting) {
    final value = (setting ?? '').trim();
    if (isAuto(value)) {
      final best = _autoBest;
      return best == null ? '自动' : '自动（${labelFor(best)}）';
    }
    return labelFor(normalizePrefix(value) ?? value);
  }

  /// Normalizes a user-entered mirror prefix.
  ///
  /// Missing scheme defaults to https, a trailing slash is required so the
  /// upstream URL can simply be appended. Query/fragment/relative input is
  /// rejected (returns null) so a typo can never produce a broken URL.
  static String? normalizePrefix(String? input) {
    var text = (input ?? '').trim();
    if (text.isEmpty || text == auto) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      return null;
    }
    if (!text.endsWith('/')) text = '$text/';
    return text;
  }

  /// True when [url] already carries a known built-in or selected prefix.
  static bool isMirroredUrl(String url) {
    for (final preset in presets) {
      if (url.startsWith(preset.prefix)) return true;
    }
    if (_selection != auto && url.startsWith(_selection)) return true;
    final best = _autoBest;
    if (best != null && url.startsWith(best)) return true;
    return false;
  }

  /// Prefixes that can serve release assets, preferred first, end with none
  /// (the direct URL is appended by [downloadUrls]).
  static List<String> _releasePrefixes() {
    final result = <String>[];
    void add(String prefix) {
      if (prefix.isNotEmpty && !result.contains(prefix)) result.add(prefix);
    }

    final preferred = effectivePrefix;
    final preset = presetFor(preferred);
    // A custom prefix is assumed to serve release assets; a built-in one is
    // included only when marked capable.
    if (preset == null || preset.release) add(preferred);
    for (final item in presets) {
      if (item.release) add(item.prefix);
    }
    return result;
  }

  /// Prefixes that can serve raw documents, preferred first.
  static List<String> _rawPrefixes() {
    final result = <String>[];
    void add(String prefix) {
      if (prefix.isNotEmpty && !result.contains(prefix)) result.add(prefix);
    }

    final preferred = effectivePrefix;
    final preset = presetFor(preferred);
    if (preset == null || preset.raw) add(preferred);
    for (final item in presets) {
      if (item.raw) add(item.prefix);
    }
    return result;
  }

  /// Candidate URLs for a public GitHub download, fastest/most reliable first.
  ///
  /// Mirrors are only prefixes: every candidate still points at the same
  /// upstream URL, so callers can hash-verify the bytes (Node installs do).
  /// The selected (or probe-best) prefix leads; the rest stay as fallbacks and
  /// the direct URL is always last.
  static List<String> downloadUrls(String upstream) => [
    for (final prefix in _releasePrefixes()) '$prefix$upstream',
    upstream,
  ];

  /// Candidate endpoints for the GitHub Releases API.
  ///
  /// Only prefixes marked api-capable are included (ghfast returns 403 and
  /// axisnow timed out); a custom prefix is unknown so it is tried first and
  /// falls through on failure. Direct GitHub is always the last resort.
  static List<Uri> apiEndpoints(String upstream) {
    final endpoints = <Uri>[];
    void add(String prefix) {
      final uri = Uri.parse('$prefix$upstream');
      if (!endpoints.contains(uri)) endpoints.add(uri);
    }

    final preferred = effectivePrefix;
    final preset = presetFor(preferred);
    if (preset == null || preset.api) add(preferred);
    for (final item in presets) {
      if (item.api) add(item.prefix);
    }
    final direct = Uri.parse(upstream);
    if (!endpoints.contains(direct)) endpoints.add(direct);
    return endpoints;
  }

  /// True for hosts whose raw files are commonly blocked here.
  ///
  /// Kept here rather than in the callers so no business code has to spell out
  /// a mirror or a GitHub hostname.
  static bool isGithubFile(String url) {
    final text = url.trimLeft().toLowerCase();
    return text.startsWith('https://raw.githubusercontent.com/') ||
        text.startsWith('https://github.com/');
  }

  /// Candidate URLs for a plain-text document (M3U / TXT / config).
  ///
  /// GitHub files go through the raw-capable mirror list; every other address
  /// is tried exactly once so a local HTTP server is not sent through a public
  /// proxy.
  static List<String> documentUrls(String upstream) => isGithubFile(upstream)
      ? [for (final prefix in _rawPrefixes()) '$prefix$upstream', upstream]
      : [upstream];

  /// One accelerated URL for surfaces that open a link instead of downloading
  /// bytes themselves (e.g. 下载更新 in the update dialog).
  ///
  /// Only GitHub-owned hosts are rewritten. An already-proxied URL is returned
  /// as-is, making this idempotent, and non-GitHub links are left untouched.
  static String accelerated(String url) {
    if (isMirroredUrl(url)) return url;
    if (url.startsWith('https://github.com/') ||
        url.startsWith('https://objects.githubusercontent.com/') ||
        url.startsWith('https://raw.githubusercontent.com/')) {
      return '$effectivePrefix$url';
    }
    return url;
  }

  /// Accelerated URL for a file served from a GitHub Pages site.
  ///
  /// Our mirrors cannot proxy `*.github.io` (measured: gh-proxy 404, ghfast
  /// 403), but Pages publishes the very same bytes from the repository. Rewrite
  /// `https://user.github.io/repo/path` to that repo's raw URL and accelerate
  /// it, so single-URL surfaces (e.g. Image.network) get a usable copy.
  ///
  /// Non-Pages URLs are only passed through [accelerated], and an already
  /// proxied URL is left alone.
  static String githubPagesAsset(String url, {String branch = 'main'}) {
    if (isMirroredUrl(url)) return url;
    final match = RegExp(
      r'^https://([A-Za-z0-9-]+)\.github\.io/([^/]+)/(.+)$',
    ).firstMatch(url);
    if (match == null) return accelerated(url);
    final raw =
        'https://raw.githubusercontent.com/${match.group(1)}/${match.group(2)}/$branch/${match.group(3)}';
    return accelerated(raw);
  }

  /// Resets runtime selection for tests.
  static void resetForTest() {
    _selection = auto;
    _autoBest = null;
  }
}
