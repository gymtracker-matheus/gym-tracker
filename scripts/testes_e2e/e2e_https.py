"""GYM TRACKER V1 — testes do endereço publicado (R002-P01), sem ganchos de teste.

A build pública não contém ganchos de automação. Por isso tudo aqui é feito como um usuário:
toques na interface pela árvore de acessibilidade do Flutter, e APIs padrão do navegador
(Service Worker, Cache Storage, IndexedDB) só para conferir os resultados.

Uso:
  python e2e_https.py <URL> <pasta_saida> [chromium|webkit|todos] [--revisao R002-P01] [--build-local <pasta>]

Somente dados fictícios (scripts/testes_e2e/divisao_ficticia.json).
"""
import datetime
import hashlib
import json
import re
import shutil
import sys
import tempfile
import time
import traceback
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
FICTICIA = HERE / "divisao_ficticia.json"
VIEWPORT = (390, 844)

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


def http_get(url, timeout=60):
    req = urllib.request.Request(url, headers={"User-Agent": "gym-tracker-e2e", "Cache-Control": "no-cache"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers or {}), b""


class Runner:
    def __init__(self, engine, url, out, revisao):
        self.engine, self.url, self.out, self.revisao = engine, url, out, revisao
        self.host = urllib.parse.urlparse(url).netloc
        self.results, self.requests, self.console_errors, self.not_found = [], [], [], []
        self.ev = out / "evidencias" / engine
        self.ev.mkdir(parents=True, exist_ok=True)
        self.profile = Path(tempfile.mkdtemp(prefix="gt_https_"))
        self.pw = sync_playwright().start()
        self.bt = getattr(self.pw, engine)
        self.ctx = self.page = None

    # ---------- infraestrutura ----------
    def record(self, name, ok, detail="", na=False):
        status = "NAO_APLICAVEL" if na else ("APROVADO" if ok else "REPROVADO")
        self.results.append({"motor": self.engine, "teste": name, "resultado": status, "detalhe": str(detail)[:600]})
        print(f"[{self.engine}] {status:13s} {name} — {str(detail)[:300]}", flush=True)

    def open_ctx(self):
        self.ctx = self.bt.launch_persistent_context(
            str(self.profile), viewport={"width": VIEWPORT[0], "height": VIEWPORT[1]}, device_scale_factor=2,
            is_mobile=self.engine == "chromium", has_touch=True, locale="pt-BR", service_workers="allow",
            accept_downloads=True)
        self.ctx.on("request", lambda r: self.requests.append(r.url))
        self.ctx.on("response", lambda resp: resp.status == 404 and self.not_found.append(resp.url))
        self.page = self.ctx.pages[0] if self.ctx.pages else self.ctx.new_page()
        self.page.set_default_timeout(60000)
        self.page.on("console", lambda m: m.type == "error" and self.console_errors.append(m.text[:300]))
        self.page.on("pageerror", lambda e: self.console_errors.append(
            "pageerror: " + (getattr(e, "stack", None) or str(e))[:400].replace("\n", " ")))
        return self.page

    def close_ctx(self):
        if self.ctx:
            self.ctx.close()
            self.ctx = None

    def run(self, name, fn):
        try:
            fn()
        except Exception as e:
            self.record(name, False, f"{type(e).__name__}: {e}".replace("\n", " ")[:400])
            traceback.print_exc()
            self.shot("falha_" + name)
            try:
                (self.ev / f"falha_{name}.txt").write_text(self.sem(), encoding="utf-8")
            except Exception:
                pass

    def shot(self, name):
        try:
            time.sleep(1.5)
            self.page.screenshot(path=str(self.ev / f"{name}.png"))
        except Exception:
            pass

    def finish(self):
        self.close_ctx()
        self.pw.stop()
        shutil.rmtree(self.profile, ignore_errors=True)

    # ---------- app ----------
    def goto(self, query=""):
        resp = self.page.goto(self.url + query, wait_until="load")
        self.page.wait_for_selector("flt-semantics-placeholder, flt-semantics-host", state="attached", timeout=180000)
        time.sleep(2.5)
        self.enable_semantics()
        return resp

    def enable_semantics(self):
        # O mesmo botão "Ativar acessibilidade" que um leitor de tela usa.
        self.page.evaluate("() => { const p = document.querySelector('flt-semantics-placeholder'); if (p) p.click(); }")
        time.sleep(1.5)

    def sem(self):
        return self.page.evaluate("""() => { const h = document.querySelector('flt-semantics-host'); if (!h) return '';
            const out = []; h.querySelectorAll('*').forEach(e => { const l = e.getAttribute('aria-label') || '';
            const t = e.childElementCount === 0 ? (e.textContent || '').trim() : ''; if (l || t) out.push(l || t); });
            return out.join(' | '); }""")

    def wait_text(self, pattern, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            s = self.sem()
            if re.search(pattern, s):
                return s
            time.sleep(0.5)
        raise AssertionError(f"texto não encontrado: {pattern}")

    def click(self, role, name, exact=True, scroll=True, timeout=5000):
        """Toca no centro do elemento (como um dedo), rolando a tela até ele se for preciso."""
        if name != "Boa!" and "NOVA CONQUISTA" in self.sem():
            self.dismiss_award(wait=6)
        loc = self.page.get_by_role(role, name=name, exact=exact).first
        for i in range(12):
            try:
                loc.wait_for(state="attached", timeout=timeout)
                bb = loc.bounding_box()
            except Exception:
                bb = None
            if bb and bb["height"] > 0:
                cy = bb["y"] + bb["height"] / 2
                if 0 <= cy <= VIEWPORT[1]:
                    self.page.mouse.click(bb["x"] + bb["width"] / 2, cy)
                    time.sleep(1.2)
                    return
            if not scroll:
                if i >= 2:
                    break
                time.sleep(1)
                continue
            self.page.mouse.move(VIEWPORT[0] / 2, VIEWPORT[1] / 2)
            self.page.mouse.wheel(0, -350 if bb and bb["y"] < 0 else 350)
            time.sleep(0.8)
        raise AssertionError(f"não encontrado na tela: {role} '{name}'")

    def click_text(self, text, timeout=5000):
        self.page.get_by_text(text, exact=True).first.click(timeout=timeout)
        time.sleep(1.2)

    def tap(self, x, y):
        self.page.mouse.click(x, y)
        time.sleep(1.2)

    def skip_onboarding(self):
        for t in ("Pular", "Pular"):
            try:
                self.click_text(t, timeout=5000)
            except Exception:
                pass
        self.dismiss_award()

    def dismiss_award(self, wait=20):
        """A comemoração "Primeiro passo" aparece alguns segundos depois e cobre a tela: fecha em "Boa!"."""
        end = time.time() + wait
        while time.time() < end:
            if "NOVA CONQUISTA" in self.sem() or "Boa!" in self.sem():
                try:
                    self.click("button", "Boa!", scroll=False, timeout=3000)
                except Exception:
                    try:
                        self.click_text("Boa!", timeout=3000)
                    except Exception:
                        pass
                time.sleep(1.5)
                if "NOVA CONQUISTA" not in self.sem():
                    return
            time.sleep(1)

    def back(self, n=1):
        """Botão de voltar no canto superior esquerdo (setas sem rótulo)."""
        for _ in range(n):
            try:
                self.click("button", "Voltar", scroll=False, timeout=2500)
            except Exception:
                self.tap(37, 47)

    def open_settings(self):
        self.click("button", "PERFIL", scroll=False)
        self.tap(354, 46)  # engrenagem (sem rótulo) no topo do perfil
        self.wait_text(r"Configurações")

    def idb_main(self):
        return self.page.evaluate("""() => new Promise((res) => {
            const r = indexedDB.open('gym_tracker');
            r.onsuccess = () => { const db = r.result;
              if (!db.objectStoreNames.contains('state')) { db.close(); return res(null); }
              const g = db.transaction('state', 'readonly').objectStore('state').get('main');
              g.onsuccess = () => { db.close(); res(g.result || null); }; g.onerror = () => { db.close(); res(null); }; };
            r.onerror = () => res(null); })""")

    def app_state(self):
        m = self.idb_main()
        return json.loads(m["text"]) if m and m.get("text") else None


def sw_manifest(url):
    st, _, body = http_get(url + "sw.js")
    m = re.search(r"const GT = (\{.*?\});\s*\n", body.decode("utf-8"), re.S)
    return json.loads(m.group(1)) if m else None


def suite(r: Runner, man):
    hoje = datetime.date.today().isoweekday()  # 1 = segunda
    ficha_hoje = f"Ficha Fictícia {hoje}"

    def t_load():
        r.open_ctx()
        t0 = time.time()
        resp = r.goto()
        dt = time.time() - t0
        title = r.page.title()
        rev = r.page.evaluate("() => (document.querySelector('meta[name=gt-revision]') || {}).content")
        https = r.page.url.startswith("https://")
        r.record("Carregamento inicial (HTTP 200, título, primeiro quadro)", resp.status == 200 and title == "GYM TRACKER",
                 f"status={resp.status} título={title} {dt:.1f}s")
        r.record("HTTPS", https or "127.0.0.1" in r.url, f"url={r.page.url}", na=not https and "127.0.0.1" in r.url)
        r.record("Identificação da revisão (página)", rev == r.revisao, f"gt-revision={rev}")
        r.shot("01_carregado")
    r.run("carregamento", t_load)

    def t_manifest():
        st, hd, body = http_get(r.url + "manifest.json")
        m = json.loads(body.decode("utf-8"))
        ok = st == 200 and m.get("short_name") == "GYM TRACKER" and m.get("name", "").startswith("GYM TRACKER") \
            and m.get("display") == "standalone" \
            and urllib.parse.urljoin(r.url, m.get("start_url", "")).startswith(r.url) \
            and urllib.parse.urljoin(r.url, m.get("scope", "")).rstrip("/") == r.url.rstrip("/")
        r.record("Manifesto (nome, standalone, start_url e escopo no endereço)", ok,
                 f"start_url={m.get('start_url')} scope={m.get('scope')} display={m.get('display')}")
        bad = []
        try:
            from PIL import Image
            import io
        except ImportError:
            Image = None
        for ic in m.get("icons", []):
            s2, h2, b2 = http_get(urllib.parse.urljoin(r.url, ic["src"]))
            dims = None
            if Image and b2:
                with Image.open(io.BytesIO(b2)) as im:
                    dims = f"{im.width}x{im.height}"
            if s2 != 200 or (dims and ic.get("sizes") and dims != ic["sizes"]):
                bad.append(f"{ic['src']}:{s2}:{dims}")
        apple = r.page.evaluate("() => (document.querySelector('link[rel=apple-touch-icon]') || {}).href")
        s3, _, b3 = http_get(apple) if apple else (0, {}, b"")
        r.record("Ícones (manifesto + apple-touch-icon)", not bad and s3 == 200 and len(m.get("icons", [])) >= 3,
                 f"ícones={len(m.get('icons', []))} falhas={bad} apple={s3}")
    r.run("manifesto", t_manifest)

    def t_sw():
        reg = {"scope": None, "active": False}
        for _ in range(60):  # tentativas curtas: o WebKit pode recarregar a página ao instalar o Service Worker
            try:
                rs = r.page.evaluate("""async () => (await navigator.serviceWorker.getRegistrations())
                    .map(g => ({scope: g.scope, active: !!g.active}))""")
                mine = [x for x in rs if x["scope"] == r.url]
                if mine and mine[0]["active"]:
                    reg = mine[0]
                    break
            except Exception:
                pass
            time.sleep(1)
        r.goto()
        ctl = r.page.evaluate("() => !!navigator.serviceWorker.controller")
        r.record("Service Worker ativo, com escopo igual ao endereço", reg["active"] and reg["scope"] == r.url and ctl,
                 f"escopo={reg['scope']} controla_a_página={ctl}")
        core = [f["u"] for f in man["core"]]
        end = time.time() + 240
        info = {}
        while time.time() < end:
            info = r.page.evaluate("""async (n) => { const ks = await caches.keys();
                const c = ks.find(k => k.includes(':core-')); const nc = c ? (await (await caches.open(c)).keys()).length : 0;
                return {keys: ks, core: nc}; }""", len(core))
            if info["core"] >= len(core):
                break
            time.sleep(2)
        pref = "gym-tracker:" + urllib.parse.urlparse(r.url).path + ":"
        r.record("Cache offline completo (recursos essenciais)", info.get("core", 0) >= len(core),
                 f"no cache={info.get('core')} esperados≥{len(core)}")
        r.record("Caches só com nomes próprios do GYM TRACKER", info.get("keys") and all(k.startswith(pref) for k in info["keys"]),
                 f"caches={info.get('keys')}")
    r.run("service_worker", t_sw)

    def t_assets():
        lib = [f for f in man["lib"] if f["u"].startswith("assets/assets/art/")][:6]
        res = r.page.evaluate("""async (fs) => { const out = [];
            for (const f of fs) { try { const x = await fetch(f.u); const b = await x.arrayBuffer();
              out.push([f.u, x.status, b.byteLength === f.s, x.headers.get('content-type')]); }
              catch (e) { out.push([f.u, 0, false, String(e)]); } } return out; }""", lib)
        ok = res and all(x[1] == 200 and x[2] for x in res)
        r.record("Animações dos exercícios (arquivos da biblioteca, tamanho conferido)", ok,
                 "; ".join(f"{Path(x[0]).name}:{x[1]}:{x[3]}" for x in res))
        st, _, _ = http_get(r.url + "gt-config-local.json")
        r.record("Configuração pessoal ausente no site (gt-config-local.json → 404)", st == 404, f"status={st}")
        r.goto("?gt_test=1&gt_config=1&gt_safe=40,0,30,0")
        hooks = r.page.evaluate("() => typeof window.gtTest")
        r.record("Ganchos de teste ausentes mesmo com ?gt_test=1", hooks == "undefined", f"window.gtTest={hooks}")
        r.goto()
    r.run("recursos", t_assets)

    def t_onboarding_and_import():
        r.skip_onboarding()
        end = time.time() + 30
        st = None
        while time.time() < end and not st:
            st = r.app_state()
            time.sleep(1)
        r.record("Persistência IndexedDB criada (estado gravado)", st is not None, f"chaves={list(st)[:8] if st else None}")
        r.open_settings()
        r.click("button", "Treino", scroll=False)
        r.click("button", "Divisão semanal", exact=False)
        with r.page.expect_file_chooser(timeout=15000) as fc:
            r.click("button", "Importar arquivo")
        fc.value.set_files(str(FICTICIA))
        time.sleep(1.5)
        r.click_text("Importar")
        s = r.wait_text(r"Divisão importada", 20)
        r.shot("02_divisao_importada")
        st = r.app_state()
        nomes = [(x.get("n") or x.get("name")) for x in (st or {}).get("routines", [])]
        ok = all(f"Ficha Fictícia {i}" in nomes for i in range(1, 8))
        r.record("Importação da divisão semanal (arquivo, pela interface)", ok and "7 ficha(s)" in s,
                 f"fichas={[n for n in nomes if n and n.startswith('Ficha')]}")
        r.back(3)
        r.goto()
        st2 = r.app_state()
        nomes2 = [(x.get("n") or x.get("name")) for x in (st2 or {}).get("routines", [])]
        s2 = r.sem()
        r.record("Persistência após recarregar (divisão e treino do dia)", all(f"Ficha Fictícia {i}" in nomes2 for i in range(1, 8))
                 and ficha_hoje in s2, f"hoje={ficha_hoje} visível={ficha_hoje in s2}")
        r.shot("03_treino_de_hoje")
    r.run("importacao", t_onboarding_and_import)

    def t_workout():
        r.goto()
        r.click("button", "EXERCÍCIOS", scroll=False)
        r.click("group", "Supino reto com barra", exact=False)
        r.click("button", "Adicionar à rotina", exact=False)
        r.click("button", ficha_hoje, exact=False, scroll=False)
        r.click("button", "Iniciar treino", scroll=False)
        r.wait_text(r"EM ANDAMENTO", 20)
        r.page.get_by_role("button", name="Aumentar").nth(1).click()  # peso da série 1: 20 → 22,5
        time.sleep(1)
        r.click("checkbox", "Marcar a série 1 como concluída")
        s = r.wait_text(r"Descansando \d+:\d\d", 10)
        m1 = re.search(r"Descansando (\d+):(\d\d)", s)
        time.sleep(4)
        m2 = re.search(r"Descansando (\d+):(\d\d)", r.sem())
        sec = lambda m: int(m.group(1)) * 60 + int(m.group(2)) if m else None
        r.shot("04_descanso")
        r.record("Cronômetro de descanso em contagem regressiva", m1 and m2 and sec(m2) < sec(m1),
                 f"{m1 and m1.group(0)} → {m2 and m2.group(0)}")
        time.sleep(2)
        st = r.app_state()
        live = (st or {}).get("live") or (st or {}).get("session")
        txt = json.dumps(live, ensure_ascii=False) if live else ""
        r.record("Registro de série fictícia gravado no IndexedDB (treino em andamento)", bool(live) and "22.5" in txt,
                 f"treino_em_andamento={bool(live)} carga_22,5={'22.5' in txt}")
    r.run("treino", t_workout)

    def t_recover():
        r.close_ctx()  # simula o app fechado no meio do treino
        time.sleep(2)
        r.open_ctx()
        r.goto()
        s = r.wait_text(r"EM ANDAMENTO|Retomar|Continuar", 30)
        st = r.app_state()
        live = (st or {}).get("live") or (st or {}).get("session")
        r.shot("05_recuperado")
        r.record("Recuperação de sessão interrompida (app fechado e reaberto)",
                 bool(live) and "22.5" in json.dumps(live), f"tela={'EM ANDAMENTO' in s}")
        if "EM ANDAMENTO" not in s:
            for n in ("Retomar", "Continuar"):
                try:
                    r.click("button", n, exact=False, scroll=False)
                    break
                except Exception:
                    pass
        r.click("button", "Encerrar sessão")
        r.wait_text(r"TREINO REGISTRADO", 20)
        r.shot("06_registrado")
        r.click("button", "Concluído")
        time.sleep(2)
        st = r.app_state()
        r.record("Treino fictício encerrado e registrado no histórico", len((st or {}).get("sessions", [])) == 1,
                 f"sessões={len((st or {}).get('sessions', []))}")
    r.run("recuperacao", t_recover)

    def t_backup():
        r.goto()
        r.open_settings()
        r.click("button", "Dados e cópia de segurança", scroll=False)
        r.click("button", "Dados e segurança", exact=False, scroll=False)
        with r.page.expect_download(timeout=30000) as dl:
            r.click("button", "Exportar backup")
        path = r.ev / dl.value.suggested_filename
        dl.value.save_as(str(path))
        data = json.loads(path.read_text(encoding="utf-8"))
        texto = json.dumps(data, ensure_ascii=False)
        r.record("Backup exportado (arquivo com a divisão e o treino fictícios)",
                 "Ficha Fictícia 1" in texto and path.stat().st_size > 500, f"arquivo={path.name} {path.stat().st_size} B")
        # Restauração num perfil novo (outro aparelho).
        r.close_ctx()
        shutil.rmtree(r.profile, ignore_errors=True)
        r.profile = Path(tempfile.mkdtemp(prefix="gt_https_"))
        r.open_ctx()
        r.goto()
        r.skip_onboarding()
        r.open_settings()
        r.click("button", "Dados e cópia de segurança", scroll=False)
        r.click("button", "Dados e segurança", exact=False, scroll=False)
        with r.page.expect_file_chooser(timeout=15000) as fc:
            r.click("button", "Importar arquivo")
        fc.value.set_files(str(path))
        time.sleep(2)
        r.click_text("Restaurar")
        time.sleep(4)
        st = r.app_state()
        nomes = [(x.get("n") or x.get("name")) for x in (st or {}).get("routines", [])]
        ok = all(f"Ficha Fictícia {i}" in nomes for i in range(1, 8)) and len((st or {}).get("sessions", [])) == 1
        r.shot("07_restaurado")
        r.record("Restauração do backup em perfil novo (divisão e histórico)", ok,
                 f"fichas={sum(1 for n in nomes if n and n.startswith('Ficha'))} sessões={len((st or {}).get('sessions', []))}")
        r.path_backup = path
    r.run("backup", t_backup)

    def t_offline():
        r.goto()
        r.ctx.set_offline(True)
        try:
            r.goto()
            s = r.wait_text(r"INÍCIO|TREINO DE HOJE|Ficha Fictícia", 60)
            rev = r.page.evaluate("() => (document.querySelector('meta[name=gt-revision]') || {}).content")
            r.shot("08_offline")
            r.record("Abre sem internet (offline) com os dados", "Ficha Fictícia" in s and rev == r.revisao, f"revisão={rev}")
        finally:
            r.ctx.set_offline(False)
    r.run("offline", t_offline)

    def t_about():
        r.goto()
        r.open_settings()
        r.click("button", "Sobre GYM TRACKER")
        s = r.wait_text(re.escape(r.revisao), 20)
        r.shot("09_sobre")
        r.record("Revisão visível no app (Sobre)", r.revisao in s and "experimental" in s,
                 re.search(r"[^|]*" + re.escape(r.revisao) + r"[^|]*", s).group(0).strip()[:120])
    r.run("sobre", t_about)

    def t_requests_console():
        ext = sorted({u for u in r.requests if not (u.startswith("blob:") or u.startswith("data:"))
                      and urllib.parse.urlparse(u).netloc != r.host})
        r.record("Nenhuma requisição externa (só o próprio endereço)", not ext, f"externas={ext[:5]} total={len(r.requests)}")
        # Conhecido desde a R001: 2 exceções Dart não tratadas na inicialização, só no Chromium com
        # WebAssembly ("Uncaught WebAssembly.Exception", sem pilha). Não interrompem nenhuma função.
        conhecidos = [e for e in r.console_errors if e in ("pageerror: Exception", "pageerror: Exception ")]
        # 404 esperados: fontes de reserva bloqueadas (só o próprio endereço) e o teste da configuração local.
        esperados = [u for u in r.not_found if "/assets/gt-fontes-reserva/" in u or u.endswith("gt-config-local.json")]
        inesperados = [u for u in r.not_found if u not in esperados]
        outros = [e for e in r.console_errors if e not in conhecidos
                  and not (e.startswith("Failed to load resource") and "404" in e and not inesperados)]
        r.record("Sem erros críticos no console (além dos conhecidos)", not outros,
                 f"outros={outros[:5]} conhecidos_wasm={len(conhecidos)} 404_esperados={len(esperados)} 404_inesperados={inesperados[:3]}")
        if conhecidos:
            r.record(f"Exceções conhecidas na inicialização (WebAssembly, pré-existentes): {len(conhecidos)}", True,
                     "registradas para investigação; o app segue funcional", na=True)
    r.run("requisicoes", t_requests_console)
    r.close_ctx()


def correspondence(url, build_local: Path, man):
    """Compara byte a byte o site publicado com a build local auditada."""
    files = [p for p in build_local.rglob("*") if p.is_file()]
    diff, missing = [], []
    for p in files:
        rel = p.relative_to(build_local).as_posix()
        st, _, body = http_get(url + urllib.parse.quote(rel), timeout=120)
        if st != 200:
            missing.append(f"{rel}:{st}")
        elif hashlib.sha256(body).digest() != hashlib.sha256(p.read_bytes()).digest():
            diff.append(rel)
    return {"arquivos": len(files), "diferentes": diff, "ausentes": missing}


def main():
    args = sys.argv[1:]
    url = args[0] if args[0].endswith("/") else args[0] + "/"
    out = Path(args[1]).resolve()
    which = args[2] if len(args) > 2 and not args[2].startswith("--") else "todos"
    revisao = args[args.index("--revisao") + 1] if "--revisao" in args else "R002-P01"
    build_local = Path(args[args.index("--build-local") + 1]).resolve() if "--build-local" in args else None
    out.mkdir(parents=True, exist_ok=True)
    man = sw_manifest(url)
    allres = []
    if build_local:
        c = correspondence(url, build_local, man)
        ok = not c["diferentes"] and not c["ausentes"]
        allres.append({"motor": "http", "teste": "Site publicado idêntico, byte a byte, à build local auditada", "resultado":
                       "APROVADO" if ok else "REPROVADO",
                       "detalhe": f"arquivos={c['arquivos']} diferentes={c['diferentes'][:5]} ausentes={c['ausentes'][:5]}"})
        print(allres[-1], flush=True)
    for eng in (["chromium", "webkit"] if which == "todos" else [which]):
        r = Runner(eng, url, out, revisao)
        try:
            suite(r, man)
        finally:
            r.finish()
        allres += r.results
    (out / f"resultados_https_{which}.json").write_text(json.dumps(allres, ensure_ascii=False, indent=1), encoding="utf-8")
    for eng in sorted({x["motor"] for x in allres}):
        rs = [x for x in allres if x["motor"] == eng]
        print(f"RESUMO {eng}: " + str({k: sum(1 for x in rs if x["resultado"] == k)
                                     for k in ("APROVADO", "REPROVADO", "NAO_APLICAVEL")}))


if __name__ == "__main__":
    main()
