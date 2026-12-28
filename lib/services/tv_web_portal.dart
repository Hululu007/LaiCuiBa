/// 网页端浏览器页面（登录 / 收藏 / 详情 / 播放器）。
///
/// 对齐原版 1.1.19 的浏览器端体验：输入手机上显示的 6 位访问码登录后浏览收藏、
/// 打开详情选集，并由本机（手机）转发媒体流在浏览器里播放。
library;

import 'dart:convert';

const String _webPortalTemplate = r'''
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>__APP_NAME__</title>
<style>
  :root {
    --bg: #0b0b10; --panel: #16161d; --panel-2: #1f1f29; --line: #2a2a36;
    --text: #f4f4f7; --dim: #9a9aa8; --faint: #62626f; --accent: #ff2d55;
  }
  * { box-sizing: border-box; }
  html, body { margin: 0; height: 100%; }
  body {
    background: var(--bg); color: var(--text);
    font: 15px/1.5 -apple-system, "SF Pro Text", "PingFang SC", "Microsoft YaHei", "Segoe UI", sans-serif;
    -webkit-font-smoothing: antialiased;
  }
  button { font: inherit; color: inherit; border: 0; background: none; cursor: pointer; }
  [hidden] { display: none !important; }

  /* 登录 */
  .login { min-height: 100%; display: grid; place-items: center; padding: 24px; }
  .login-card {
    width: min(380px, 100%); padding: 36px 32px; border-radius: 28px; text-align: center;
    background: linear-gradient(180deg, #1b1b24, #14141a); border: 1px solid var(--line);
    box-shadow: 0 30px 80px rgba(0,0,0,.5);
  }
  .login-card h1 { margin: 0 0 6px; font-size: 26px; letter-spacing: .5px; }
  .login-card p { margin: 0 0 24px; color: var(--dim); font-size: 14px; }
  .code-input {
    width: 100%; padding: 14px; border-radius: 16px; border: 1px solid var(--line); outline: none;
    background: #0f0f15; color: var(--text); font-size: 28px; letter-spacing: 12px; text-align: center;
  }
  .code-input:focus { border-color: var(--accent); }
  .primary {
    width: 100%; margin-top: 16px; padding: 13px; border-radius: 16px; font-weight: 600;
    background: var(--accent); color: #fff; transition: transform .12s, opacity .12s;
  }
  .primary:active { transform: scale(.98); }
  .primary:disabled { opacity: .5; cursor: default; }
  .error { min-height: 20px; margin-top: 12px; color: #ff6b6b; font-size: 13px; }

  /* 书架 */
  header {
    position: sticky; top: 0; z-index: 5; padding: 18px clamp(16px, 4vw, 48px) 12px;
    background: rgba(11,11,16,.78); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
    border-bottom: 1px solid rgba(255,255,255,.05);
  }
  .brand { display: flex; align-items: baseline; gap: 12px; }
  .brand h1 { margin: 0; font-size: 26px; font-weight: 800; }
  .brand span { color: var(--faint); font-size: 13px; }
  .chips { display: flex; gap: 8px; margin-top: 14px; overflow-x: auto; scrollbar-width: none; }
  .chips::-webkit-scrollbar { display: none; }
  .chip {
    flex: none; padding: 7px 15px; border-radius: 999px; background: var(--panel-2);
    color: var(--dim); font-size: 13.5px; font-weight: 600; transition: background .15s, color .15s;
  }
  .chip:hover { color: var(--text); }
  .chip.on { background: var(--accent); color: #fff; }
  main { padding: 24px clamp(16px, 4vw, 48px) 60px; }
  .grid { display: grid; gap: 26px 18px; align-items: start; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); }
  .card { display: block; width: 100%; padding: 0; text-align: left; }
  .poster {
    position: relative; aspect-ratio: 2 / 3; border-radius: 16px; overflow: hidden; background: var(--panel-2);
    box-shadow: 0 10px 30px rgba(0,0,0,.35); transition: transform .2s ease, box-shadow .2s ease;
  }
  .card:hover .poster { transform: translateY(-5px) scale(1.02); box-shadow: 0 20px 44px rgba(0,0,0,.55); }
  .poster img { width: 100%; height: 100%; object-fit: cover; display: block; }
  .poster::before { content: '🎬'; position: absolute; inset: 0; display: grid; place-items: center; font-size: 30px; opacity: .25; }
  .poster img { position: relative; }
  .bar { position: absolute; left: 10px; right: 10px; bottom: 9px; height: 3px; border-radius: 2px; background: rgba(255,255,255,.3); }
  .bar i { display: block; height: 100%; border-radius: 2px; background: var(--accent); }
  .card h3 { margin: 10px 0 2px; font-size: 14.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .card .watched { color: var(--accent); font-size: 12.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .card .watched.none { color: var(--faint); }
  .card .latest { color: var(--dim); font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .empty { padding: 90px 20px; text-align: center; color: var(--dim); }
  .empty b { display: block; margin-bottom: 6px; color: var(--text); font-size: 18px; }

  /* 详情 */
  .sheet { position: fixed; inset: 0; z-index: 10; overflow-y: auto; background: var(--bg); }
  .sheet .glow { position: fixed; inset: 0; background-size: cover; background-position: center; filter: blur(70px) saturate(1.3); opacity: .28; pointer-events: none; }
  .sheet .inner { position: relative; max-width: 1080px; margin: 0 auto; padding: 22px clamp(16px, 4vw, 40px) 70px; }
  .back {
    display: inline-flex; align-items: center; gap: 6px; padding: 8px 14px 8px 10px; border-radius: 999px;
    background: rgba(255,255,255,.08); font-size: 14px; font-weight: 600;
  }
  .back:hover { background: rgba(255,255,255,.14); }
  .hero { display: flex; gap: 30px; margin-top: 24px; flex-wrap: wrap; }
  .hero .poster { width: 210px; flex: none; }
  .hero .meta { flex: 1; min-width: 260px; }
  .hero h2 { margin: 4px 0 12px; font-size: 32px; font-weight: 800; line-height: 1.2; }
  .hero p { margin: 0 0 20px; color: var(--dim); max-height: 7.5em; overflow: auto; white-space: pre-wrap; }
  .play { display: inline-flex; align-items: center; gap: 10px; padding: 13px 30px; border-radius: 999px; background: #fff; color: #000; font-weight: 700; font-size: 16px; }
  .play:hover { background: #e9e9ee; }
  .sheet h4 { margin: 34px 0 12px; font-size: 18px; font-weight: 800; }
  .lines { display: flex; flex-wrap: wrap; gap: 8px; }
  .episodes { display: grid; gap: 9px; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); }
  .episodes.long { grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); }
  .ep {
    padding: 11px 12px; border-radius: 13px; background: rgba(255,255,255,.07); font-size: 13.5px; font-weight: 600;
    text-align: center; word-break: break-all; transition: background .15s;
  }
  .episodes.long .ep { text-align: left; }
  .ep:hover { background: rgba(255,255,255,.14); }
  .ep.on { background: rgba(255,45,85,.2); color: var(--accent); }
  .spinner { width: 30px; height: 30px; margin: 80px auto; border-radius: 50%; border: 3px solid rgba(255,255,255,.15); border-top-color: var(--accent); animation: spin .8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }

  /* 播放器 */
  .player { position: fixed; inset: 0; z-index: 20; background: #000; display: flex; flex-direction: column; }
  .player-top { display: flex; align-items: center; gap: 12px; padding: 12px 16px; background: linear-gradient(#000c, #0000); }
  .player-top .title { flex: 1; min-width: 0; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .ghost { padding: 8px 14px; border-radius: 999px; background: rgba(255,255,255,.1); font-size: 13.5px; font-weight: 600; }
  .ghost:hover { background: rgba(255,255,255,.18); }
  .ghost:disabled { opacity: .35; cursor: default; }
  .stage { position: relative; flex: 1; min-height: 0; }
  video { width: 100%; height: 100%; background: #000; outline: none; }
  .notice { position: absolute; inset: 0; display: grid; place-items: center; padding: 30px; text-align: center; background: rgba(0,0,0,.72); }
  .notice div { max-width: 520px; color: var(--dim); }
  .notice b { display: block; margin-bottom: 8px; color: var(--text); font-size: 18px; }
  .toast { position: fixed; left: 50%; bottom: 40px; transform: translateX(-50%); z-index: 30; padding: 10px 18px; border-radius: 999px; background: rgba(40,40,50,.95); font-size: 14px; }
</style>
</head>
<body>

<section class="login" id="login" hidden>
  <form class="login-card" id="loginForm">
    <h1>__APP_NAME__</h1>
    <p>输入手机上显示的 6 位访问码</p>
    <input class="code-input" id="code" inputmode="numeric" maxlength="6" autocomplete="off" autofocus>
    <button class="primary" id="loginBtn">进入</button>
    <div class="error" id="loginError"></div>
  </form>
</section>

<div id="shelf" hidden>
  <header>
    <div class="brand"><h1>收藏</h1><span id="count"></span></div>
    <div class="chips" id="folders"></div>
  </header>
  <main><div class="grid" id="grid"></div><div class="empty" id="empty" hidden></div></main>
</div>

<section class="sheet" id="sheet" hidden>
  <div class="glow" id="glow"></div>
  <div class="inner">
    <button class="back" id="closeSheet">‹ 返回</button>
    <div id="detail"></div>
  </div>
</section>

<section class="player" id="player" hidden>
  <div class="player-top">
    <button class="ghost" id="closePlayer">‹ 返回</button>
    <div class="title" id="playerTitle"></div>
    <button class="ghost" id="prevBtn">上一集</button>
    <button class="ghost" id="nextBtn">下一集</button>
    <button class="ghost" id="copyBtn">复制播放地址</button>
  </div>
  <div class="stage">
    <video id="video" controls playsinline></video>
    <div class="notice" id="notice" hidden><div><b id="noticeTitle"></b><span id="noticeText"></span></div></div>
  </div>
</section>

<div class="toast" id="toast" hidden></div>

<script src="https://cdn.jsdelivr.net/npm/hls.js@1/dist/hls.min.js"></script>
<script>
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var state = { folders: [], items: [], folder: null, key: null, detail: null, line: 0, index: 0, hls: null, timer: null };

  function show(id, on) { $(id).hidden = !on; }

  function toast(text) {
    var el = $('toast');
    el.textContent = text;
    el.hidden = false;
    clearTimeout(toast.t);
    toast.t = setTimeout(function () { el.hidden = true; }, 2200);
  }

  function api(path, options) {
    return fetch(path, options).then(function (res) {
      return res.json().catch(function () { return {}; }).then(function (body) {
        if (res.status === 401) { showLogin(); throw new Error('unauthorized'); }
        if (!res.ok) throw new Error(body.error || ('请求失败（' + res.status + '）'));
        return body;
      });
    });
  }

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = text;
    return node;
  }

  // ---- 登录 ----
  function showLogin() {
    show('shelf', false); show('sheet', false); show('player', false); show('login', true);
    $('code').focus();
  }

  $('loginForm').addEventListener('submit', function (e) {
    e.preventDefault();
    var btn = $('loginBtn');
    btn.disabled = true;
    $('loginError').textContent = '';
    fetch('/api/login', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ code: $('code').value.trim() })
    }).then(function (res) {
      return res.json().then(function (body) {
        if (!res.ok) throw new Error(body.error || '访问码不正确');
        show('login', false);
        loadShelf();
      });
    }).catch(function (err) {
      $('loginError').textContent = err.message;
      $('code').select();
    }).then(function () { btn.disabled = false; });
  });

  // ---- 书架 ----
  function loadShelf() {
    return api('/api/favorites').then(function (data) {
      state.folders = data.folders || [];
      state.items = data.items || [];
      if (state.folder && !state.folders.some(function (f) { return f.id === state.folder; })) state.folder = null;
      show('shelf', true);
      renderShelf();
    }).catch(function (err) { if (err.message !== 'unauthorized') toast(err.message); });
  }

  function renderShelf() {
    var chips = $('folders');
    chips.textContent = '';
    var all = [{ id: null, name: '全部' }].concat(state.folders);
    all.forEach(function (f) {
      var n = f.id === null ? state.items.length : state.items.filter(function (i) { return i.folderId === f.id; }).length;
      var chip = el('button', 'chip' + (state.folder === f.id ? ' on' : ''), f.name + '  ' + n);
      chip.onclick = function () { state.folder = f.id; renderShelf(); };
      chips.appendChild(chip);
    });

    var items = state.items.filter(function (i) { return state.folder === null || i.folderId === state.folder; });
    $('count').textContent = items.length ? items.length + ' 部' : '';
    var grid = $('grid');
    grid.textContent = '';
    items.forEach(function (item) {
      var card = el('button', 'card');
      var poster = el('div', 'poster');
      if (item.poster) {
        var img = el('img');
        img.loading = 'lazy';
        img.referrerPolicy = 'no-referrer';
        img.src = item.poster;
        img.onerror = function () { img.remove(); };
        poster.appendChild(img);
      }
      if (item.progress > 0) {
        var bar = el('div', 'bar'), fill = el('i');
        fill.style.width = Math.round(item.progress * 100) + '%';
        bar.appendChild(fill);
        poster.appendChild(bar);
      }
      card.appendChild(poster);
      card.appendChild(el('h3', null, item.title));
      card.appendChild(el('div', 'watched' + (item.watched ? '' : ' none'), item.watched || '还没看'));
      if (item.latest) card.appendChild(el('div', 'latest', item.latest));
      card.onclick = function () { openDetail(item); };
      grid.appendChild(card);
    });
    var empty = $('empty');
    empty.hidden = items.length > 0;
    if (!items.length) {
      empty.textContent = '';
      empty.appendChild(el('b', null, '这里还没有收藏'));
      empty.appendChild(document.createTextNode('在手机上的影视详情页点右上角的收藏，就会出现在这里。'));
    }
  }

  // ---- 详情 ----
  function openDetail(item) {
    state.key = item.key;
    state.detail = null;
    $('glow').style.backgroundImage = item.poster ? 'url("' + item.poster.replace(/"/g, '%22') + '")' : 'none';
    var box = $('detail');
    box.textContent = '';
    box.appendChild(el('div', 'spinner'));
    show('sheet', true);
    $('sheet').scrollTop = 0;
    api('/api/detail?key=' + encodeURIComponent(item.key)).then(function (detail) {
      if (state.key !== item.key) return;
      state.detail = detail;
      state.line = Math.min(detail.resumeLine || 0, Math.max(detail.lines.length - 1, 0));
      renderDetail(item);
    }).catch(function (err) {
      if (err.message === 'unauthorized') return;
      box.textContent = '';
      var empty = el('div', 'empty');
      empty.appendChild(el('b', null, '详情加载失败'));
      empty.appendChild(document.createTextNode(err.message));
      box.appendChild(empty);
    });
  }

  function renderDetail(item) {
    var d = state.detail, box = $('detail');
    box.textContent = '';
    var hero = el('div', 'hero');
    var poster = el('div', 'poster');
    var src = d.poster || item.poster;
    if (src) {
      var img = el('img');
      img.referrerPolicy = 'no-referrer';
      img.src = src;
      img.onerror = function () { img.remove(); };
      poster.appendChild(img);
    }
    hero.appendChild(poster);
    var meta = el('div', 'meta');
    meta.appendChild(el('h2', null, d.title || item.title));
    if (d.overview) meta.appendChild(el('p', null, d.overview));
    hero.appendChild(meta);
    box.appendChild(hero);

    if (!d.lines.length) {
      var none = el('div', 'empty');
      none.appendChild(el('b', null, '没有可播放的线路'));
      box.appendChild(none);
      return;
    }
    var line = d.lines[state.line];
    var resumable = state.line === (d.resumeLine || 0) && (d.resumeIndex || 0) < line.episodes.length && d.resumeMs > 0;
    var start = resumable ? d.resumeIndex : 0;
    var play = el('button', 'play', (resumable ? '▶  继续  ' : '▶  播放  ') + (line.episodes.length > 1 ? line.episodes[start] : ''));
    play.onclick = function () { startPlay(state.line, start); };
    meta.appendChild(play);

    if (d.lines.length > 1) {
      box.appendChild(el('h4', null, '播放线路'));
      var lines = el('div', 'lines');
      d.lines.forEach(function (l, i) {
        var chip = el('button', 'chip' + (i === state.line ? ' on' : ''), l.name + '  ' + l.episodes.length);
        chip.onclick = function () { state.line = i; renderDetail(item); };
        lines.appendChild(chip);
      });
      box.appendChild(lines);
    }

    box.appendChild(el('h4', null, '选集  ' + line.episodes.length));
    var longNames = line.episodes.some(function (n) { return n.length > 8; });
    var eps = el('div', 'episodes' + (longNames ? ' long' : ''));
    line.episodes.forEach(function (name, i) {
      var ep = el('button', 'ep' + (resumable && i === d.resumeIndex ? ' on' : ''), name);
      ep.onclick = function () { startPlay(state.line, i); };
      eps.appendChild(ep);
    });
    box.appendChild(eps);
  }

  $('closeSheet').onclick = function () { show('sheet', false); state.key = null; loadShelf(); };

  // ---- 播放 ----
  var video = $('video');

  function notice(title, text) {
    $('noticeTitle').textContent = title;
    $('noticeText').textContent = text;
    show('notice', true);
  }

  function stopMedia() {
    clearInterval(state.timer);
    if (state.hls) { state.hls.destroy(); state.hls = null; }
    video.pause();
    video.removeAttribute('src');
    video.load();
  }

  function report() {
    if (!state.key || !video.duration || !isFinite(video.duration)) return;
    fetch('/api/progress', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        key: state.key, line: state.line, index: state.index,
        position: Math.round(video.currentTime * 1000), duration: Math.round(video.duration * 1000)
      })
    }).catch(function () {});
  }

  function startPlay(lineIndex, index) {
    var d = state.detail, line = d.lines[lineIndex];
    state.line = lineIndex;
    state.index = index;
    stopMedia();
    show('notice', false);
    show('player', true);
    $('playerTitle').textContent = d.title + (line.episodes.length > 1 ? '  ·  ' + line.episodes[index] : '');
    $('prevBtn').disabled = index <= 0;
    $('nextBtn').disabled = index >= line.episodes.length - 1;
    state.url = null;

    var ticket = state.playTicket = {};
    var resumeAt = (lineIndex === (d.resumeLine || 0) && index === (d.resumeIndex || 0)) ? (d.resumeMs || 0) / 1000 : 0;
    notice('正在获取播放地址…', '网盘线路第一次播放时，手机上可能会弹出扫码登录，请留意手机。');

    api('/api/play?key=' + encodeURIComponent(state.key) + '&line=' + lineIndex + '&index=' + index).then(function (media) {
      if (state.playTicket !== ticket) return;
      show('notice', false);
      state.url = location.origin + media.url;
      var seek = function () {
        if (resumeAt > 5 && isFinite(video.duration) && resumeAt < video.duration - 15) video.currentTime = resumeAt;
      };
      if (media.hls && window.Hls && Hls.isSupported()) {
        state.hls = new Hls({ maxBufferLength: 60 });
        state.hls.loadSource(media.url);
        state.hls.attachMedia(video);
        state.hls.on(Hls.Events.MANIFEST_PARSED, function () { seek(); video.play().catch(function () {}); });
        state.hls.on(Hls.Events.ERROR, function (_, data) {
          if (data.fatal) notice('这条线路在浏览器里播不了', '可以点右上角“复制播放地址”，粘贴到 PotPlayer、VLC 等播放器里打开，或者换一条线路。');
        });
      } else {
        video.src = media.url;
        video.addEventListener('loadedmetadata', function once() {
          video.removeEventListener('loadedmetadata', once);
          seek();
        });
        video.play().catch(function () {});
      }
      state.timer = setInterval(report, 5000);
    }).catch(function (err) {
      if (state.playTicket !== ticket || err.message === 'unauthorized') return;
      notice('获取播放地址失败', err.message);
    });
  }

  video.addEventListener('error', function () {
    if (!video.getAttribute('src')) return;
    notice('浏览器解不了这个视频', '浏览器支持的格式比手机播放器少（mkv、HEVC、DTS 音轨等常常不行）。可以点右上角“复制播放地址”，粘贴到 PotPlayer、VLC 等播放器里打开。');
  });
  video.addEventListener('ended', function () {
    report();
    var line = state.detail.lines[state.line];
    if (state.index < line.episodes.length - 1) startPlay(state.line, state.index + 1);
  });
  video.addEventListener('pause', report);

  $('prevBtn').onclick = function () { if (state.index > 0) startPlay(state.line, state.index - 1); };
  $('nextBtn').onclick = function () {
    var line = state.detail.lines[state.line];
    if (state.index < line.episodes.length - 1) startPlay(state.line, state.index + 1);
  };
  $('copyBtn').onclick = function () {
    if (!state.url) { toast('播放地址还没取到'); return; }
    var done = function () { toast('已复制，可粘贴到本地播放器打开'); };
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(state.url).then(done, function () { window.prompt('复制这个地址', state.url); });
    } else {
      window.prompt('复制这个地址', state.url);
    }
  };
  $('closePlayer').onclick = function () {
    report();
    state.playTicket = null;
    stopMedia();
    show('player', false);
    // 回到详情时刷新一下续播位置
    var item = state.items.filter(function (i) { return i.key === state.key; })[0];
    if (item) openDetail(item);
  };

  // ---- 启动 ----
  loadShelf();
})();
</script>
</body>
</html>
''';

/// 生成网页端页面 HTML，[appName] 会做 HTML 转义后替换品牌名。
String tvWebPortalHtml(String appName) {
  final safeName = const HtmlEscape().convert(appName);
  return _webPortalTemplate.replaceAll('__APP_NAME__', safeName);
}
