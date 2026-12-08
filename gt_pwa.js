/* GYM TRACKER V1 — camada PWA da página (registro do Service Worker, atualização
 * segura, Wake Lock, compartilhamento de arquivos). Exposta ao Flutter como window.gtPwa. */
(function () {
  'use strict';
  var hasSW = 'serviceWorker' in navigator;
  // Parâmetros de teste (?gt_safe=). A build pública troca por false no pós-processamento.
  var TEST_PARAMS = false; // build pública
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
    safeTop: 0, safeRight: 0, safeBottom: 0, safeLeft: 0,
    error: null
  };
  var sessionActive = false, applying = false, reg = null, sentinel = null, wantWake = false;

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
  var safeProbe = null;
  function measureSafe() {
    var sim = TEST_PARAMS && /[?&]gt_safe=([0-9.,]+)/.exec(location.search);
    var v;
    if (sim) {
      v = sim[1].split(',').map(function (x) { return parseFloat(x) || 0; });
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
    }
    var n = { safeTop: v[0] || 0, safeRight: v[1] || 0, safeBottom: v[2] || 0, safeLeft: v[3] || 0 };
    if (n.safeTop !== state.safeTop || n.safeRight !== state.safeRight || n.safeBottom !== state.safeBottom ||
        n.safeLeft !== state.safeLeft) set(n);
  }
  measureSafe();
  window.addEventListener('resize', measureSafe);
  window.addEventListener('orientationchange', function () { setTimeout(measureSafe, 300); });
  window.addEventListener('flutter-first-frame', measureSafe);

  window.gtPwa = {
    stateJson: function () { return JSON.stringify(state); },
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
