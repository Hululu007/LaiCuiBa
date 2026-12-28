/// 「扫码输入」二维码用浏览器打开时的网页（原版 BieCuiLe 输入页）。
///
/// 页面自带明暗主题、连接状态、实时输入（清空 / 发送并确认）和遥控按键区；
/// 通过 [TvLanPairingServer] 的 `/state`（长轮询）、`/input`、`/key` 三个接口
/// 与电视端交互，token 由地址里的 `t` 参数携带。
library;

import 'dart:convert';

const _inputPortalTemplate = r'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<title>__APP_NAME__ 输入</title>
<style>
:root{color-scheme:light dark;--bg:#f2f3ef;--card:#fff;--text:#111;--sub:#6b6b70;--fill:#e9e9e4;--accent:#007aff}
@media(prefers-color-scheme:dark){:root{--bg:#000;--card:#1c1c1e;--text:#fff;--sub:#98989f;--fill:#2c2c2e;--accent:#0a84ff}}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:var(--bg);color:var(--text);font:16px -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif}
main{max-width:520px;margin:0 auto;padding:20px 16px 40px}
h1{font-size:22px;margin:6px 6px 2px}
.sub{color:var(--sub);font-size:13.5px;margin:0 6px 16px}
.card{background:var(--card);border-radius:24px;padding:16px;margin-bottom:16px}
input{width:100%;border:0;outline:0;background:var(--fill);color:var(--text);font-size:17px;padding:14px;border-radius:14px}
.row{display:flex;gap:10px;margin-top:12px}
button{flex:1;border:0;border-radius:14px;height:50px;font-size:16px;font-weight:600;background:var(--fill);color:var(--text)}
button:active{opacity:.6}
button.main{background:var(--accent);color:#fff}
.pad{display:grid;grid-template-columns:repeat(3,1fr);gap:10px}
.pad button{height:62px;font-size:20px}
.dim{opacity:.45}
#status{font-size:13.5px;color:var(--sub);margin:0 2px 10px}
#status b{color:var(--accent)}
</style>
</head>
<body>
<main>
<h1>__DEVICE_NAME__</h1>
<p class="sub">和电视在同一个局域网时，可以在这里打字、当遥控器用。</p>
<div class="card">
  <p id="status">正在连接…</p>
  <input id="text" type="text" autocomplete="off" autocapitalize="off" spellcheck="false" enterkeyhint="send" placeholder="在这里输入">
  <div class="row">
    <button onclick="setText('')">清空</button>
    <button class="main" onclick="push(true)">发送并确认</button>
  </div>
</div>
<div class="card">
  <div class="pad">
    <button onclick="key('back')">返回</button>
    <button onclick="key('up')">▲</button>
    <button onclick="key('menu')">菜单</button>
    <button onclick="key('left')">◀</button>
    <button class="main" onclick="key('ok')">确认</button>
    <button onclick="key('right')">▶</button>
    <button onclick="key('rewind')">快退</button>
    <button onclick="key('down')">▼</button>
    <button onclick="key('forward')">快进</button>
  </div>
  <div class="row">
    <button onclick="key('ok',true)">长按确认</button>
    <button onclick="key('play')">播放 / 暂停</button>
  </div>
</div>
</main>
<script>
const token = new URLSearchParams(location.search).get('t') || '';
const field = document.getElementById('text');
const status = document.getElementById('status');
let seq = 0, active = false, timer = null;

function api(path, body) {
  return fetch(path + (path.includes('?') ? '&' : '?') + 't=' + encodeURIComponent(token), body === undefined ? {} : {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body)
  }).then(r => r.json());
}
function show(s) {
  const was = active;
  active = s.active; seq = s.seq;
  if (s.active) {
    status.innerHTML = '电视正在等待输入' + (s.placeholder ? '：<b>' + s.placeholder.replace(/[<&]/g, '') + '</b>' : '');
    field.placeholder = s.placeholder || '在这里输入';
    field.type = s.obscure ? 'password' : 'text';
    if (!was) { if (!s.obscure) field.value = s.text; field.focus(); }
    else if (!s.obscure && document.activeElement !== field) field.value = s.text;
  } else {
    status.textContent = '电视上没有正在输入的地方，出现输入框时这里会自动接上。';
  }
  field.parentElement.querySelector('.main').classList.toggle('dim', !s.active);
}
function push(submit) {
  clearTimeout(timer);
  api('/input', {text: field.value, submit: !!submit}).then(r => {
    if (submit && r.ok) { field.blur(); }
    if (!r.ok && submit) status.textContent = '电视上没有正在输入的地方。';
  }).catch(() => { status.textContent = '连接不上电视，请确认在同一个局域网。'; });
}
function setText(v) { field.value = v; push(false); field.focus(); }
function key(k, long) { api('/key', {key: k, long: !!long}).catch(() => {}); }
field.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(() => push(false), 120); });
field.addEventListener('keydown', e => { if (e.key === 'Enter') push(true); });
async function watch() {
  for (;;) {
    try { show(await api('/state?wait=1&seq=' + seq)); }
    catch (e) { status.textContent = '连接不上电视，请确认在同一个局域网。'; await new Promise(r => setTimeout(r, 3000)); }
  }
}
watch();
</script>
</body>
</html>
''';

/// 生成「扫码输入」网页：应用名用于标题，设备名用于页面标题。
String tvInputPortalHtml({
  required String appName,
  required String deviceName,
}) {
  const escape = HtmlEscape();
  return _inputPortalTemplate
      .replaceAll('__APP_NAME__', escape.convert(appName))
      .replaceAll('__DEVICE_NAME__', escape.convert(deviceName));
}
