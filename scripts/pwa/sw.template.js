/* GYM TRACKER V1 — Service Worker próprio (gerado no build; não editar o sw.js publicado).
 *
 * Caches:
 *   gym-tracker:<escopo>:core-<build>  recursos essenciais desta revisão (atômico por revisão)
 *   gym-tracker:<escopo>:lib           biblioteca de animações + recursos opcionais
 *                                      (validada por hash a cada revisão)
 *   gym-tracker:<escopo>:meta          renderizador usado por este navegador
 *   A limpeza nunca toca caches de outros apps da mesma origem.
 *
 * Regras de segurança:
 *   - Nunca acessa o IndexedDB do app (dados do usuário).
 *   - A nova revisão só ativa quando a página pede (SKIP_WAITING), ou seja,
 *     fora de treino e após a gravação confirmada.
 *   - Instalação tudo-ou-nada: se um arquivo essencial falhar, a revisão
 *     anterior continua ativa e utilizável.
 */
'use strict';

const GT = __GT_MANIFEST__;
const SCOPE = self.registration.scope; // termina com "/"
// Cache Storage é compartilhado por toda a origem (ex.: <usuario>.github.io). Os nomes levam o
// escopo deste app, e a limpeza só toca nomes com esse prefixo exato (R002-P01).
const NS = 'gym-tracker:' + new URL(SCOPE).pathname + ':';
const CORE = NS + 'core-' + GT.build;
const LIB = NS + 'lib';
const META = NS + 'meta';
// Nomes usados até a R002 (sem escopo): só são removidos se todo o conteúdo for deste escopo.
const LEGACY = (k) => k === 'gt-lib' || k === 'gt-meta' || k.startsWith('gt-core-');
const abs = (u) => new URL(u, SCOPE).href;

const byUrl = new Map();
for (const group of ['core', 'renderer', 'lib', 'optional']) {
  for (const f of GT[group]) byUrl.set(abs(f.u), { ...f, group });
}
const INDEX = abs('index.html');

let libDownloading = false;
let libFailed = 0;
let libGen = 0; // cada pedido de download substitui o anterior (evita ficar preso num download travado)

async function readMeta(key) {
  const c = await caches.open(META);
  const r = await c.match(abs('__gt_meta/' + key));
  return r ? r.json() : null;
}
async function writeMeta(key, value) {
  const c = await caches.open(META);
  await c.put(abs('__gt_meta/' + key), new Response(JSON.stringify(value), { headers: { 'content-type': 'application/json' } }));
}

async function onlyThisScope(name) {
  const c = await caches.open(name);
  const reqs = await c.keys();
  return reqs.every((r) => r.url.startsWith(SCOPE));
}

async function fetchVerified(url, expected, timeoutMs) {
  // Tempo limite (download e leitura): em alguns navegadores (ex.: WebKit) uma requisição sem rede pode ficar pendurada.
  const ctrl = timeoutMs ? new AbortController() : null;
  const timer = ctrl ? setTimeout(() => ctrl.abort(), timeoutMs) : null;
  try {
    const res = await fetch(url, { cache: 'reload', credentials: 'same-origin', signal: ctrl ? ctrl.signal : undefined });
    if (!res.ok) throw new Error(url + ' → HTTP ' + res.status);
    if (expected && expected.s != null) {
      const buf = await res.clone().arrayBuffer();
      if (buf.byteLength !== expected.s) throw new Error(url + ' → tamanho ' + buf.byteLength + ' ≠ ' + expected.s);
    }
    return res;
  } finally {
    if (timer) clearTimeout(timer);
  }
}

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CORE);
    const used = (await readMeta('renderer')) || [];
    const list = GT.core.map((f) => f).concat(GT.renderer.filter((f) => used.includes(f.u)));
    // Tudo-ou-nada: qualquer falha rejeita a instalação e mantém a revisão anterior.
    await Promise.all(list.map(async (f) => {
      const url = abs(f.u);
      if (await cache.match(url)) return;
      await cache.put(url, await fetchVerified(url, f));
    }));
    await cache.put(abs('./'), (await cache.match(INDEX)).clone());
    // Primeira instalação: ativa imediatamente (não há versão anterior a proteger).
    if (!self.registration.active) await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(NS + 'core-') && key !== CORE) await caches.delete(key);
      else if (LEGACY(key) && await onlyThisScope(key)) await caches.delete(key);
    }
    // Biblioteca: remove apenas entradas cujo conteúdo mudou ou saiu do manifesto.
    const lib = await caches.open(LIB);
    const index = (await readMeta('lib-index')) || {};
    for (const req of await lib.keys()) {
      const f = byUrl.get(req.url);
      if (!f || index[req.url] !== f.h) {
        await lib.delete(req);
        delete index[req.url];
      }
    }
    await writeMeta('lib-index', index);
    await self.clients.claim();
    await broadcastStatus();
  })());
});

