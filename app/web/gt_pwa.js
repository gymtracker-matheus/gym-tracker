/* GYM TRACKER V1 — camada PWA da página (registro do Service Worker, atualização
 * segura, Wake Lock, compartilhamento de arquivos). Exposta ao Flutter como window.gtPwa. */
(function () {
  'use strict';
  var hasSW = 'serviceWorker' in navigator;
  // Parâmetros de teste (?gt_safe=). A build pública troca por false no pós-processamento.
  var TEST_PARAMS = true; // GT_TEST_PARAMS
  var state = {
    supported: hasSW,
    swActive: false,
    coreReady: false, coreTotal: 0, coreCached: 0,
    libTotal: 0, libCached: 0, libFailed: 0, libDownloading: false,
    updateAvailable: false, updateInstalling: false, updateError: null,
    newRevision: null, newBuild: null, swRevision: '',
    standalone: (window.matchMedia && matchMedia('(display-mode: standalone)').matches) || navigator.standalone === true,
    online: navigator.onLine,
    wakeLockSupported: 'wakeLock' in navigator, wakeLockActive: false,
    safeTop: 0, safeRight: 0, safeBottom: 0, safeLeft: 0, bottomGap: 0,
    error: null
  };
  var sessionActive = false, applying = false, reg = null, sentinel = null, wantWake = false;

  // ---- Viewport estável (R002-P02) --------------------------------------------------------
  // O Flutter 3.41 (modo página inteira) remove a <meta name="viewport"> da página e instala a
  // sua, SEM viewport-fit=cover. No iPhone instalado (barra "black-translucent") a página abria
  // em "cover" e passava a rodar em "auto" logo após a inicialização: a área segura, as medidas
  // da janela e as coordenadas de toque deixavam de corresponder ao desenho.
  // Aqui a tag final fica idêntica à inicial. O observador roda como microtarefa, na mesma
  // tarefa em que o Flutter troca a tag, antes de qualquer desenho (o Flutter 3.50 passou a
  // manter viewport-fit=cover da mesma forma).
  var VIEWPORT = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover';
  var viewportFixes = 0;
  function keepViewport() {
    var metas = document.head ? document.head.querySelectorAll('meta[name="viewport"]') : [];
    for (var i = 0; i < metas.length; i++) {
      if (metas[i].getAttribute('content') !== VIEWPORT) {
        metas[i].setAttribute('content', VIEWPORT);
        viewportFixes++;
      }
    }
  }
  keepViewport();
  if (window.MutationObserver && document.head) {
    new MutationObserver(keepViewport).observe(document.head,
      { childList: true, subtree: true, attributes: true, attributeFilter: ['content'] });
  }

  // ---- Mensagens do Service Worker (R002-P02) -----------------------------------------------
  // O plugin flutter_local_notifications_web instala navigator.serviceWorker.onmessage e trata
  // TODA mensagem como clique de notificação. As mensagens de estado do Service Worker do
  // GYM TRACKER ({type: ...}) chegavam a ele e, no Chromium (dart2wasm), geravam exceções não
  // tratadas ("Uncaught Exception") a cada mensagem. O manipulador do plugin passa a receber só
  // mensagens no formato de notificação ({id, payload, action}).
  if (hasSW) {
    try {
      var swc = navigator.serviceWorker;
      var desc = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(swc), 'onmessage');
      if (desc && desc.set) {
        var userHandler = null;
        Object.defineProperty(swc, 'onmessage', {
          configurable: true,
          get: function () { return userHandler; },
          set: function (fn) {
            userHandler = fn;
            desc.set.call(swc, typeof fn === 'function' ? function (e) {
              var d = e && e.data;
              if (d && typeof d === 'object' && !('type' in d) && 'payload' in d && 'action' in d) return fn.call(this, e);
            } : fn);
          }
        });
      }
    } catch (e) { /* navegador sem suporte: segue sem filtro */ }
  }

  // ---- Rolagem do documento (R002-P02) ----------------------------------------------------
  // O app inteiro é uma camada fixa. Se o iOS deixar o documento rolado (por exemplo, depois que
  // o teclado fecha), o desenho e os toques se separam (flutter/flutter#115829). Fora da edição
  // de texto, a rolagem volta a zero.
  function editing() {
    var a = document.activeElement;
    return !!a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA' || a.isContentEditable);
  }
  var scrollResets = 0;
  function resetScroll() {
    if (editing()) return;
    var vv = window.visualViewport;
    var se = document.scrollingElement || document.documentElement;
    if (window.scrollX || window.scrollY || (se && se.scrollTop) || (vv && (vv.offsetTop > 0.5 || vv.pageTop > 0.5))) {
      window.scrollTo(0, 0);
      if (se) se.scrollTop = 0;
      scrollResets++;
    }
  }
  function soon() { setTimeout(resetScroll, 60); setTimeout(resetScroll, 400); }
  window.addEventListener('scroll', soon, { passive: true });
  document.addEventListener('focusout', soon, true);
  window.addEventListener('pageshow', soon);
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', soon);
    window.visualViewport.addEventListener('scroll', soon);
  }

  // ---- Diagnóstico de toque (R002-P02) ----------------------------------------------------
  // Guarda só o último toque (coordenadas, sem conteúdo) e as medidas da janela, para a tela
  // "Diagnóstico de toque" comparar com a posição recebida pelo Flutter. Nada sai do aparelho.
  var lastPointer = null;
  window.addEventListener('pointerdown', function (e) {
    lastPointer = {
      type: e.pointerType, clientX: e.clientX, clientY: e.clientY, offsetX: e.offsetX, offsetY: e.offsetY,
      target: e.target && e.target.tagName ? e.target.tagName.toLowerCase() : '', t: Date.now()
    };
  }, { capture: true, passive: true });
  function num(x) { return typeof x === 'number' ? Math.round(x * 100) / 100 : null; }
  function viewportInfo() {
    var vv = window.visualViewport;
    var meta = document.querySelector('meta[name="viewport"]');
    var fv = document.querySelector('flutter-view') || document.querySelector('flt-glass-pane');
    var r = fv && fv.getBoundingClientRect ? fv.getBoundingClientRect() : null;
    return {
      ua: navigator.userAgent, standalone: state.standalone, dpr: window.devicePixelRatio,
      screenW: screen.width, screenH: screen.height, innerW: window.innerWidth, innerH: window.innerHeight,
      docW: document.documentElement.clientWidth, docH: document.documentElement.clientHeight,
      vvW: vv ? num(vv.width) : null, vvH: vv ? num(vv.height) : null, vvTop: vv ? num(vv.offsetTop) : null,
      vvScale: vv ? num(vv.scale) : null, scrollY: window.scrollY,
      viewTop: r ? num(r.top) : null, viewH: r ? num(r.height) : null,
      safeRaw: safeRaw, safeTop: state.safeTop, safeBottom: state.safeBottom, bottomGap: bottomGap,
      viewport: meta ? meta.getAttribute('content') : '', viewportFixes: viewportFixes, scrollResets: scrollResets,
      pointer: lastPointer
    };
  }

  function emit() {
    if (typeof window.gtPwaListener === 'function') {
      try { window.gtPwaListener(JSON.stringify(state)); } catch (e) { /* app ainda carregando */ }
    }
  }
  function set(p) { for (var k in p) state[k] = p[k]; emit(); }
  function post(msg) {
    var c = hasSW && navigator.serviceWorker.controller;
    if (c) c.postMessage(msg);
    else if (reg && reg.active) reg.active.postMessage(msg);
  }

  function askInfo(worker) {
    var ch = new MessageChannel();
    ch.port1.onmessage = function (e) {
      set({ updateAvailable: true, updateInstalling: false, updateError: null, newRevision: e.data.rev, newBuild: e.data.build });
    };
    worker.postMessage({ type: 'INFO' }, [ch.port2]);
  }

  function track(r) {
    reg = r;
    if (r.waiting && navigator.serviceWorker.controller) askInfo(r.waiting);
    r.addEventListener('updatefound', function () {
      var w = r.installing;
      if (!w) return;
      var isUpdate = !!navigator.serviceWorker.controller;
      if (isUpdate) set({ updateInstalling: true, updateError: null });
      w.addEventListener('statechange', function () {
        if (w.state === 'installed' && isUpdate) askInfo(w);
        if (w.state === 'redundant' && isUpdate && !applying && !r.waiting) {
          // Instalação da nova revisão falhou: a revisão atual continua em uso.
          set({ updateInstalling: false, updateError: 'download incompleto ou recusado' });
        }
      });
    });
  }

  async function wakeOn() {
    wantWake = true;
    if (!('wakeLock' in navigator) || sentinel || document.visibilityState !== 'visible') return;
    try {
      sentinel = await navigator.wakeLock.request('screen');
      set({ wakeLockActive: true });
      sentinel.addEventListener('release', function () { sentinel = null; set({ wakeLockActive: false }); });
    } catch (e) {
      set({ wakeLockActive: false, error: 'Wake Lock: ' + (e && e.name) });
    }
  }
  function wakeOff() {
    wantWake = false;
    if (sentinel) { try { sentinel.release(); } catch (e) {} sentinel = null; }
    set({ wakeLockActive: false });
  }

  function reportUsed() {
    try {
      var base = document.baseURI;
      var urls = performance.getEntriesByType('resource').map(function (e) { return e.name; })
        .filter(function (u) { return u.indexOf(base) === 0; })
        .map(function (u) { return u.substring(base.length).split('?')[0]; });
      post({ type: 'USED', urls: urls });
    } catch (e) { /* ignora */ }
  }

  // Áreas seguras (R002). O Flutter web informa sempre 0; com viewport-fit=cover e a barra
  // "black-translucent" o app desenharia sob o relógio e a barra de início do iPhone.
  // Lê env(safe-area-inset-*) por um elemento de medição e repassa ao app.
  // Em testes, ?gt_safe=topo,direita,baixo,esquerda simula um iPhone.
  // R003 — WebKit 301108 (iOS 26, app instalado, "black-translucent" + viewport-fit=cover): a
  // janela abre MAIS BAIXA que a tela pela altura da barra de status, mas continua presa ao
  // TOPO da tela (sob a barra de status); a faixa que falta fica EMBAIXO e nada é desenhado
  // nela. A R002-P02 supunha o contrário (janela já abaixo da barra) e zerava a área superior:
  // o cabeçalho ia para baixo da barra de status (desfocado pelo efeito do iOS) e sobrava uma
  // faixa vazia sob a navegação. Agora:
  //  1. a área superior medida (env) é SEMPRE respeitada — o conteúdo nunca fica sob a barra;
  //  2. o CSS do index.html estende o documento até a altura real da tela no modo instalado,
  //     o que faz o iOS ampliar a janela (resize) e eliminar a faixa;
  //  3. se a faixa persistir, ela é medida (altura da tela − altura da janela, em retrato) e
  //     descontada da área inferior: a barra de início fica dentro da faixa, fora da janela.
  // Tudo por medida, sem valores por modelo.
  var safeProbe = null, safeRaw = null, bottomGap = 0;
  var sim = TEST_PARAMS && /[?&]gt_safe=([0-9.,]+)/.exec(location.search);
  var simStandalone = TEST_PARAMS && /[?&]gt_standalone=1/.test(location.search);
  if (simStandalone) state.standalone = true;
  function measureSafe() {
    var v;
    if (sim) {
      v = sim[1].split(',').map(function (x) { return parseFloat(x) || 0; });
      safeRaw = v.slice();
    } else {
      if (!safeProbe) {
        safeProbe = document.createElement('div');
        safeProbe.setAttribute('aria-hidden', 'true');
        safeProbe.style.cssText = 'position:fixed;top:0;left:0;width:0;height:0;visibility:hidden;pointer-events:none;' +
          'padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)';
        (document.body || document.documentElement).appendChild(safeProbe);
      }
      var cs = getComputedStyle(safeProbe);
      v = [cs.paddingTop, cs.paddingRight, cs.paddingBottom, cs.paddingLeft].map(function (x) { return parseFloat(x) || 0; });
      safeRaw = v.slice();
    }
    var portrait = window.innerHeight >= window.innerWidth;
    var screenH = Math.max(screen.width, screen.height);
    var gap = state.standalone && portrait ? Math.max(0, screenH - window.innerHeight) : 0;
    // Só uma faixa do tamanho da área superior é a falha do iOS (teclado, barras do Safari etc.
    // não entram: fora do modo instalado gap = 0, e o teclado não altera innerHeight no iOS).
    bottomGap = gap > 0 && v[0] > 0 && Math.abs(gap - v[0]) <= 2 ? gap : 0;
    if (bottomGap > 0) v[2] = Math.max(0, v[2] - bottomGap);
    var n = { safeTop: v[0] || 0, safeRight: v[1] || 0, safeBottom: v[2] || 0, safeLeft: v[3] || 0, bottomGap: bottomGap };
    if (n.safeTop !== state.safeTop || n.safeRight !== state.safeRight || n.safeBottom !== state.safeBottom ||
        n.safeLeft !== state.safeLeft || n.bottomGap !== state.bottomGap) set(n);
  }
  measureSafe();
  [400, 900, 1600, 3000].forEach(function (ms) { setTimeout(measureSafe, ms); });
  window.addEventListener('resize', measureSafe);
  window.addEventListener('orientationchange', function () { setTimeout(measureSafe, 300); });
  window.addEventListener('flutter-first-frame', measureSafe);
  if (window.visualViewport) window.visualViewport.addEventListener('resize', measureSafe);

  window.gtPwa = {
    stateJson: function () { return JSON.stringify(state); },
    viewportJson: function () { return JSON.stringify(viewportInfo()); },
    refreshStatus: function () { post({ type: 'STATUS' }); emit(); },
    checkForUpdate: function () {
      if (reg) reg.update().catch(function (e) { set({ updateError: 'verificação falhou (' + e + ')' }); });
    },
    downloadLibrary: function () { set({ libDownloading: true, libFailed: 0 }); post({ type: 'DOWNLOAD_LIBRARY' }); },
    applyUpdate: function () {
      if (sessionActive) { set({ error: 'Treino em andamento: atualização adiada.' }); return; }
      if (!reg || !reg.waiting) return;
      applying = true;
      reg.waiting.postMessage({ type: 'SKIP_WAITING' });
    },
    sessionStarted: function () { sessionActive = true; },
    sessionEnded: function () { sessionActive = false; },
    wakeLockOn: wakeOn,
    wakeLockOff: wakeOff,
    saveFile: async function (name, bytes, mime) {
      var file = new File([bytes], name, { type: mime });
      var ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
      if (ios && navigator.canShare && navigator.canShare({ files: [file] })) {
        try { await navigator.share({ files: [file], title: name }); return 'compartilhado'; }
        catch (e) { if (e && e.name === 'AbortError') return 'cancelado'; }
      }
      var a = document.createElement('a');
      a.href = URL.createObjectURL(file);
      a.download = name;
      document.body.appendChild(a);
      a.click();
      setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 4000);
      return 'baixado';
    }
  };

  window.addEventListener('online', function () { set({ online: true }); if (reg) reg.update().catch(function () {}); });
  window.addEventListener('offline', function () { set({ online: false }); });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'visible') {
      if (wantWake) wakeOn();
      if (reg && navigator.onLine) reg.update().catch(function () {});
      post({ type: 'STATUS' });
    }
  });
  window.addEventListener('flutter-first-frame', function () { setTimeout(reportUsed, 1500); });

  if (hasSW) {
    navigator.serviceWorker.addEventListener('message', function (e) {
      var d = e.data || {};
      if (d.type === 'STATUS') {
        set({
          swActive: true, swRevision: d.rev, coreReady: d.coreReady, coreTotal: d.coreTotal, coreCached: d.coreCached,
          libTotal: d.libTotal, libCached: d.libCached, libFailed: d.libFailed || 0, libDownloading: !!d.libDownloading
        });
      }
    });
    navigator.serviceWorker.addEventListener('controllerchange', function () {
      // Só recarrega quando o próprio usuário pediu a atualização (fora de treino).
      if (applying) location.reload();
      else post({ type: 'STATUS' });
    });
    window.addEventListener('load', function () {
      navigator.serviceWorker.register('sw.js', { scope: './', updateViaCache: 'none' })
        .then(function (r) { track(r); return navigator.serviceWorker.ready; })
        .then(function () { post({ type: 'STATUS' }); if (document.readyState === 'complete') reportUsed(); })
        .catch(function (e) { set({ error: 'Service Worker: ' + e }); });
    });
    setInterval(function () { if (reg && navigator.onLine) reg.update().catch(function () {}); }, 30 * 60 * 1000);
  }
})();
