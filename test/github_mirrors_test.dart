import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/github_mirrors.dart';

void main() {
  const upstream =
      'https://github.com/zhujinrun/LaiCuiBa/releases/download/v1/a.apk';
  const raw = 'https://raw.githubusercontent.com/YueChan/Live/main/list.m3u';
  const api = 'https://api.github.com/repos/zhujinrun/LaiCuiBa/releases/latest';

  setUp(GitHubMirrors.resetForTest);
  tearDown(GitHubMirrors.resetForTest);

  test('默认下载候选：默认镜像领跑，其余内置兜底，直连最后', () {
    final urls = GitHubMirrors.downloadUrls(upstream);
    expect(urls, [
      '${GitHubMirrors.primary}$upstream',
      'https://v4.gh-proxy.org/$upstream',
      'https://v6.gh-proxy.org/$upstream',
      'https://cdn.gh-proxy.org/$upstream',
      'https://axisnow.gh-proxy.org/$upstream',
      '${GitHubMirrors.downloadOnly}$upstream',
      upstream,
    ]);
    for (final url in urls) {
      expect(url, endsWith('/releases/download/v1/a.apk'));
    }
  });

  test('API 端点排除 ghfast 与 axisnow，直连兜底', () {
    final endpoints = GitHubMirrors.apiEndpoints(api);
    final texts = endpoints.map((uri) => uri.toString()).toList();
    expect(texts.first, '${GitHubMirrors.primary}$api');
    expect(texts.last, api);
    expect(texts, isNot(contains(contains(GitHubMirrors.downloadOnly))));
    expect(texts, isNot(contains(contains('axisnow'))));
    expect(texts, contains('https://v4.gh-proxy.org/$api'));
    expect(texts, contains('https://v6.gh-proxy.org/$api'));
    expect(texts, contains('https://cdn.gh-proxy.org/$api'));
  });

  test('文档候选只用支持 raw 的镜像，非 GitHub 地址原样单次尝试', () {
    final urls = GitHubMirrors.documentUrls(raw);
    expect(urls.first, '${GitHubMirrors.primary}$raw');
    expect(urls.last, raw);
    expect(urls.join(), isNot(contains(GitHubMirrors.downloadOnly)));
    expect(urls, contains('https://axisnow.gh-proxy.org/$raw'));
    expect(GitHubMirrors.documentUrls('http://127.0.0.1:8080/list.m3u'), [
      'http://127.0.0.1:8080/list.m3u',
    ]);
  });

  test('GitHub Pages 文件改写为镜像的 raw 路径，已镜像地址保持幂等', () {
    const page =
        'https://9mousaa.github.io/BetterFormatter/assets/badges/modern/resolution/4k.png';
    const toRaw =
        'https://raw.githubusercontent.com/9mousaa/BetterFormatter/main/assets/badges/modern/resolution/4k.png';
    expect(
      GitHubMirrors.githubPagesAsset(page),
      '${GitHubMirrors.primary}$toRaw',
    );
    // 已带任意内置前缀的地址不再叠加。
    final proxied = GitHubMirrors.githubPagesAsset(page);
    expect(GitHubMirrors.githubPagesAsset(proxied), proxied);
    expect(
      GitHubMirrors.githubPagesAsset('https://v4.gh-proxy.org/$toRaw'),
      'https://v4.gh-proxy.org/$toRaw',
    );
    expect(
      GitHubMirrors.githubPagesAsset(upstream),
      '${GitHubMirrors.primary}$upstream',
    );
  });

  test('accelerated 只改写 GitHub 域名且幂等', () {
    expect(
      GitHubMirrors.accelerated(upstream),
      '${GitHubMirrors.primary}$upstream',
    );
    expect(
      GitHubMirrors.accelerated(
        'https://raw.githubusercontent.com/o/r/main/a.js',
      ),
      '${GitHubMirrors.primary}https://raw.githubusercontent.com/o/r/main/a.js',
    );
    expect(
      GitHubMirrors.accelerated('https://example.test/a.apk'),
      'https://example.test/a.apk',
    );
    expect(
      GitHubMirrors.accelerated('${GitHubMirrors.primary}$upstream'),
      '${GitHubMirrors.primary}$upstream',
    );
    expect(
      GitHubMirrors.accelerated('https://v6.gh-proxy.org/$upstream'),
      'https://v6.gh-proxy.org/$upstream',
    );
  });

  test('选择内置镜像后，它是下载/API/加速的首选且不重复', () {
    GitHubMirrors.apply('https://v6.gh-proxy.org/');
    final downloads = GitHubMirrors.downloadUrls(upstream);
    expect(downloads.first, 'https://v6.gh-proxy.org/$upstream');
    expect(
      downloads.where((u) => u == 'https://v6.gh-proxy.org/$upstream'),
      hasLength(1),
    );
    expect(downloads.last, upstream);
    expect(
      GitHubMirrors.apiEndpoints(api).first.toString(),
      'https://v6.gh-proxy.org/$api',
    );
    expect(
      GitHubMirrors.accelerated(upstream),
      'https://v6.gh-proxy.org/$upstream',
    );
    expect(GitHubMirrors.effectivePrefix, 'https://v6.gh-proxy.org/');
  });

  test('选择 ghfast 时 API 不把它排在第一', () {
    GitHubMirrors.apply(GitHubMirrors.downloadOnly);
    final texts = GitHubMirrors.apiEndpoints(
      api,
    ).map((uri) => uri.toString()).toList();
    expect(texts, isNot(contains(contains(GitHubMirrors.downloadOnly))));
    expect(texts.last, api);
    expect(
      GitHubMirrors.downloadUrls(upstream).first,
      '${GitHubMirrors.downloadOnly}$upstream',
    );
  });

  test('自定义前缀会被规范化并排在首位，其余候选保留', () {
    GitHubMirrors.apply('my-mirror.example.com');
    expect(GitHubMirrors.selection, 'https://my-mirror.example.com/');
    final downloads = GitHubMirrors.downloadUrls(upstream);
    expect(downloads.first, 'https://my-mirror.example.com/$upstream');
    expect(downloads.last, upstream);
    // 内置镜像仍作为回退留在列表里。
    expect(downloads, contains('${GitHubMirrors.primary}$upstream'));
    final endpoints = GitHubMirrors.apiEndpoints(
      api,
    ).map((uri) => uri.toString()).toList();
    expect(endpoints.first, 'https://my-mirror.example.com/$api');
    expect(endpoints.last, api);
    expect(
      GitHubMirrors.accelerated(upstream),
      'https://my-mirror.example.com/$upstream',
    );
    expect(
      GitHubMirrors.describeSelection('my-mirror.example.com'),
      'my-mirror.example.com',
    );
  });

  test('normalizePrefix 的合法与非法输入', () {
    expect(
      GitHubMirrors.normalizePrefix('https://a.example/'),
      'https://a.example/',
    );
    expect(GitHubMirrors.normalizePrefix(' a.example '), 'https://a.example/');
    expect(
      GitHubMirrors.normalizePrefix('http://127.0.0.1:8080'),
      'http://127.0.0.1:8080/',
    );
    expect(GitHubMirrors.normalizePrefix('auto'), isNull);
    expect(GitHubMirrors.normalizePrefix(''), isNull);
    expect(GitHubMirrors.normalizePrefix('ftp://a.example/'), isNull);
    expect(GitHubMirrors.normalizePrefix('https://a.example/?x=1'), isNull);
    expect(GitHubMirrors.normalizePrefix('https://a.example/#frag'), isNull);
  });

  test('非法设置值回退到自动', () {
    GitHubMirrors.apply('ftp://bad/');
    expect(GitHubMirrors.selection, GitHubMirrors.auto);
    expect(
      GitHubMirrors.downloadUrls(upstream).first,
      '${GitHubMirrors.primary}$upstream',
    );
  });

  test('自动模式使用测速第一名，手动选择优先于测速结果', () {
    GitHubMirrors.setAutoBest('https://cdn.gh-proxy.org/');
    expect(GitHubMirrors.effectivePrefix, 'https://cdn.gh-proxy.org/');
    expect(
      GitHubMirrors.downloadUrls(upstream).first,
      'https://cdn.gh-proxy.org/$upstream',
    );
    expect(
      GitHubMirrors.describeSelection(GitHubMirrors.auto),
      '自动（cdn.gh-proxy.org）',
    );

    GitHubMirrors.apply('https://v4.gh-proxy.org/');
    expect(GitHubMirrors.effectivePrefix, 'https://v4.gh-proxy.org/');
    GitHubMirrors.apply(GitHubMirrors.auto);
    expect(GitHubMirrors.effectivePrefix, 'https://cdn.gh-proxy.org/');
  });

  test('AppSettings 的 githubMirror 默认 auto 且能往返 JSON', () {
    const settings = AppSettings();
    expect(settings.githubMirror, 'auto');
    final json = settings.toJson();
    expect(json['githubMirror'], 'auto');
    final restored = AppSettings.fromJson({
      'githubMirror': 'https://v4.gh-proxy.org/',
    });
    expect(restored.githubMirror, 'https://v4.gh-proxy.org/');
    expect(
      settings.copyWith(githubMirror: 'https://v6.gh-proxy.org/').githubMirror,
      'https://v6.gh-proxy.org/',
    );
    // 旧备份缺字段时回退 auto。
    expect(
      AppSettings.fromJson(const <String, dynamic>{}).githubMirror,
      'auto',
    );
  });
}