async function libPut(url, res, f) {
  const lib = await caches.open(LIB);
  await lib.put(url, res);
  const index = (await readMeta('lib-index')) || {};
  index[url] = f.h;
  await writeMeta('lib-index', index);
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return; // nenhuma requisição externa é interceptada
  if (req.mode === 'navigate') {
    event.respondWith((async () => {
      const cache = await caches.open(CORE);
      return (await cache.match(INDEX)) || fetch(req);
    })());
    return;
  }
  const key = url.origin + url.pathname;
  const f = byUrl.get(key);
  if (!f) return; // fora do manifesto (ex.: sw.js, version.json): rede normal
  event.respondWith((async () => {
    if (f.group === 'core' || f.group === 'renderer') {
      const cache = await caches.open(CORE);
      const hit = await cache.match(key);
      if (hit) return hit;
      const res = await fetch(req);
      if (res.ok && f.group === 'renderer') {
        await cache.put(key, res.clone());
        const used = (await readMeta('renderer')) || [];
        if (!used.includes(f.u)) { used.push(f.u); await writeMeta('renderer', used); }
      }
      return res;
    }
    // Biblioteca/opcionais: cache primeiro; o que for aberto online fica salvo.
    const lib = await caches.open(LIB);
    const hit = await lib.match(key);
    if (hit) return hit;
    try {
      const res = await fetch(req);
      if (res.ok) await libPut(key, res.clone(), f);
      return res;
    } catch (e) {
      return new Response('offline: recurso ainda não baixado', { status: 503, statusText: 'Offline' });
    }
  })());
});

async function status() {
  const core = await caches.open(CORE);
  const keys = new Set((await core.keys()).map((r) => r.url));
  const used = (await readMeta('renderer')) || [];
  const coreList = GT.core.map((f) => abs(f.u)).concat(used.map(abs));
  const coreCached = coreList.filter((u) => keys.has(u)).length;
  const hasEntry = used.some((u) => u.startsWith('main.dart.'));
  const lib = await caches.open(LIB);
  const libKeys = new Set((await lib.keys()).map((r) => r.url));
  const libCached = GT.lib.filter((f) => libKeys.has(abs(f.u))).length;
  return {
    type: 'STATUS',
    rev: GT.rev,
    build: GT.build,
    coreTotal: coreList.length,
    coreCached,
    coreReady: hasEntry && coreCached === coreList.length,
    libTotal: GT.lib.length,
    libCached,
    libFailed,
    libDownloading,
  };
}

async function broadcastStatus() {
  const s = await status();
  for (const c of await self.clients.matchAll({ includeUncontrolled: true })) c.postMessage(s);
}

// A página informa quais arquivos do renderizador ela realmente carregou
// (na primeira visita o SW ainda não controlava a página).
async function ensureUsed(urls) {
  const cache = await caches.open(CORE);
  const used = (await readMeta('renderer')) || [];
  for (const u of urls) {
    const f = byUrl.get(abs(u));
    if (!f || f.group !== 'renderer') continue;
    if (!(await cache.match(abs(f.u)))) await cache.put(abs(f.u), await fetchVerified(abs(f.u), f));
    if (!used.includes(f.u)) used.push(f.u);
  }
  await writeMeta('renderer', used);
}

async function downloadLibrary() {
  // Um novo pedido sempre substitui o anterior: os trabalhadores antigos param na próxima verificação.
  const gen = ++libGen;
  libDownloading = true;
  libFailed = 0;
  await broadcastStatus();
  const lib = await caches.open(LIB);
  const index = (await readMeta('lib-index')) || {};
  const pending = [];
  for (const f of GT.lib) if (!(await lib.match(abs(f.u)))) pending.push(f);
  let n = 0;
  let interrupted = false;
  const failed = [];
  async function worker() {
    while (pending.length && gen === libGen && !interrupted) {
      const f = pending.shift();
      let ok = false;
      for (let attempt = 0; attempt < 3 && !ok && gen === libGen; attempt++) {
        try {
          const res = await fetchVerified(abs(f.u), f, 20000);
          await lib.put(abs(f.u), res);
          index[abs(f.u)] = f.h;
          ok = true;
        } catch (e) { /* nova tentativa */ }
      }
      if (!ok) {
        // Falha definitiva (rede caiu, servidor fora): interrompe; "tentar novamente" retoma do ponto em que parou.
        failed.push(f.u);
        interrupted = true;
      }
      if (++n % 15 === 0 && gen === libGen) { await writeMeta('lib-index', index); await broadcastStatus(); }
    }
  }
  await Promise.all(Array.from({ length: 6 }, worker));
  if (gen !== libGen) return; // substituído por um pedido mais novo
  await writeMeta('lib-index', index);
  libFailed = failed.length + (interrupted ? pending.length : 0);
  libDownloading = false;
  await broadcastStatus();
}

self.addEventListener('message', (event) => {
  const d = event.data || {};
  if (d.type === 'INFO' && event.ports[0]) {
    event.ports[0].postMessage({ rev: GT.rev, build: GT.build });
  } else if (d.type === 'SKIP_WAITING') {
    self.skipWaiting();
  } else if (d.type === 'STATUS') {
    event.waitUntil(broadcastStatus());
  } else if (d.type === 'USED') {
    event.waitUntil(ensureUsed(d.urls || []).then(broadcastStatus).catch(broadcastStatus));
  } else if (d.type === 'DOWNLOAD_LIBRARY') {
    event.waitUntil(downloadLibrary());
  }
});
