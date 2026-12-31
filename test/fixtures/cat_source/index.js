'use strict';

// 最小可验证猫源 —— LaiCuiBa 自研测试夹具。
//
// 它只做一件事：把宿主约定的 catvod 协议实现出来，让宿主（cat_host.js）的
// /load -> /spider/<key>/<type>/<action> -> /unload 全链路能端到端跑通，
// 从而在不依赖任何真实商业源的前提下验证宿主本身。
//
// 协议要点（与宿主实现对照）：
//   1. 宿主在 Worker 里注入 globalThis.catServerFactory(handle) -> http.Server；
//      本文件拿到 server 后自己 listen(0)，宿主在 'listening' 时把端口回传。
//   2. 宿主注入 globalThis.catDartServerPort() 让源能问到 bridge 端口（可选）。
//   3. 所有业务接口形如 POST /spider/<key>/<type>/<action>，body 为 JSON。
//      <key> 是站点 key（不含 nodejs_ 前缀），<type> 是站点类型，
//      <action> 取 init / home / category / detail / search / play。
//
// 真实的猫源内部常用 fastify 起服务；宿主并不关心源用什么框架——只要它
// 调 catServerFactory 拿到 server 并 listen。这里用 node 原生 http 实现，
// 是为了让夹具零依赖（node.exe 是裸的，没有 node_modules）。

const CATALOG = [
  {
    vod_id: 101,
    vod_name: '夹具片甲',
    vod_pic: '',
    vod_remarks: 'HD',
    vod_year: '2026',
    vod_area: '中国大陆',
    type_name: '电影',
    vod_actor: '演员甲/演员乙',
    vod_content: '这是夹具里的第一部影片，用来验证详情与播放。',
    vod_play_from: '夹具线路',
    vod_play_url: '正片$https://example.test/fixture/a.m3u8',
  },
  {
    vod_id: 102,
    vod_name: '夹具片乙',
    vod_pic: '',
    vod_remarks: '更新至2集',
    vod_year: '2025',
    vod_area: '中国大陆',
    type_name: '电视剧',
    vod_actor: '演员丙',
    vod_content: '这是夹具里的第二部影片，带两集。',
    vod_play_from: '夹具线路',
    vod_play_url:
      '第1集$https://example.test/fixture/b1.m3u8#第2集$https://example.test/fixture/b2.m3u8',
  },
];

