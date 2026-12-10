"""GYM TRACKER V1 — atualização real entre duas builds públicas no mesmo endereço (R002-P02).

Simula o iPhone que já tem a revisão anterior instalada, com perfil e foto, e recebe a nova
pelo Service Worker, no MESMO endereço (mesma origem, mesmo IndexedDB, mesmos caches).

Uso:
  python e2e_atualizacao.py <build_anterior> <build_nova> <pasta_saida> [chromium|webkit|todos]

Etapas, por motor (perfil de navegador persistente, como o app instalado):
  1. serve a build anterior em http://127.0.0.1:<porta>/gym-tracker/ e abre o app;
     o Service Worker instala e o app fica pronto para offline;
  2. grava um perfil fictício (nome, idade, peso, foto) no estado do app, com o app FECHADO
     (página auxiliar da mesma origem), e reabre o app: o perfil aparece;
  3. troca o conteúdo servido pela build nova (mesma porta) e reabre o app;
  4. confere que a nova revisão é detectada e NÃO é aplicada sozinha (o usuário confirma);
  5. aplica a atualização (a mesma função chamada pelo botão "Atualizar" da interface)
     e confere: revisão nova em uso, perfil e foto intactos, viewport com cover, caches da
     revisão anterior removidos, app abre offline.
As builds são públicas (sem ganchos de teste): nada é acionado por funções internas do app,
exceto a confirmação da atualização.
"""
import json
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from playwright.sync_api import sync_playwright

RAIZ = Path(__file__).resolve().parents[2]
PY = sys.executable
UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1")
FOTO = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

LER = """() => new Promise((res) => { const r = indexedDB.open('gym_tracker');
  r.onsuccess = () => { try { const tx = r.result.transaction('state', 'readonly');
    const g = tx.objectStore('state').get('main'); g.onsuccess = () => res(g.result ? JSON.stringify(g.result) : null);
    g.onerror = () => res(null); } catch (e) { res(null); } }; r.onerror = () => res(null); })"""
GRAVAR = """(rec) => new Promise((res) => { const r = indexedDB.open('gym_tracker');
  r.onsuccess = () => { const tx = r.result.transaction('state', 'readwrite');
    tx.objectStore('state').put(JSON.parse(rec), 'main'); tx.oncomplete = () => res(true); tx.onerror = () => res(false); };
  r.onerror = () => res(false); })"""


