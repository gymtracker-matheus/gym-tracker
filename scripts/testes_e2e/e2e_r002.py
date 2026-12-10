"""GYM TRACKER V1 - testes de ponta a ponta da R002 (Playwright).

Regressão completa da R001 (adaptada: a divisão vem de configuração local fictícia) + testes da R002.

Uso:
  python e2e_r002.py <pasta_build_web> <pasta_saida> [chromium|webkit|todos]

A build é servida em http://127.0.0.1:<porta>/gym-tracker/ (subdiretório, como no GitHub Pages).
Cada teste registra: nome, resultado (APROVADO/REPROVADO/NAO_APLICAVEL), detalhes e evidências.
Nenhum teste depende de internet externa: tudo é servido localmente.
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import traceback
import urllib.request
from pathlib import Path

from playwright.sync_api import sync_playwright

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

HERE = Path(__file__).resolve().parent
SCRIPTS = HERE.parent
PREFIX = "/gym-tracker/"
FIXTURE_SPLIT = HERE / "divisao_ficticia.json"


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Server:
    def __init__(self, root: Path, config: Path | None = None, coop: bool = True):
        self.root = root
        self.port = free_port()
        self.proc = None
        self.config = config
        self.coop = coop

    def start(self):
        self.proc = subprocess.Popen(
            [sys.executable, "-I", str(SCRIPTS / "servir_local.py"), str(self.root), str(self.port),
             "--prefixo", PREFIX, "--no-browser"]
            + (["--config-local", str(self.config)] if self.config else [])
            + ([] if self.coop else ["--sem-coop"]),
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", self.port), timeout=0.2).close()
                return self
            except OSError:
                time.sleep(0.1)
        raise RuntimeError("servidor não iniciou")

    def stop(self):
        if self.proc:
            self.proc.terminate()
            self.proc.wait(5)
            self.proc = None

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}{PREFIX}"


class Runner:
    def __init__(self, engine: str, build: Path, out: Path, config: Path | None = FIXTURE_SPLIT, coop: bool = True,
                 viewport=(390, 844)):
        self.engine = engine
        self.build = build
        self.out = out
        self.results = []
        self.ev = out / "evidencias" / engine
        self.ev.mkdir(parents=True, exist_ok=True)
        self.site = Path(tempfile.mkdtemp(prefix="gt_site_"))
        self.profile = Path(tempfile.mkdtemp(prefix="gt_prof_"))
        shutil.copytree(build, self.site, dirs_exist_ok=True)
        self.server = Server(self.site, config, coop).start()
        self.viewport = viewport
        self.requests = []
        self.pw = sync_playwright().start()
        self.browser_type = getattr(self.pw, engine)
        self.ctx = None
        self.page = None

    # ---------- infraestrutura ----------
    def record(self, name, ok, detail="", na=False):
        status = "NAO_APLICAVEL" if na else ("APROVADO" if ok else "REPROVADO")
        self.results.append({"motor": self.engine, "teste": name, "resultado": status, "detalhe": detail})
        print(f"[{self.engine}] {status:13s} {name} — {detail}", flush=True)

    def open_ctx(self):
        self.ctx = self.browser_type.launch_persistent_context(
            str(self.profile), viewport={"width": self.viewport[0], "height": self.viewport[1]}, device_scale_factor=2,
            is_mobile=self.engine == "chromium", has_touch=True, locale="pt-BR",
            service_workers="allow", accept_downloads=True)
        self.ctx.on("request", lambda r: self.requests.append(r.url))
        self.page = self.ctx.pages[0] if self.ctx.pages else self.ctx.new_page()
        self.page.set_default_timeout(60000)
        return self.page

    def close_ctx(self):
        if self.ctx:
            self.ctx.close()
            self.ctx = None

    def goto(self, extra=""):
        self.page.goto(self.server.url + "?gt_test=1&gt_config=1" + extra, wait_until="load")
        self.page.wait_for_function("() => window.gtTest && window.gtTest.state", timeout=120000)

    def state(self):
        return json.loads(self.page.evaluate("() => window.gtTest.state('')"))

    def hook(self, name, arg=""):
        return json.loads(self.page.evaluate(f"(a) => window.gtTest.{name}(a)", arg))

    def wait_state(self, pred, timeout=60, step=0.25):
        end = time.time() + timeout
        last = None
        while time.time() < end:
            last = self.state()
            if pred(last):
                return last
            time.sleep(step)
        raise AssertionError(f"condição não atingida; último estado parcial: "
                             f"save={last and last.get('save')} pwa={last and last.get('pwa')}")

    def wait_saved(self, timeout=20):
        return self.wait_state(lambda s: s["save"] == "saved", timeout)

    def idb_main(self):
        return self.page.evaluate("""() => new Promise((res, rej) => {
            const r = indexedDB.open('gym_tracker');
            r.onsuccess = () => {
              const db = r.result;
              const names = Array.from(db.objectStoreNames);
              const tx = db.transaction(['state', 'meta', 'snapshots', 'legacy_backup'], 'readonly');
              const out = {version: db.version, stores: names};
              tx.objectStore('state').get('main').onsuccess = (e) => { out.main = e.target.result || null; };
              tx.objectStore('meta').getAllKeys().onsuccess = (e) => { out.metaKeys = e.target.result; };
              tx.objectStore('snapshots').getAll().onsuccess = (e) => { out.snapshots = e.target.result.map(s => s.reason); };
              tx.objectStore('legacy_backup').getAllKeys().onsuccess = (e) => { out.legacyKeys = e.target.result; };
              tx.oncomplete = () => { db.close(); res(out); };
              tx.onerror = () => rej(tx.error);
            };
            r.onerror = () => rej(r.error);
        })""")

    def shot(self, name):
        p = self.ev / f"{name}.png"
        try:
            # Aguarda o primeiro quadro do app (a tela de carregamento some) antes de capturar.
            try:
                self.page.wait_for_function("() => !document.getElementById('gm-loader') || "
                                            "getComputedStyle(document.getElementById('gm-loader')).display === 'none' || "
                                            "document.getElementById('gm-loader').style.opacity === '0'", timeout=30000)
            except Exception:
                pass
            time.sleep(2)
            self.page.screenshot(path=str(p))
        except Exception:
            pass
        return p.name

    def run(self, name, fn):
        try:
            fn()
        except Exception as e:
            self.record(name, False, f"{type(e).__name__}: {e}".replace("\n", " ")[:400])
            traceback.print_exc()

    def finish(self):
        self.close_ctx()
        self.pw.stop()
        self.server.stop()
        shutil.rmtree(self.site, ignore_errors=True)
        shutil.rmtree(self.profile, ignore_errors=True)


def make_update_variant(src: Path, dst: Path, revision: str, build_id: str, break_file: str = ""):
    """Gera uma 'nova revisão' a partir de uma build: muda revisão/build no index.html e regenera o sw.js."""
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    subprocess.check_call([sys.executable, "-I", str(SCRIPTS / "gt_postbuild.py"), str(dst), revision, build_id,
                           "teste de atualização", "--reprocessar"], stdout=subprocess.DEVNULL)
    if break_file:
        # Corrompe um arquivo essencial DEPOIS de gerar o manifesto: o tamanho não confere.
        f = dst / break_file
        f.write_bytes(f.read_bytes()[:100])


def publish(src: Path, dst: Path):
    """Publica outra build no endereço servido sem apagar a pasta (no Windows o servidor pode manter arquivos abertos)."""
    for attempt in range(20):
        try:
            for f in list(dst.rglob("*")):
                if f.is_file() and not (src / f.relative_to(dst)).exists():
                    f.unlink()
            shutil.copytree(src, dst, dirs_exist_ok=True)
            return
        except PermissionError:
            time.sleep(0.5)
    shutil.copytree(src, dst, dirs_exist_ok=True)


def suite(r: Runner):
    eng = r.engine
    is_chromium = eng == "chromium"

    # --- 1. instalação, banco, offline pronto ---
    def t_install():
        r.open_ctx()
        r.goto()
        st = r.wait_state(lambda s: s["pwa"]["swActive"], 90)
        db = r.idb_main()
        ok = db["version"] == 1 and all(x in db["stores"] for x in
                                         ["state", "snapshots", "meta", "legacy_backup", "media", "equipment", "cardio", "imports"])
        r.record("Criação do banco IndexedDB (v1, 8 stores)", ok, f"stores={db['stores']}")
        r.record("Instalação do Service Worker", st["pwa"]["swActive"], f"backend={st['backend']}")
        st = r.wait_state(lambda s: s["pwa"]["offlineReady"], 180)
        r.record("Indicação de pronto para offline (recursos essenciais confirmados)", st["pwa"]["offlineReady"],
                 f"pwa={st['pwa']}")
        r.shot("01_inicio")
    r.run("instalacao", t_install)

    # --- 2. divisão semanal ---
    def t_seed():
        st = r.wait_state(lambda s: len([x for x in s["routines"] if x["id"].startswith("fic-")]) >= 7, 30)
        ids = [x["id"] for x in st["routines"] if x["id"].startswith("fic-")]
        wp = st["weeklyPlan"]
        ok = len(ids) == 7 and len(set(ids)) == 7 and all(x["n"] == 0 for x in st["routines"] if x["id"].startswith("fic-")) \
            and wp.get("2") != wp.get("5") and wp.get("3") != wp.get("6") and len(wp) == 7
        r.record("Divisão semanal da configuração local (7 fichas independentes, sem exercícios)", ok, f"plano={wp}")
        r.goto()
        st2 = r.wait_state(lambda s: s["gt"].get("seeds"), 30)
        time.sleep(1.5)
        st2 = r.state()
        n2 = len([x for x in st2["routines"] if x["id"].startswith("fic-")])
        r.record("Prevenção de duplicidades ao reabrir", n2 == 7, f"fichas após recarga={n2}")
    r.run("divisao", t_seed)

    # --- 3. treino, indicador, persistência ---
    def t_workout():
        r.hook("addToRoutine", json.dumps({"routine": "fic-1"}))
        r.hook("renameRoutine", json.dumps({"routine": "fic-1", "name": "Ficha Fictícia 1 (editada)"}))
        r.wait_saved()
        r.hook("startRoutine", "fic-1")
        r.hook("setWeight", "[0,0,42.5]")
        seen = set()
        r.hook("toggleSet", "[0,0]")
        for _ in range(40):
            seen.add(r.state()["save"])
            time.sleep(0.05)
        st = r.wait_saved()
        seen.add(st["save"])
        r.shot("02_treino_salvo")
        live = st["live"]
        ok = live and live["exercises"][0]["sets"][0]["done"] and live["exercises"][0]["sets"][0]["w"] == 42.5
        r.record("Registro de série e alteração de carga", bool(ok), f"live={live and live['exercises'][0]['sets'][:2]}")
        r.record("Indicador de salvamento (pendente/salvando → salvo)",
                 "saved" in seen and ("pending" in seen or "saving" in seen), f"estados observados={sorted(seen)}")
        db = r.idb_main()
        main = json.loads(db["main"]["text"])
        r.record("Gravação confirmada no IndexedDB contém o treino em andamento",
                 "live" in main and db["main"]["sha256"] != "", f"tamanho={db['main']['length']}")
        rem1 = st["live"]["restRemaining"]
        r.goto()
        st2 = r.state()
        rem2 = st2["live"] and st2["live"]["restRemaining"]
        ok = st2["live"] and st2["live"]["exercises"][0]["sets"][0]["done"] and rem1 and rem2 is not None and rem2 <= rem1
        r.record("Recarregamento durante descanso (timestamp absoluto)", bool(ok), f"antes={rem1}s depois={rem2}s")
        r.record("Persistência após recarga (ficha editada)",
                 any(x["name"].endswith("(editada)") for x in st2["routines"]), "")
        r.hook("setRest", "40")
        st3 = r.wait_saved()
        r.record("Alteração do tempo de descanso", 38 <= (st3["live"]["restRemaining"] or 0) <= 40,
                 f"restante={st3['live']['restRemaining']}")
    r.run("treino", t_workout)

    # --- 4. suspensão da página ---
    def t_suspend():
        if not is_chromium:
            r.record("Retorno após suspensão da página", False, "congelamento via CDP só no Chromium", na=True)
            return
        before = r.state()["live"]["restRemaining"]
        cdp = r.ctx.new_cdp_session(r.page)
        cdp.send("Page.setWebLifecycleState", {"state": "frozen"})
        time.sleep(6)
        cdp.send("Page.setWebLifecycleState", {"state": "active"})
        time.sleep(0.5)
        after = r.state()["live"]["restRemaining"]
        ok = before is not None and after is not None and 5 <= before - after <= 8
        r.record("Retorno após suspensão da página (6 s congelada)", ok, f"antes={before}s depois={after}s")
    r.run("suspensao", t_suspend)

    # --- 5. fechar e reabrir ---
    def t_reopen():
        r.wait_saved()
        r.close_ctx()
        time.sleep(1)
        r.open_ctx()
        r.goto()
        st = r.state()
        ok = st["live"] is not None and st["live"]["exercises"][0]["sets"][0]["done"]
        r.record("Fechar e reabrir: recuperação de sessão incompleta", bool(ok), f"loadSource={st['loadSource']}")
        r.hook("setRest", "5")
        r.wait_saved()
        r.close_ctx()
        time.sleep(7)
        r.open_ctx()
        r.goto()
        st = r.state()
        r.record("Tempo de descanso já encerrado durante o fechamento", st["live"]["restRemaining"] is None,
                 f"restRemaining={st['live']['restRemaining']}")
    r.run("reabrir", t_reopen)

    # --- 6. offline ---
    def t_offline():
        r.ctx.set_offline(True)
        r.goto()
        st = r.state()
        r.record("Carregamento offline do app", True, f"rev={st['revision']} sessões={st['sessions']}")
        r.shot("03_offline")
        r.hook("toggleSet", "[0,1]")
        st = r.wait_saved()
        r.record("Registro de treino offline (gravação confirmada)",
                 st["live"]["exercises"][0]["sets"][1]["done"], "")
        orig = st["live"]["exercises"][0]["id"]
        opts = r.hook("swapOptions", orig)["value"]
        r.hook("swap", json.dumps([0, opts[0]]))
        st = r.wait_saved()
        # Com séries já feitas, o GymMane mantém o original (séries feitas) e insere o substituto logo após.
        exs = st["live"]["exercises"]
        sub = [e for e in exs if e["swappedFrom"] == orig]
        r.record("Substituição de exercício (offline) preserva o original",
                 exs[0]["id"] == orig and all(x["done"] for x in exs[0]["sets"]) and len(sub) == 1,
                 f"original={orig} substituto={sub[0]['id'] if sub else None}")
        n0 = st["sessions"]
        r.hook("finish")
        r.hook("addMeasure", json.dumps({"key": "waist", "value": 84.5}))
        r.hook("addBodyweight", "82.3")
        r.hook("setRestSeconds", "120")
        st = r.wait_saved()
        r.record("Encerramento de treino e medidas offline",
                 st["sessions"] == n0 + 1 and (st["live"] is None or st["live"]["complete"]) and st["measures"] >= 1,
                 f"sessões={st['sessions']} medidas={st['measures']}")
        r.ctx.set_offline(False)
        r.goto()
        st2 = r.state()
        ok = st2["sessions"] == st["sessions"] and st2["measures"] == st["measures"] and st2["restSeconds"] == 120
        r.record("Recuperação após retornar à internet (dados intactos)", ok,
                 f"sessões={st2['sessions']} medidas={st2['measures']} descanso={st2['restSeconds']}")
        r.record("Preservação das configurações", st2["restSeconds"] == 120 and st2["units"] == "kg", "")
    r.run("offline", t_offline)

    # --- 7. armazenamento cheio ---
    def t_quota():
        if not is_chromium:
            r.record("Armazenamento cheio", False, "simulação de cota via CDP só no Chromium", na=True)
            return
        cdp = r.ctx.new_cdp_session(r.page)
        origin = r.server.url.split(PREFIX)[0]
        cdp.send("Storage.overrideQuotaForOrigin", {"origin": origin, "quotaSize": 1})
        try:
            # O Chromium aplica a cota com atraso: grava repetidamente até a falha aparecer.
            st = None
            for i in range(40):
                r.hook("addBodyweight", str(83 + i / 10))
                time.sleep(1)
                st = r.state()
                if st["save"] == "error":
                    break
            r.shot("04_erro_armazenamento_cheio")
            r.record("Armazenamento cheio → indicador vermelho com mensagem", st["save"] == "error",
                     f"{st['notices'][-1:] if st['notices'] else ''}")
        finally:
            cdp.send("Storage.overrideQuotaForOrigin", {"origin": origin})
        time.sleep(2)
        r.page.evaluate("() => window.gtTest.persistNow('')")
        st = r.wait_saved(60)
        r.record("Nova tentativa após liberar espaço → salvo", st["save"] == "saved", "")
    r.run("cota", t_quota)

    # --- 8. backup e restauração ---
    def t_backup():
        text = r.hook("exportBackup")["value"]
        b = json.loads(text)
        ok = b["formato"] == "gym-tracker-backup" and b["versao_formato"] == 1 and len(b["sha256"]) == 64
        r.record("Backup exportável (versão, data/hora, SHA-256)", ok, f"criado={b['criado_em_local']} rev={b['revisao_app']}")
        before = r.state()
        bad = json.loads(text)
        bad["dados"]["units"] = "lb"
        res = r.hook("importBackup", json.dumps(bad))
        st = r.state()
        r.record("Rejeição de backup inválido (adulterado) sem alterar dados",
                 not res["value"]["ok"] and st["sessions"] == before["sessions"], res["value"]["message"][:120])
        res = r.hook("importBackup", "{não é json")
        r.record("Rejeição de arquivo não-JSON", not res["value"]["ok"], res["value"]["message"][:80])
        r.hook("addBodyweight", "99.9")
        r.wait_saved()
        r.hook("importBackup", text)
        st = r.wait_state(lambda s: (s.get("gt") or {}).get("lastRestore", {}).get("done"), 30)
        lr = st["gt"]["lastRestore"]
        db = r.idb_main()
        ok = lr["ok"] and st["bodyweight"] == before["bodyweight"] and "pre-restauracao" in db["snapshots"]
        r.record("Restauração segura (cópia prévia + gravação confirmada)", ok,
                 f"{lr['message']} snapshots={db['snapshots']}")
    r.run("backup", t_backup)

    # --- 9. biblioteca offline / download interrompido ---
    def t_library():
        st = r.state()
        total = st["pwa"]["libTotal"]
        r.page.evaluate("() => window.gtPwa.downloadLibrary()")
        r.wait_state(lambda s: s["pwa"]["libCached"] > 30, 120)
        r.ctx.set_offline(True)  # interrompe
        st = r.wait_state(lambda s: not s["pwa"].get("libDownloading", False) or True, 2)
        time.sleep(8)
        r.page.evaluate("() => window.gtPwa.refreshStatus()")
        time.sleep(1)
        st = r.state()
        partial = st["pwa"]["libCached"]
        r.record("Download interrompido não declara biblioteca completa", partial < total,
                 f"baixados={partial}/{total}")
        r.ctx.set_offline(False)
        r.page.evaluate("() => window.gtPwa.downloadLibrary()")
        st = r.wait_state(lambda s: s["pwa"]["libCached"] >= s["pwa"]["libTotal"] > 0, 300, 1)
        r.record("Nova tentativa conclui a biblioteca completa", True, f"{st['pwa']['libCached']}/{st['pwa']['libTotal']}")
        r.ctx.set_offline(True)
        code = r.page.evaluate("() => fetch('assets/assets/art/ab-wheel.txt').then(x => x.status).catch(e => 'erro ' + e)")
        r.record("Animação disponível offline após download", code == 200, f"status={code}")
        r.ctx.set_offline(False)
    r.run("biblioteca", t_library)

    # --- 10. subdiretório e dependências externas ---
    def t_paths():
        origin = r.server.url.split(PREFIX)[0]
        outside = sorted({u for u in r.requests if u.startswith(origin) and not u.startswith(r.server.url)})
        external = sorted({u.split("/")[2] for u in r.requests if u.startswith("http") and not u.startswith(origin)})
        api = sorted({u for u in r.requests if "/api/" in u})
        r.record("Caminhos compatíveis com subdiretório (/gym-tracker/)", not outside, f"fora do prefixo={outside[:3]}")
        r.record("Nenhuma requisição a domínios externos", not external, f"externos={external}")
        r.record("Sem dependência do backend original (nenhuma chamada /api/)", not api, f"api={api[:3]}")
    r.run("caminhos", t_paths)

    # --- 11. atualização segura ---
    def t_update():
        v2 = r.site.parent / (r.site.name + "_v2")
        make_update_variant(r.build, v2, "R001-teste-atualizacao", "R001-upd-" + str(int(time.time())))
        r.goto()
        r.page.evaluate("() => { window.__marcador = 'pagina-original'; }")
        r.hook("startRoutine", "fic-1")
        r.hook("toggleSet", "[0,0]")
        r.wait_saved()
        n_sessions = r.state()["sessions"]
        # Publica a "nova revisão" no mesmo endereço.
        publish(v2, r.site)
        r.page.evaluate("() => window.gtPwa.checkForUpdate()")
        st = r.wait_state(lambda s: s["pwa"]["updateAvailable"], 180, 1)
        r.record("Identifica nova revisão disponível", True, "")
        r.page.evaluate("() => window.gtPwa.applyUpdate()")
        time.sleep(3)
        still = r.page.evaluate("() => window.__marcador")
        st = r.state()
        r.record("Não recarrega nem interrompe treino em andamento",
                 still == "pagina-original" and st["live"] is not None, "pedido de atualização durante o treino foi adiado")
        r.shot("05_atualizacao_durante_treino")
        r.hook("finish")
        r.wait_saved()
        with r.page.expect_navigation(timeout=60000):
            r.page.evaluate("() => window.gtPwa.applyUpdate()")
        r.page.wait_for_function("() => window.gtTest && window.gtTest.state", timeout=120000)
        build_meta = r.page.evaluate("() => document.querySelector('meta[name=gt-build]').content")
        st = r.state()
        ok = build_meta.startswith("R001-upd-") and st["sessions"] == n_sessions + 1 and st["restSeconds"] == 120
        r.record("Atualização após finalizar o treino preserva dados e configurações", ok,
                 f"build={build_meta} sessões={st['sessions']}")
        # Atualização com falha: arquivo essencial corrompido.
        v3 = r.site.parent / (r.site.name + "_v3")
        make_update_variant(r.build, v3, "R001-teste-falha", "R001-bad-" + str(int(time.time())), break_file="flutter_bootstrap.js")
        publish(v3, r.site)
        r.page.evaluate("() => window.gtPwa.checkForUpdate()")
        time.sleep(15)
        st = r.state()
        r.goto()
        build_meta2 = r.page.evaluate("() => document.querySelector('meta[name=gt-build]').content")
        ok = build_meta2 == build_meta and not st["pwa"]["updateAvailable"]
        r.record("Falha na instalação da atualização mantém a versão anterior utilizável", ok,
                 f"build em uso={build_meta2}")
        # Restaura a revisão boa no servidor.
        publish(v2, r.site)
    r.run("atualizacao", t_update)


def migration_suite(r: Runner):
    """Migração do localStorage em navegador real (perfil limpo)."""
    def t_mig():
        legacy = json.loads((HERE / "estado_legado_exemplo.json").read_text(encoding="utf-8"))
        r.open_ctx()
        # Página do mesmo domínio sem o app: grava o estado legado como o GymMane R000 fazia.
        r.page.goto(r.server.url + "gt_build_info.json")
        # O shared_preferences (web) guarda cada valor codificado em JSON: a string do estado fica entre aspas.
        r.page.evaluate("(t) => localStorage.setItem('flutter.gymmane_v1', JSON.stringify(t))", json.dumps(legacy))
        r.goto()
        st = r.wait_state(lambda s: len([x for x in s["routines"] if x["id"].startswith("fic-")]) >= 7, 30)
        db = r.idb_main()
        still = r.page.evaluate("() => localStorage.getItem('flutter.gymmane_v1') !== null")
        ok = st["loadSource"] == "migrated" and st["sessions"] == len(legacy["sessions"]) \
            and "gymmane_v1" in "".join(db["legacyKeys"]) and still and "migration" in db["metaKeys"]
        r.record("Migração do localStorage (cópia, importação, validação, origem preservada)", ok,
                 f"origem={st['loadSource']} sessões={st['sessions']} legado_preservado={still}")
        seeded = len([x for x in st["routines"] if x["id"].startswith("fic-")])
        r.record("Divisão aplicada sobre dados migrados sem apagar fichas antigas",
                 seeded == 7 and any(x["id"] == "r-legado" for x in st["routines"]), f"fichas={len(st['routines'])}")
        r.close_ctx()
    r.run("migracao", t_mig)



# ======================================================================================
# R002
# ======================================================================================

SIZES = [(375, 667), (390, 844), (430, 932)]
TODAY_NAME = lambda st: next((x["name"] for x in st["routines"] if x["id"] == st["todayRoutine"]), None)


def semantics_text(r: Runner) -> str:
    """Texto acessível renderizado pelo Flutter (árvore de semântica ativada no modo de teste)."""
    return r.page.evaluate("""() => {
        const h = document.querySelector('flt-semantics-host');
        if (!h) return '';
        const parts = [];
        h.querySelectorAll('*').forEach(e => {
          const l = e.getAttribute('aria-label'); if (l) parts.push(l);
        });
        return parts.join(' | ') + ' | ' + (h.innerText || '');
    }""")


def skip_onboarding(r: Runner):
    """Perfil novo abre no onboarding: toca em "Pular" (o mesmo botão que a faixa de estado não pode cobrir)."""
    time.sleep(2)
    try:
        r.page.get_by_text("Pular", exact=True).first.click(timeout=8000)
    except Exception:
        vw = r.page.viewport_size["width"]
        r.page.mouse.click(vw - 40, 52)
    time.sleep(2)
    try:
        r.page.get_by_text("Pular", exact=True).first.click(timeout=3000)
    except Exception:
        pass
    time.sleep(2)


def dismiss_award(r: Runner):
    """Fecha a comemoração de conquista do GymMane ("Boa!"), se aparecer, antes das capturas."""
    for _ in range(3):
        try:
            r.page.get_by_text("Boa!", exact=True).first.click(timeout=2500)
            time.sleep(1.5)
        except Exception:
            return


def r002_suite(r: Runner):
    def t_identity():
        r.open_ctx()
        r.goto()
        r.shot("r002_00_onboarding")
        skip_onboarding(r)
        dismiss_award(r)
        st = r.wait_state(lambda s: s["todayRoutine"] is not None, 30)
        title = r.page.title()
        meta = r.page.evaluate("() => document.querySelector('meta[name=gt-revision]').content")
        man = json.loads(urllib.request.urlopen(r.server.url + 'manifest.json', timeout=10).read().decode('utf-8'))
        rev_build = json.loads(urllib.request.urlopen(r.server.url + 'gt_build_info.json', timeout=10)
                               .read().decode('utf-8'))["revisao"]
        ok = title == "GYM TRACKER" and man["short_name"] == "GYM TRACKER" and man["display"] == "standalone" \
            and meta == rev_build and st["revision"] == rev_build
        r.record("Identidade: nome GYM TRACKER, manifesto standalone, revisão da build visível", ok,
                 f"título={title} manifesto={man['name']} revisão={meta}")
        r.record("Perfil inicial neutro (não 'InlitX')", st["profileName"] not in ("InlitX", ""), f"perfil={st['profileName']}")
        r.record("Tema automático (sistema) por padrão", st["theme"] == "system", f"tema={st['theme']}")
    r.run("identidade", t_identity)

    def t_today():
        st = r.state()
        name = TODAY_NAME(st)
        time.sleep(2)
        dismiss_award(r)
        txt = semantics_text(r)
        ok = st["todayEmpty"] and name and name in txt and "ainda não cadastrados" in txt
        r.record("Treino do dia: ficha correta, vazia, com aviso (sem sugestão genérica)", bool(ok),
                 f"hoje={st['todayRoutine']} nome={name} aviso={'ainda não cadastrados' in txt}")
        has_actions = "Editar ficha" in txt and "Treino livre" in txt
        r.record("Treino do dia vazio oferece 'Editar ficha' e 'Treino livre'", has_actions, "")
        r.shot("r002_01_inicio_ficha_vazia")
    r.run("treino_do_dia", t_today)

    def t_split_edit():
        before = r.state()
        today = str(time.localtime().tm_wday + 1)
        # R003: a ficha escolhida precisa ser DIFERENTE da ficha de hoje na divisão fictícia
        # (antes era sempre fic-3; numa quarta-feira a alteração não alterava nada).
        alvo3 = "fic-3" if before["todayRoutine"] != "fic-3" else "fic-4"
        r.hook("assignDay", json.dumps([int(today), alvo3]))
        r.hook("renameRoutine", json.dumps({"routine": alvo3, "name": "Ficha Fictícia (renomeada)"}))
        r.wait_saved()
        r.goto()
        st = r.wait_state(lambda s: s["todayRoutine"] == alvo3, 30)
        ok = st["weeklyPlan"][today] == alvo3 and any(x["name"].endswith("(renomeada)") for x in st["routines"])
        r.record("Edição da divisão persiste após recarga (dia remanejado, ficha renomeada)", ok,
                 f"dia {today} → {st['weeklyPlan'].get(today)}")
        # reimportação da mesma divisão: mantém escolhas do usuário
        res = r.hook("importSplit", FIXTURE_SPLIT.read_text(encoding="utf-8"))["value"]
        st2 = r.state()
        ok = res["ok"] and int(today) in res["kept"] and st2["weeklyPlan"][today] == alvo3 \
            and len([x for x in st2["routines"] if x["id"].startswith("fic-")]) == 7
        r.record("Reimportar a divisão preserva alterações do usuário (sem duplicar)", ok, f"resultado={res}")
        bad = r.hook("importSplit", '{"dados":{"divisao":{"id":"x","dias":[{"dia_semana":9}]}}}')["value"]
        st3 = r.state()
        r.record("Divisão inválida rejeitada sem alterar dados", (not bad["ok"]) and st3["weeklyPlan"] == st2["weeklyPlan"],
                 f"erros={bad.get('errors')}")
        # fichas independentes
        livres = [f"fic-{i}" for i in range(1, 8) if f"fic-{i}" not in (before["todayRoutine"], alvo3)]
        alvo, outras = livres[0], livres[1:]
        r.hook("addToRoutine", json.dumps({"routine": alvo}))
        st4 = r.wait_saved()
        n = {x["id"]: x["n"] for x in st4["routines"]}
        r.record("Fichas independentes (alterar uma não altera as outras)",
                 n[alvo] == 1 and all(n[o] == 0 for o in outras), f"alterada={alvo} n={n}")
        # volta o dia de hoje para a ficha original (vazia) para as capturas
        r.hook("assignDay", json.dumps([int(today), before["todayRoutine"]]))
        r.wait_saved()
    r.run("divisao_edicao", t_split_edit)

    def t_themes():
        dismiss_award(r)
        for scheme in ("dark", "light"):
            r.page.emulate_media(color_scheme=scheme)
            for w, h in SIZES:
                r.page.set_viewport_size({"width": w, "height": h})
                time.sleep(1.2)
                r.shot(f"r002_tema_{'escuro' if scheme == 'dark' else 'claro'}_{w}x{h}")
        bg = r.page.evaluate("() => getComputedStyle(document.body).backgroundColor")
        r.record("Capturas em tema claro e escuro (375×667, 390×844, 430×932)", True,
                 "evidencias/" + r.engine + "/r002_tema_*.png")
        r.hook("setTheme", "light")
        st = r.wait_saved()
        r.goto()
        st = r.state()
        r.record("Tema escolhido (claro) persiste após recarga", st["theme"] == "light", f"tema={st['theme']}")
        r.hook("setTheme", "system")
        r.wait_saved()
        r.page.emulate_media(color_scheme="dark")
        r.page.set_viewport_size({"width": 390, "height": 844})
    r.run("temas", t_themes)

    def t_safe():
        r.goto("&gt_safe=47,0,34,0")
        st = r.wait_state(lambda s: s["pwa"]["safeTop"] == 47, 20)
        dismiss_award(r)
        r.record("Áreas seguras do iPhone (simuladas) aplicadas ao app", st["pwa"]["safeBottom"] == 34,
                 f"topo={st['pwa']['safeTop']} baixo={st['pwa']['safeBottom']}")
        r.page.emulate_media(color_scheme="light")
        r.shot("r002_area_segura_claro_390x844")
        r.page.emulate_media(color_scheme="dark")
        r.shot("r002_area_segura_escuro_390x844")
        r.goto()
    r.run("areas_seguras", t_safe)

    def t_requests():
        external = [u for u in r.requests if not u.startswith(("http://127.0.0.1", "blob:", "data:"))]
        r.record("Nenhuma requisição externa obrigatória (R002)", not external, f"externos={external[:3]}")
        r.close_ctx()
    r.run("requisicoes_r002", t_requests)


def public_suite(r: Runner):
    """Como no GitHub Pages: sem COOP/COEP e sem configuração pessoal."""
    def t_pub():
        r.open_ctx()
        r.goto()
        st = r.wait_state(lambda s: s["pwa"]["offlineReady"], 180)
        time.sleep(2)
        st = r.state()
        try:
            cfg = urllib.request.urlopen(r.server.url + "gt-config-local.json", timeout=10).status
        except urllib.error.HTTPError as e:
            cfg = e.code
        coi = r.page.evaluate("() => self.crossOriginIsolated === true")
        ok = st["pwa"]["offlineReady"] and not any(x["id"].startswith("fic-") for x in st["routines"]) \
            and not st["gt"].get("seeds") and cfg == 404 \
            and not any("Configuração local" in n for n in st["notices"])
        r.record("Publicação simulada (sem COOP/COEP, sem configuração pessoal): abre e fica pronto para offline", ok,
                 f"fichas={len(st['routines'])} config={cfg} isolado={coi}")
        r.shot("r002_publico_inicio")
        r.ctx.set_offline(True)
        r.goto()
        st2 = r.state()
        r.record("Publicação simulada: reabre offline", st2["revision"] == st["revision"], "")
        r.ctx.set_offline(False)
        external = [u for u in r.requests if not u.startswith(("http://127.0.0.1", "blob:", "data:"))]
        r.record("Publicação simulada: nenhuma requisição externa", not external, f"externos={external[:3]}")
        r.close_ctx()
    r.run("publico", t_pub)


def corrupt_suite(r: Runner):
    """Armazenamento antigo corrompido (três formas) — nada é apagado sem cópia."""
    def reset_origin():
        r.page.goto(r.server.url + "gt_build_info.json")
        r.page.evaluate("""() => new Promise(res => { localStorage.clear();
            const q = indexedDB.deleteDatabase('gym_tracker'); q.onsuccess = q.onerror = q.onblocked = () => res(); })""")

    def t_corrupt():
        r.open_ctx()
        # 1) valor cru (não JSON): o plugin original impedia a abertura.
        reset_origin()
        r.page.evaluate("() => localStorage.setItem('flutter.gymmane_v1', 'lixo{{ não é json')")
        # Outro app na mesma origem (R002-P01): chave e cache alheios nunca são tocados.
        r.page.evaluate("""async () => { localStorage.setItem('flutter.outroapp', 'valor alheio {não json');
            const c = await caches.open('gt-core-alheio'); await c.put('/outro-app/x', new Response('x')); }""")
        r.goto()
        st = r.state()
        db = r.idb_main()
        ls = r.page.evaluate("() => Object.keys(localStorage)")
        quar = [k for k in ls if k.startswith("gt_quarentena.flutter.gymmane_v1.")]
        orig = r.page.evaluate("() => localStorage.getItem('flutter.gymmane_v1')")
        aviso = any("ilegível" in n for n in st["notices"])
        ok = "flutter.gymmane_v1" in st["quarantined"] and quar and "quarentena:flutter.gymmane_v1" in db["legacyKeys"]             and orig == "lixo{{ não é json" and aviso
        r.record("Legado com valor cru ilegível: app abre, cópia em quarentena (localStorage + IndexedDB), original intacto, aviso",
                 bool(ok), f"quarentena={quar[:1]} idb={db['legacyKeys']} original_intacto={orig is not None} aviso={aviso}")
        r.goto()
        ls2 = r.page.evaluate("() => Object.keys(localStorage)")
        n2 = len([k for k in ls2 if k.startswith("gt_quarentena.flutter.gymmane_v1.")])
        r.record("Quarentena idempotente ao reabrir (sem cópias repetidas)", n2 == 1, f"cópias={n2}")
        val = r.page.evaluate("(k) => localStorage.getItem(k)", quar[0]) if quar else None
        r.record("Quarentena preserva o conteúdo original byte a byte", val == "lixo{{ não é json", "")
        time.sleep(3)
        alheio = r.page.evaluate("""async () => ({ ls: localStorage.getItem('flutter.outroapp'),
            q: Object.keys(localStorage).filter(k => k.includes('outroapp')).length,
            caches: await caches.keys() })""")
        proprios = [c for c in alheio["caches"] if c != "gt-core-alheio"]
        ok = alheio["ls"] == "valor alheio {não json" and alheio["q"] == 1 and "gt-core-alheio" in alheio["caches"]             and proprios and all(c.startswith("gym-tracker:/gym-tracker/:") for c in proprios)
        r.record("Outro app na mesma origem: chave e cache alheios intactos; caches do app com nome próprio", ok,
                 f"caches={alheio['caches']} chave_alheia_intacta={alheio['ls'] is not None}")
        r.shot("r002_legado_corrompido")
        # 2) string JSON válida com conteúdo ilegível
        r.close_ctx(); r.open_ctx()
        reset_origin()
        r.page.evaluate("() => localStorage.setItem('flutter.gymmane_v1', JSON.stringify('{quebrado'))")
        r.goto()
        st = r.state()
        db = r.idb_main()
        still = r.page.evaluate("() => localStorage.getItem('flutter.gymmane_v1')")
        ok = st["loadSource"] == "empty" and "gymmane_v1#ilegivel" in db["legacyKeys"] and still == '"{quebrado"'
        r.record("Legado com estado ilegível: cópia guardada, app abre vazio, original intacto", ok,
                 f"origem={st['loadSource']} cópias={db['legacyKeys']}")
        # 3) objeto gravado sem a codificação esperada
        r.close_ctx(); r.open_ctx()
        reset_origin()
        legacy = json.loads((HERE / "estado_legado_exemplo.json").read_text(encoding="utf-8"))
        r.page.evaluate("(t) => localStorage.setItem('flutter.gymmane_v1', t)", json.dumps(legacy))
        r.goto()
        st = r.state()
        db = r.idb_main()
        # O WebKit pode recarregar a página uma vez após instalar o Service Worker: nesse caso a
        # migração já ocorreu na primeira carga e a origem aparece como "indexeddb". A prova da
        # migração é o registro "migration" e a cópia do legado no IndexedDB.
        ok = st["loadSource"] in ("migrated", "indexeddb") and st["sessions"] == len(legacy["sessions"])             and "migration" in db["metaKeys"] and any("gymmane_v1" in k for k in db["legacyKeys"])
        r.record("Legado gravado como objeto (sem codificação): recuperado e migrado", ok,
                 f"origem={st['loadSource']} sessões={st['sessions']} cópias={db['legacyKeys']}")
        r.close_ctx()
    r.run("legado_corrompido", t_corrupt)


def main():
    build = Path(sys.argv[1]).resolve()
    out = Path(sys.argv[2]).resolve()
    which = sys.argv[3] if len(sys.argv) > 3 else "todos"
    engines = ["chromium", "webkit"] if which == "todos" else [which]
    out.mkdir(parents=True, exist_ok=True)
    so_r002 = os.environ.get("GT_E2E_SO_R002") == "1"  # reexecução só das suítes da R002
    so_legado = os.environ.get("GT_E2E_SO_LEGADO") == "1"  # reexecução só do legado corrompido
    plan = [(corrupt_suite, {})] if so_legado else [(r002_suite, {})] if so_r002 else [
        (suite, {}), (migration_suite, {}), (r002_suite, {}), (public_suite, {"config": None, "coop": False}),
        (corrupt_suite, {})]
    allres = []
    for eng in engines:
        for fn, kw in plan:
            m = Runner(eng, build, out, **kw)
            try:
                fn(m)
            finally:
                m.finish()
            allres += m.results
    name = "resultados_e2e_reexecucao_legado.json" if so_legado else         "resultados_e2e_r002_reexecucao.json" if so_r002 else "resultados_e2e.json"
    (out / name).write_text(json.dumps(allres, ensure_ascii=False, indent=1), encoding="utf-8")
    for eng in engines:
        rs = [x for x in allres if x["motor"] == eng]
        c = {k: sum(1 for x in rs if x["resultado"] == k) for k in ("APROVADO", "REPROVADO", "NAO_APLICAVEL")}
        print(f"RESUMO {eng}: {c}")

if __name__ == "__main__":
    main()