function json(res, body, code = 200) {
  res.writeHead(code, { 'content-type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(body));
}

function readBody(req) {
  return new Promise((resolve) => {
    let text = '';
    req.setEncoding('utf8');
    req.on('data', (chunk) => {
      text += chunk;
      if (text.length > 1048576) req.destroy();
    });
    req.on('end', () => {
      try {
        resolve(text ? JSON.parse(text) : {});
      } catch {
        resolve({});
      }
    });
  });
}

function byId(id) {
  return CATALOG.find((v) => String(v.vod_id) === String(id));
}

// 宿主约定的入口：宿主 require 本文件后调用 start(config)。
async function start(config) {
  if (typeof globalThis.catServerFactory !== 'function') {
    throw new Error('宿主没有注入 catServerFactory');
  }

  const server = globalThis.catServerFactory(async (req, res) => {
    const path = (req.url || '').split('?')[0];

    // CatPawOpen-style dynamic site list, independent of the static meta blocks.
    if (req.method === 'GET' && path === '/website/sites/list') {
      return json(res, {
        code: 0,
        data: [
          { key: 'nodejs_baseset', name: '配置', type: 3, enable: true },
          { key: 'nodejs_fixture', name: '夹具', type: 3, enable: true },
          { key: 'nodejs_dynamic', name: '动态站', type: 3, enable: false },
        ],
      });
    }

    // Simulates messageToDart() -> cat_host.js /msg bridge -> Flutter port.
    if (req.method === 'POST' && path === '/website/debug/message') {
      const body = await readBody(req);
      const msgPort =
        typeof globalThis.catDartServerPort === 'function'
          ? globalThis.catDartServerPort()
          : 0;
      if (!msgPort) return json(res, { error: 'no bridge' }, 500);
      const payload = JSON.stringify({
        action: body.action,
        opt: body.opt,
      });
      await new Promise((resolve, reject) => {
        const out = require('http').request(
          {
            host: '127.0.0.1',
            port: msgPort,
            path: '/msg',
            method: 'POST',
            headers: {
              'content-type': 'application/json',
              'content-length': Buffer.byteLength(payload),
            },
          },
          (reply) => {
            reply.resume();
            reply.on('end', resolve);
          },
        );
        out.on('error', reject);
        out.end(payload);
      });
      return json(res, { ok: true });
    }

    if (req.method !== 'POST') return json(res, { error: 'method' }, 405);

    // /spider/<key>/<type>/<action>
    const parts = (req.url || '').split('?')[0].split('/').filter(Boolean);
    if (parts[0] !== 'spider' || parts.length < 4) {
      return json(res, { error: 'not found' }, 404);
    }
    const [, key, type, action] = parts;
    if (key === 'baseset') {
      // 「配置」平台：与真实猫源同一个形状，首页只有一个 setting 分类，
      // 分类下是配置入口卡片。
      await readBody(req);
      if (action === 'home') {
        return json(res, {
          class: [{ type_id: 'setting', type_name: '配置' }],
        });
      }
      if (action === 'category') {
        return json(res, {
          page: 1,
          pagecount: 1,
          total: 2,
          list: [
            { vod_id: 'openInternalWebsite', vod_name: '通用配置', vod_pic: '' },
            { vod_id: 'builtinDanmuApiQr', vod_name: '弹幕服务', vod_pic: '' },
          ],
        });
      }
      return json(res, { error: 'unknown action' }, 404);
    }
    if (key !== 'fixture' && key !== 'fixture-many') {
      return json(res, { error: 'unknown site' }, 404);
    }
    const many = key === 'fixture-many';

    const body = await readBody(req);

    switch (action) {
      case 'init':
        // 源可以在这里校验 token / 配置；夹具直接返回可用。
        return json(res, { ok: true, type, site: key });

      case 'home':
        return json(res, {
          class: many
            ? [
                { type_id: '1', type_name: '电影' },
                { type_id: '2', type_name: '剧集' },
                { type_id: '3', type_name: '综艺' },
                { type_id: '4', type_name: '动漫' },
                { type_id: '63', type_name: '短剧' },
                { type_id: '64', type_name: 'AI漫剧' },
                { type_id: '62', type_name: '少儿' },
              ]
            : [
                { type_id: '1', type_name: '电影' },
                { type_id: '2', type_name: '电视剧' },
              ],
          filters: {},
        });

      case 'category': {
        // 真实的猫源读 `{id, page}`。TVBox 的 `{tid, pg}` 不会被拒，而是静默
        // 返回空列表 —— 夹具照抄这个行为，字段名写错时测试才会红。
        const wanted = String(body.id ?? '');
        const list = many
          ? CATALOG
          : wanted === '2'
            ? CATALOG.filter((v) => v.type_name === '电视剧')
            : wanted === '1'
              ? CATALOG.filter((v) => v.type_name === '电影')
              : [];
        return json(res, {
          page: 1,
          pagecount: 1,
          total: list.length,
          list,
        });
      }

      case 'detail': {
        const one = byId(body.id);
        return json(res, { list: one ? [one] : [] });
      }

      case 'search': {
        const wd = String(body.wd ?? '').trim();
        const list = wd
          ? CATALOG.filter((v) => v.vod_name.includes(wd))
          : CATALOG.slice();
        return json(res, { page: 1, pagecount: 1, total: list.length, list });
      }

      case 'play': {
        const one = byId(body.id);
        if (!one) return json(res, { error: 'no such vod' }, 404);
        // 夹具的“线路”就是一个 URL；nid 选集。
        const urls = String(one.vod_play_url)
          .split('#')
          .map((ep) => ep.split('$')[1])
          .filter(Boolean);
        const nid = Number(body.nid ?? 0);
        const url = urls[Math.max(0, Math.min(nid, urls.length - 1))];
        return json(res, { url, parse: 0 });
      }

      default:
        return json(res, { error: 'unknown action' }, 404);
    }
  });

  // 夹具也顺带验证 catDartServerPort 确实被注入（没有就为 0）。
  if (config && config.expectBridge === true) {
    const port =
      typeof globalThis.catDartServerPort === 'function'
        ? globalThis.catDartServerPort()
        : 0;
    if (!port) throw new Error('宿主没有注入可用的 catDartServerPort');
  }

  server.listen(0, '127.0.0.1');
}

module.exports = { start };

// catvod 的站点声明：宿主按这些 meta 块列出站点（key 加 nodejs_ 前缀）。
// 真实 bundle 里它们出现在 spider 模块内；夹具放在注释里，解析器读的是纯文本，
// node 执行时不受影响。两个内容站点 + 一个网页入口（type 7，应被过滤）。
// meta:{key:"fixture",name:"夹具",type:3};
// meta:{key:"fixture2",name:"\u5939\u5177\u4E8C",type:3};
// meta:{key:"webpage",name:"网页入口",type:7};