def porta_livre():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Servidor:
    def __init__(self, pasta, porta):
        self.p = subprocess.Popen([PY, "-I", str(RAIZ / "scripts" / "servir_local.py"), str(pasta), str(porta),
                                   "--prefixo", "gym-tracker", "--sem-coop", "--no-browser"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(50):
            try:
                socket.create_connection(("127.0.0.1", porta), 0.2).close()
                return
            except OSError:
                time.sleep(0.2)
        raise RuntimeError("servidor não subiu")

    def parar(self):
        self.p.terminate()
        self.p.wait(10)


def info(pasta):
    return json.loads((Path(pasta) / "gt_build_info.json").read_text(encoding="utf-8"))


def executar(pw, motor, anterior, nova, saida):
    res = []

    def reg(nome, ok, det):
        res.append({"motor": motor, "teste": nome, "resultado": "APROVADO" if ok else "REPROVADO", "detalhe": det})
        print(f"[{motor}] {'APROVADO ' if ok else 'REPROVADO'} {nome} — {det}", flush=True)
        return ok

    porta = porta_livre()
    url = f"http://127.0.0.1:{porta}/gym-tracker/"
    perfil_dir = Path(tempfile.mkdtemp(prefix=f"gt_upd_{motor}_"))
    opts = dict(viewport={"width": 393, "height": 852}, device_scale_factor=3, has_touch=True,
                locale="pt-BR", user_agent=UA)
    if motor == "chromium":
        opts["is_mobile"] = True
    ev = saida / motor
    ev.mkdir(parents=True, exist_ok=True)
    srv = Servidor(anterior, porta)
    ctx = getattr(pw, motor).launch_persistent_context(str(perfil_dir), **opts)
    ctx.add_init_script("Object.defineProperty(Navigator.prototype, 'platform', {get: () => 'iPhone'});")
    erros = []
    try:
        p = ctx.pages[0] if ctx.pages else ctx.new_page()
        p.on("pageerror", lambda e: erros.append(str(e)[:200]))

        def estado():
            return json.loads(p.evaluate("() => window.gtPwa ? window.gtPwa.stateJson() : '{}'"))

        def esperar(cond, t=90):
            fim = time.time() + t
            while time.time() < fim:
                try:
                    s = estado()
                    if cond(s):
                        return s
                except Exception:
                    pass
                time.sleep(1)
            return estado()

        def revisao():
            return p.evaluate("() => (document.querySelector('meta[name=gt-revision]') || {}).content || null")

        # 1. revisão anterior instalada
        p.goto(url, wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        s = esperar(lambda s: s.get("swActive") and s.get("coreReady"))
        rev_ant = info(anterior)["revisao"]
        reg("Revisão anterior instalada e pronta para offline", revisao() == rev_ant and bool(s.get("coreReady")),
            f"revisão={revisao()} sw={s.get('swActive')} essenciais_em_cache={s.get('coreReady')}")
        time.sleep(4)

        # 2. perfil fictício gravado com o app fechado (página auxiliar da mesma origem)
        p.goto(url + "manifest.json", wait_until="load")
        bruto = p.evaluate(LER)
        if not bruto:
            raise RuntimeError("estado do app não encontrado no IndexedDB")
        rec = json.loads(bruto)
        st = json.loads(rec["text"])
        st.setdefault("profile", {})
        st["profile"].update({"name": "Atleta Ficticio", "age": 33, "w": 70.5, "photo": FOTO})
        rec["text"] = json.dumps(st, ensure_ascii=False)
        p.evaluate(GRAVAR, json.dumps(rec, ensure_ascii=False))
        p.goto(url, wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        time.sleep(5)
        antes = json.loads(json.loads(p.evaluate(LER))["text"])["profile"]
        reg("Perfil fictício com foto presente na revisão anterior",
            antes.get("name") == "Atleta Ficticio" and antes.get("photo") == FOTO,
            f"nome={antes.get('name')} idade={antes.get('age')} peso={antes.get('w')} foto={len(antes.get('photo') or '')}B")
        caches_ant = p.evaluate("() => caches.keys()")
        p.screenshot(path=str(ev / "1_revisao_anterior.png"))

        # 3. o endereço passa a servir a build nova
        srv.parar()
        srv = Servidor(nova, porta)
        rev_nova = info(nova)["revisao"]
        p.reload(wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        erros_antes = list(erros)
        erros.clear()
        s = esperar(lambda s: s.get("updateAvailable"), t=20)
        como = "ao abrir"
        if not s.get("updateAvailable"):
            # mesma verificação feita quando o app volta ao primeiro plano e pelo botão "Verificar atualizações"
            p.evaluate("() => window.gtPwa.checkForUpdate()")
            s = esperar(lambda s: s.get("updateAvailable"), t=120)
            como = "na verificação de retorno ao primeiro plano"
        ainda = revisao()
        reg("Nova revisão detectada pelo Service Worker", bool(s.get("updateAvailable")),
            f"nova={s.get('newRevision')} build={s.get('newBuild')} ({como})")
        reg("Atualização não é aplicada sem confirmação do usuário", ainda == rev_ant,
            f"revisão em uso antes de confirmar={ainda}")
        time.sleep(3)
        p.screenshot(path=str(ev / "2_aviso_nova_versao.png"))

        # 5. confirmação (mesma função do botão Atualizar) → recarga na revisão nova
        try:
            with p.expect_event("load", timeout=60000):
                p.evaluate("() => window.gtPwa.applyUpdate()")
        except Exception:
            p.reload(wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        erros.clear()  # daqui em diante, só a revisão nova
        esperar(lambda s: s.get("swActive") and s.get("coreReady"))
        time.sleep(5)
        reg("Revisão nova em uso após confirmar", revisao() == rev_nova, f"revisão={revisao()}")
        depois = json.loads(json.loads(p.evaluate(LER))["text"])["profile"]
        reg("Perfil e foto preservados na atualização",
            all(depois.get(k) == antes.get(k) for k in ("name", "age", "w", "photo")),
            f"nome={depois.get('name')} idade={depois.get('age')} peso={depois.get('w')} foto={len(depois.get('photo') or '')}B")
        metas = p.evaluate("() => [...document.querySelectorAll('meta[name=viewport]')].map(m => m.content)")
        reg("Viewport com viewport-fit=cover na revisão nova", len(metas) == 1 and "viewport-fit=cover" in metas[0],
            f"metas={metas}")
        caches_dep = p.evaluate("() => caches.keys()")
        b_ant = info(anterior)["build"]
        reg("Caches da revisão anterior removidos (só os do GYM TRACKER)",
            not any(b_ant in c for c in caches_dep) and all(c.startswith("gym-tracker:") for c in caches_dep),
            f"antes={len(caches_ant)} depois={caches_dep}")
        p.screenshot(path=str(ev / "3_revisao_nova.png"))

        # offline na revisão nova
        erros_nova = list(erros)
        srv.parar()
        srv = None
        p.reload(wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=120000)
        time.sleep(4)
        off = json.loads(json.loads(p.evaluate(LER))["text"])["profile"]
        reg("Revisão nova abre sem servidor (offline) com o perfil", revisao() == rev_nova and off.get("name") == "Atleta Ficticio",
            f"revisão={revisao()} nome={off.get('name')}")
        crit = [e for e in erros_nova if "404" not in e]
        reg("Sem exceções não tratadas na revisão nova (online)", not crit,
            f"{crit[:3] or 'nenhuma'}; na revisão anterior: {len(erros_antes)} (registro)")
    except Exception as e:
        reg("execução", False, f"{type(e).__name__}: {e}"[:300])
    finally:
        ctx.close()
        if srv:
            srv.parar()
        shutil.rmtree(perfil_dir, ignore_errors=True)
    return res


def main():
    a = sys.argv[1:]
    if len(a) < 3:
        sys.exit(__doc__)
    anterior, nova, saida = Path(a[0]), Path(a[1]), Path(a[2])
    eng = a[3] if len(a) > 3 else "todos"
    saida.mkdir(parents=True, exist_ok=True)
    todos = []
    with sync_playwright() as pw:
        for m in (["chromium", "webkit"] if eng == "todos" else [eng]):
            todos += executar(pw, m, anterior, nova, saida)
    (saida / "resultados_atualizacao.json").write_text(json.dumps(todos, ensure_ascii=False, indent=1), encoding="utf-8")
    for m in sorted({r["motor"] for r in todos}):
        rs = [r for r in todos if r["motor"] == m]
        print(f"RESUMO {m}: {sum(r['resultado'] == 'APROVADO' for r in rs)}/{len(rs)} aprovados")
    sys.exit(0 if all(r["resultado"] == "APROVADO" for r in todos) else 1)


if __name__ == "__main__":
    main()
