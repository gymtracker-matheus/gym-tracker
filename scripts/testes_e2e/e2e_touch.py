"""GYM TRACKER V1 — testes de interação por TOQUE (R002-P02).

Diferença em relação aos testes anteriores:
  • a árvore de acessibilidade fica DESLIGADA (como num iPhone sem VoiceOver). Com ela ligada,
    os cliques iam para elementos DOM de acessibilidade e não passavam pelo caminho real
    (toque → coordenadas → canvas → hit test do Flutter);
  • todo acionamento é um evento de TOQUE real (touchscreen.tap) em coordenadas físicas:
    centro e extremidades internas dos botões;
  • o gancho da build de teste só LOCALIZA widgets (posição e se o centro recebe o toque no
    hit test); ele não aciona nada;
  • emulação de telas de iPhone (tamanho, densidade de pixels, áreas seguras simuladas) e
    mudanças de viewport (teclado virtual simulado) no meio do uso.

Uso:
  python e2e_touch.py <URL_build_de_teste> <pasta_saida> [chromium|webkit|todos] [--perfis a,b,c]

Somente dados fictícios.
"""
import base64
import json
import re
import shutil
import struct
import sys
import tempfile
import time
import traceback
import zlib
from pathlib import Path

from playwright.sync_api import sync_playwright

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

IPHONE_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 "
             "(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1")
VIEWPORT_META ="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover"

# nome: (largura, altura, dpr, área segura topo,direita,baixo,esquerda)
PERFIS = {
    "iphone15": (393, 852, 3, "59,0,34,0"),
    "iphone16promax": (440, 956, 3, "62,0,34,0"),
    "iphoneSE": (375, 667, 2, "20,0,0,0"),
    "semareasegura": (390, 844, 2, "0,0,0,0"),
}


def png_ficticio():
    """PNG 64×64 de cor sólida (foto de perfil fictícia), gerado aqui mesmo."""
    w = h = 64
    raw = b"".join(b"\x00" + bytes([40, 160, 120]) * w for _ in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


class Falha(AssertionError):
    pass


class Runner:
    def __init__(self, engine, url, out, perfil):
        self.engine, self.url, self.out, self.perfil = engine, url, out, perfil
        self.w, self.h, self.dpr, self.safe = PERFIS[perfil]
        self.safe_top = float(self.safe.split(",")[0])
        self.results, self.errors = [], []
        self.ev = out / "evidencias" / f"{engine}_{perfil}"
        self.ev.mkdir(parents=True, exist_ok=True)
        self.pw = sync_playwright().start()
        self.bt = getattr(self.pw, engine)
        self.browser = self.bt.launch()
        self.ctx = self.page = None
        self.taps = 0
        self.scrolls = 0

    # ---------- infraestrutura ----------
    def record(self, name, ok, detail=""):
        status = "APROVADO" if ok else "REPROVADO"
        self.results.append({"motor": self.engine, "perfil": self.perfil, "teste": name, "resultado": status,
                             "detalhe": str(detail)[:700]})
        print(f"[{self.engine}/{self.perfil}] {status:9s} {name} — {str(detail)[:260]}", flush=True)

    def run(self, name, fn):
        try:
            detail = fn()
            self.record(name, True, detail or "")
        except Exception as e:
            self.record(name, False, f"{type(e).__name__}: {e}".replace("\n", " ")[:500])
            traceback.print_exc()
            self.shot("falha_" + re.sub(r"\W+", "_", name)[:60])

    def shot(self, name):
        try:
            self.page.screenshot(path=str(self.ev / f"{name}.png"))
        except Exception:
            pass

    def new_ctx(self):
        if self.ctx:
            self.ctx.close()
        # Agente de usuário de iPhone: o Flutter escolhe por ele os caminhos específicos do iOS
        # (edição de texto, medidas da janela, inputmode do teclado, build JavaScript como no Safari).
        opts = dict(viewport={"width": self.w, "height": self.h}, device_scale_factor=self.dpr, has_touch=True,
                    locale="pt-BR", service_workers="block", user_agent=IPHONE_UA)
        if self.engine == "chromium":
            opts["is_mobile"] = True
        self.ctx = self.browser.new_context(**opts)
        # O Flutter identifica o iOS por navigator.platform ("iPhone").
        self.ctx.add_init_script("Object.defineProperty(Navigator.prototype, 'platform', {get: () => 'iPhone'});")
        self.page = self.ctx.new_page()
        self.page.set_default_timeout(30000)
        self.page.on("pageerror", lambda e: self.errors.append(f"pageerror: {e}"[:300]))
        self.page.on("console", lambda m: m.type == "error" and self.errors.append(m.text[:300]))

    def goto(self):
        q = f"?gt_test=1&gt_toque=1&gt_safe={self.safe}"
        self.page.goto(self.url + q, wait_until="load")
        self.page.wait_for_function("() => window.gtTest && window.gtTest.rects", timeout=180000)
        time.sleep(2.5)

    # ---------- localização (sem acionar nada) ----------
    def rects(self, label):
        return json.loads(self.page.evaluate("(a) => window.gtTest.rects(a)", label))

    def visible(self, label, hittable=True):
        out = []
        for r in self.rects(label):
            cx, cy = r["x"] + r["w"] / 2, r["y"] + r["h"] / 2
            if r["w"] <= 0 or r["h"] <= 0 or not (0 <= cx <= self.w and 0 <= cy <= self.h):
                continue
            if hittable and not r["hittable"]:
                continue
            out.append(r)
        return out

    def find(self, labels, timeout=12, hittable=True, pick=None):
        labels = [labels] if isinstance(labels, str) else labels
        end = time.time() + timeout
        start = time.time()
        rolagens = 0
        while time.time() < end:
            for lab in labels:
                vs = self.visible(lab, hittable)
                if vs:
                    return pick(vs) if pick else vs[0]
            # Desenhado, mas coberto (ex.: abaixo da barra de botões numa tela pequena): rola com o dedo,
            # como o usuário faria, e procura de novo.
            if hittable and rolagens < 3 and time.time() - start > 1.5:
                cobertos = [r for lab in labels for r in self.rects(lab)
                            if r["w"] > 0 and self.h * 0.45 < r["y"] < self.h * 3 and 0 <= r["x"] <= self.w]
                if cobertos:
                    self.drag(self.w / 2, self.h * 0.6, self.w / 2, self.h * 0.3)
                    self.scrolls += 1
                    rolagens += 1
                    time.sleep(0.6)
                    continue
            time.sleep(0.3)
        raw = {lab: self.rects(lab)[:2] for lab in labels}
        raise Falha(f"não encontrado na tela: {labels} (bruto: {json.dumps(raw, ensure_ascii=False)[:300]})")

    def gone(self, labels, timeout=8):
        labels = [labels] if isinstance(labels, str) else labels
        end = time.time() + timeout
        while time.time() < end:
            if not any(self.visible(l, hittable=False) for l in labels):
                return True
            time.sleep(0.3)
        raise Falha(f"continua na tela: {labels}")

    def texts(self, key):
        return json.loads(self.page.evaluate("(a) => window.gtTest.texts(a)", key))

    # ---------- toque ----------
    def tap_xy(self, x, y):
        self.page.touchscreen.tap(x, y)
        self.taps += 1
        time.sleep(0.6)

    def tap(self, labels, where="centro", area=None, timeout=12, pick=None, hittable=True):
        """Toca no texto/chave dado. `area` (opcional) é o retângulo do botão inteiro."""
        r = area or self.find(labels, timeout=timeout, pick=pick, hittable=hittable)
        x0, y0, w, h = r["x"], r["y"], r["w"], r["h"]
        pts = {
            "centro": (x0 + w / 2, y0 + h / 2),
            "esquerda": (x0 + min(10, w * 0.12), y0 + h / 2),
            "direita": (x0 + w - min(10, w * 0.12), y0 + h / 2),
            "topo": (x0 + w / 2, y0 + min(8, h * 0.18)),
            "base": (x0 + w / 2, y0 + h - min(8, h * 0.18)),
        }
        x, y = pts[where]
        self.tap_xy(x, y)
        return x, y

    def drag(self, x0, y0, x1, y1, steps=12):
        """Arrasto de dedo (eventos de ponteiro do tipo touch) para rolar listas."""
        self.page.evaluate("""([x0, y0, x1, y1, n]) => {
            const t = document.elementFromPoint(x0, y0);
            const ev = (type, x, y) => t.dispatchEvent(new PointerEvent(type, {bubbles: true, cancelable: true,
                composed: true, pointerId: 7, pointerType: 'touch', isPrimary: true, clientX: x, clientY: y,
                buttons: type === 'pointerup' ? 0 : 1, pressure: type === 'pointerup' ? 0 : 0.5}));
            ev('pointerdown', x0, y0);
            for (let i = 1; i <= n; i++) ev('pointermove', x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n);
            ev('pointerup', x1, y1);
        }""", [x0, y0, x1, y1, steps])
        time.sleep(1.0)

    # ---------- estado salvo (IndexedDB) ----------
    def saved(self):
        txt = self.page.evaluate("""() => new Promise((res) => { const r = indexedDB.open('gym_tracker');
            r.onsuccess = () => { try { const tx = r.result.transaction('state', 'readonly');
              const g = tx.objectStore('state').get('main'); g.onsuccess = () => res(g.result ? g.result.text : null);
              g.onerror = () => res(null); } catch (e) { res(null); } }; r.onerror = () => res(null); })""")
        return json.loads(txt) if txt else {}

    def wait_saved(self, cond, timeout=10, what="estado"):
        end = time.time() + timeout
        last = {}
        while time.time() < end:
            last = self.saved()
            try:
                if cond(last):
                    return last
            except Exception:
                pass
            time.sleep(0.5)
        raise Falha(f"{what} não gravado; perfil salvo={json.dumps(last.get('profile', {}), ensure_ascii=False)[:300]}")

    # ---------- verificações ----------
    def check_viewport(self):
        info = self.page.evaluate("""() => ({ metas: [...document.querySelectorAll('meta[name=viewport]')].map(m => m.content),
            fixes: JSON.parse(window.gtPwa.viewportJson()).viewportFixes, loader: !!document.getElementById('gm-loader') })""")
        if info["metas"] != [VIEWPORT_META]:
            raise Falha(f"viewport alterada: {info['metas']}")
        if info["loader"]:
            raise Falha("tela de carregamento ainda presente sobre o app")
        return f"meta={info['metas'][0]!r} correções_aplicadas={info['fixes']}"

    def check_no_dom_interceptor(self):
        bad = self.page.evaluate("""([w, h]) => { const out = [];
            for (const fy of [0.03, 0.1, 0.3, 0.5, 0.7, 0.9, 0.97]) for (const fx of [0.05, 0.5, 0.95]) {
              const x = w * fx, y = h * fy; const e = document.elementFromPoint(x, y);
              const ok = e && (e.closest('flutter-view') || e.tagName.toLowerCase() === 'flutter-view' ||
                               e.closest('flt-glass-pane'));
              if (!ok) out.push(`${Math.round(x)},${Math.round(y)}:${e ? e.tagName + '#' + e.id : 'nada'}`); }
            return out; }""", [self.w, self.h])
        if bad:
            raise Falha(f"elementos fora do app recebendo toques: {bad}")
        return "21 pontos da tela: todos chegam ao app"

    def check_hits_consistent(self, labels):
        bad = []
        for lab in labels:
            for r in self.rects(lab):
                cx, cy = r["x"] + r["w"] / 2, r["y"] + r["h"] / 2
                if 0 <= cx <= self.w and 0 <= cy <= self.h and r["w"] > 0 and not r["hittable"]:
                    bad.append(lab)
        if bad:
            raise Falha(f"centro visível mas não tocável (sobreposição invisível?): {bad}")

    # ---------- fluxos ----------
    def onboarding(self):
        foto = self.ev.parent / "foto_ficticia.png"
        foto.write_bytes(png_ficticio())
        p = self.page

        # Boas-vindas → Próximo (toque no centro)
        self.tap(["PRÓXIMO", "Próximo"])
        self.find(["Seu nome"], hittable=False)

        # 1. Nome: toque no campo → foco no campo de texto do navegador → digitação
        self.tap("Seu nome", hittable=False)  # dica do campo: o toque é do campo de texto
        p.wait_for_function("() => { const a = document.activeElement; return a && /INPUT|TEXTAREA/.test(a.tagName); }",
                            timeout=8000)
        # teclado virtual simulado: a viewport encolhe e volta, no meio da edição
        p.set_viewport_size({"width": self.w, "height": int(self.h * 0.6)})
        time.sleep(0.8)
        p.keyboard.type("Atleta Ficticio", delay=30)
        p.set_viewport_size({"width": self.w, "height": self.h})
        time.sleep(1.0)
        self.find(["Olá, Atleta Ficticio", "Olá, Atleta Ficticio!"], hittable=False)
        # Próximo tocado perto da borda direita, depois do teclado "fechar"
        self.tap(["PRÓXIMO", "Próximo"], where="direita")
        self.wait_saved(lambda s: s["profile"]["name"] == "Atleta Ficticio", what="nome")

        # Voltar (botão só com ícone, à esquerda de Próximo) e avançar de novo: o nome continua
        # O botão Voltar é o círculo de 56 px na margem esquerda (24 px) da barra inferior.
        nxt = self.find(["MAIS TARDE", "Mais tarde"])
        self.tap_xy(24 + 28, nxt["y"] + nxt["h"] / 2)
        self.find(["PASSO 1 DE 6", "PASSO 1 DE 7"], hittable=False)
        self.find(["Olá, Atleta Ficticio", "Olá, Atleta Ficticio!"], hittable=False)
        self.tap(["PRÓXIMO", "Próximo"], where="base")

        # 2. Foto: toque na foto → seletor de arquivo (galeria) → foto salva
        # A foto é um círculo sem texto, logo acima do "PASSO 2": o centro fica ~126 px acima dele.
        passo = self.find(["PASSO 2 DE 6", "PASSO 2 DE 7"], hittable=False)
        self.tap_xy(self.w / 2, passo["y"] - 126)
        self.find(["Escolher da galeria"])
        try:
            with p.expect_file_chooser(timeout=8000) as fc:
                self.tap("Escolher da galeria")
            fc.value.set_files(str(foto))
        except Exception as e:
            raise Falha(f"seletor de foto não abriu pelo toque: {e}")
        self.wait_saved(lambda s: len(s["profile"].get("photo") or "") > 100, what="foto")
        self.tap(["PRÓXIMO", "Próximo"])

        # 3. Unidades
        self.tap("kg")
        self.tap(["PRÓXIMO", "Próximo"], where="esquerda")

        # 4. Corpo: idade digitada (entrada numérica), altura e peso pela régua com "Definir"
        self.tap("Masculino")
        self.tap("Idade")
        self.find(["Digitar valor"])
        self.tap("Digitar valor")
        mode = p.wait_for_function("""() => { const a = document.activeElement;
            return a && /INPUT|TEXTAREA/.test(a.tagName) ? (a.getAttribute('inputmode') || a.type || 'text') : null; }""",
                                   timeout=8000).json_value()
        if mode not in ("decimal", "numeric", "number", "tel"):
            html = p.evaluate("() => document.activeElement.outerHTML.slice(0, 300)")
            raise Falha(f"campo numérico abriu teclado '{mode}': {html}")
        p.keyboard.press("Control+A")
        p.keyboard.type("31")
        self.tap(["DEFINIR", "Definir"], pick=lambda vs: vs[-1])  # botão do diálogo (o mais recente)
        self.gone(["Digitar valor"])
        self.wait_saved(lambda s: s["profile"]["age"] == 31, what="idade 31")

        self.tap("Altura")
        self.find(["Digitar valor"])
        self.tap(["DEFINIR", "Definir"], where="esquerda")
        self.gone(["Digitar valor"])

        self.tap("Peso")
        self.find(["Digitar valor"])
        self.tap("Digitar valor")
        p.wait_for_function("() => { const a = document.activeElement; return a && /INPUT|TEXTAREA/.test(a.tagName); }",
                            timeout=8000)
        p.keyboard.press("Control+A")
        p.keyboard.type("72,5")
        p.keyboard.press("Enter")
        self.gone(["Digitar valor"])
        self.wait_saved(lambda s: abs(float(s["profile"]["w"]) - 72.5) < 0.01, what="peso 72,5")

        # De novo pela régua: Definir tocado na borda direita e no topo
        self.tap("Peso")
        self.find(["Digitar valor"])
        self.tap(["DEFINIR", "Definir"], where="direita")
        self.gone(["Digitar valor"])
        self.tap("Idade")
        self.find(["Digitar valor"])
        self.tap(["DEFINIR", "Definir"], where="topo")
        self.gone(["Digitar valor"])
        self.check_hits_consistent(["Idade", "Altura", "Peso", "PRÓXIMO"])
        self.tap(["PRÓXIMO", "Próximo"])

        # 5. Frequência semanal: o "5" pequeno (círculo), não o número grande
        self.tap("5", pick=lambda vs: min(vs, key=lambda r: r["w"] * r["h"]))
        self.wait_saved(lambda s: s["profile"]["goal"] == 5, what="frequência 5")
        self.tap(["PRÓXIMO", "Próximo"])

        # 6. Local e equipamentos
        self.tap("Academia")
        self.tap("Halteres")  # desmarca halteres na academia
        # etapa extra de desempenho (aparelho lento) quando existir
        for _ in range(2):
            if self.visible("COMECE AGORA") or self.visible("Comece agora"):
                break
            self.tap(["PRÓXIMO", "Próximo"])
        self.tap(["COMECE AGORA", "Comece agora"])
        s = self.wait_saved(lambda s: s.get("places") and s["profile"]["name"] == "Atleta Ficticio", timeout=15,
                            what="locais")
        places = s.get("places")
        gear = sorted({e for pl in places for e in (pl.get("e") or [])}) if isinstance(places, list) else places
        if not gear:
            raise Falha(f"local salvo sem equipamentos: {places}")
        prof = s["profile"]
        if "Dumbbell" in gear:
            raise Falha(f"equipamento desmarcado foi salvo: {gear}")
        return (f"nome={prof['name']} idade={prof['age']} peso={prof["w"]} meta={prof["goal"]} "
                f"foto={len(prof.get('photo') or '')}B locais={len(places)} equipamentos={len(gear)} (sem Dumbbell) toques={self.taps} rolagens_com_dedo={self.scrolls}")

    def dismiss_award(self):
        """Comemoração de conquista ("Boa!"): fechada com um toque, como o usuário faria."""
        for _ in range(3):
            if self.visible("Boa!"):
                self.tap("Boa!")
                time.sleep(1.2)
            else:
                return

    def pular(self):
        self.tap(["PRÓXIMO", "Próximo"])
        self.tap("Pular", where="direita")
        time.sleep(2)
        self.dismiss_award()
        self.find(["HOJE"], hittable=False, timeout=15)
        return "Pular encerra a configuração e abre a tela inicial"

    # Barra inferior só com ícones: 5 posições iguais, acima da área segura inferior.
    ABAS = {"INÍCIO": 0.17, "PROGRESSO": 0.34, "TREINAR": 0.5, "EXERCÍCIOS": 0.66, "PERFIL": 0.83}
    CONFERE = {"INÍCIO": ["HOJE"], "PERFIL": ["@atletaficticio", "Atleta Ficticio"],
               "PROGRESSO": ["Progresso", "PROGRESSO", "Esta semana", "ESTA SEMANA"],
               "EXERCÍCIOS": ["Exercícios", "EXERCÍCIOS", "Biblioteca", "BIBLIOTECA"]}

    def tab(self, lab):
        self.dismiss_award()
        safe_bottom = float(self.safe.split(",")[2])
        self.tap_xy(self.w * self.ABAS[lab], self.h - safe_bottom - 51)
        time.sleep(1.2)
        if lab in self.CONFERE:
            self.find(self.CONFERE[lab], hittable=False, timeout=8)

    def navegacao(self):
        vistos = []
        for lab in ["PERFIL", "PROGRESSO", "EXERCÍCIOS", "INÍCIO"]:
            self.tab(lab)
            vistos.append(lab)
        # rolagem: arrasto com o dedo na lista de exercícios
        self.tab("EXERCÍCIOS")
        probe = ["Supino reto com barra", "Agachamento livre", "Levantamento terra"]
        def pos():
            for lab in probe:
                rs = self.visible(lab, hittable=False)
                if rs:
                    return lab, rs[0]["y"]
            return None, None
        lab0, y0 = pos()
        self.drag(self.w / 2, self.h * 0.75, self.w / 2, self.h * 0.35)
        lab1, y1 = pos()
        if (lab0, y0) == (lab1, y1):
            raise Falha(f"lista não rolou ({lab0} em {y0})")
        self.tab("INÍCIO")
        return f"abas tocadas (ícones): {vistos}; lista rolou ({lab0}: {y0} → {y1})"

    def gear(self):
        """Engrenagem (sem rótulo) no topo da aba Perfil: abaixo da área segura e da faixa de estado."""
        self.tab("PERFIL")
        self.tap_xy(self.w - 36, self.safe_top + 46)
        self.find(["Configurações", "CONFIGURAÇÕES"], hittable=False)

    def configuracoes(self):
        """Perfil › Editar perfil: os dados da configuração inicial continuam editáveis (e a foto, preservada)."""
        self.tab("PERFIL")
        self.tap(["Editar perfil", "EDITAR PERFIL"])
        self.find(["Seu perfil"], hittable=False)
        self.find(["Atleta Ficticio"], hittable=False, pick=lambda vs: max(vs, key=lambda q: q["y"]))
        for lab in ["Remover foto", "Idade", "Altura", "Peso"]:
            self.find([lab])  # tocável; numa tela pequena, rola a folha com o dedo até ele
        self.shot("editar_perfil")
        # fecha a folha arrastando para baixo com o dedo (o primeiro arrasto pode só rolar a folha ao topo)
        # Para assim que o botão "Editar perfil" da tela Perfil voltar a ser tocável: um arrasto a mais
        # puxaria a própria tela Perfil (que abre o resumo do mês).
        for _ in range(3):
            if self.visible("Editar perfil"):
                break
            self.drag(self.w / 2, self.h * 0.25, self.w / 2, self.h - 10)
            time.sleep(1.2)
        if not self.visible("Editar perfil"):
            raise Falha("a folha Editar perfil não fechou com o arrasto")
        s = self.saved()
        if len(s["profile"].get("photo") or "") < 100:
            raise Falha("foto de perfil perdida")
        return "Editar perfil abre por toque com nome, idade, altura, peso e foto; fecha arrastando; foto preservada"

    def stable(self, label, timeout=10):
        """Posição só depois que a animação de abertura da tela termina (duas medidas iguais seguidas)."""
        last = None
        end = time.time() + timeout
        while time.time() < end:
            r = self.find(label, hittable=False)
            if last and all(abs(r[k] - last[k]) < 0.01 for k in ("x", "y", "w", "h")):
                return r
            last = r
            time.sleep(0.4)
        raise Falha(f"{label} não parou de se mover")

    def diagnostico(self, resize=False):
        """Abre o diagnóstico de toque pela navegação real e toca nos 9 alvos (centro e bordas)."""
        p = self.page
        if not self.visible("gt-touch-area", hittable=False):
            self.tab("INÍCIO")
            self.gear()
            self.tap("Dados e cópia de segurança")
            self.tap("Dados e segurança", pick=lambda vs: max(vs, key=lambda q: q["y"]))
            for _ in range(10):
                if self.visible("Diagnóstico de toque"):
                    break
                self.drag(self.w / 2, self.h * 0.8, self.w / 2, self.h * 0.3)
            self.tap("Diagnóstico de toque")
        area = self.stable("gt-touch-area")
        if resize:
            p.set_viewport_size({"width": self.w, "height": int(self.h * 0.55)})
            time.sleep(1)
            p.set_viewport_size({"width": self.w, "height": self.h})
            time.sleep(1.5)
            area = self.stable("gt-touch-area")
        worst = worst_dom = 0.0
        n = 0
        for fy in (0.08, 0.5, 0.92):
            for fx in (0.12, 0.5, 0.88):
                cx, cy = area["x"] + area["w"] * fx, area["y"] + area["h"] * fy
                for dx, dy in ((0, 0), (18, 0), (0, -18)):
                    self.tap_xy(cx + dx, cy + dy)
                    lines = " ".join(self.texts("gt-touch-report"))
                    m = re.search(r"desvio app × centro do alvo = \((-?[\d.]+), (-?[\d.]+)\)", lines)
                    d = re.search(r"diferença \((-?[\d.]+), (-?[\d.]+)\)", lines)
                    if not m:
                        raise Falha(f"relatório sem desvio: {lines[:200]}")
                    ex, ey = float(m.group(1)) - dx, float(m.group(2)) - dy
                    worst = max(worst, abs(ex), abs(ey))
                    if d:
                        worst_dom = max(worst_dom, abs(float(d.group(1))), abs(float(d.group(2))))
                    n += 1
        self.shot("diagnostico" + ("_apos_redimensionar" if resize else ""))
        if worst > 1.5:
            raise Falha(f"toque desalinhado: maior desvio {worst:.1f}px")
        if worst_dom > 1.5:
            raise Falha(f"posição do app diferente da do navegador: {worst_dom:.1f}px")
        return f"{n} toques; maior desvio app×alvo={worst:.2f}px; app×navegador={worst_dom:.2f}px"

    def execute(self):
        self.new_ctx()
        self.goto()
        self.run("Viewport estável após iniciar (viewport-fit=cover mantido)", self.check_viewport)
        self.run("Nenhuma camada fora do app intercepta toques", self.check_no_dom_interceptor)
        self.run("Configuração inicial completa só com toques (6 etapas)", self.onboarding)
        self.run("Navegação inferior e rolagem por toque", self.navegacao)
        self.run("Dados do perfil visíveis em Configurações", self.configuracoes)
        self.run("Diagnóstico: toques alinhados (9 alvos, centro e bordas)", self.diagnostico)
        self.run("Diagnóstico: alinhados após teclado abrir/fechar (viewport muda)", lambda: self.diagnostico(True))
        self.run("Viewport continua estável após o uso", self.check_viewport)
        # perfil novo: Pular
        self.new_ctx()
        self.goto()
        self.run("Pular na configuração inicial", self.pular)
        crit = [e for e in self.errors if "Exception" in e or "pageerror" in e]
        self.record("Sem exceções não tratadas", not crit, crit[:3] or "nenhuma")

    def finish(self):
        try:
            if self.ctx:
                self.ctx.close()
            self.browser.close()
        finally:
            self.pw.stop()


def main():
    a = sys.argv[1:]
    if len(a) < 2:
        sys.exit(__doc__)
    url, out = a[0].rstrip("/") + "/", Path(a[1])
    eng = a[2] if len(a) > 2 and not a[2].startswith("--") else "todos"
    perfis = list(PERFIS)
    if "--perfis" in a:
        perfis = a[a.index("--perfis") + 1].split(",")
    out.mkdir(parents=True, exist_ok=True)
    engines = ["chromium", "webkit"] if eng == "todos" else [eng]
    results = []
    for e in engines:
        for pf in perfis:
            r = Runner(e, url, out, pf)
            try:
                r.execute()
            except Exception as ex:
                r.record("execução", False, f"{type(ex).__name__}: {ex}")
                traceback.print_exc()
            finally:
                results += r.results
                r.finish()
    (out / "resultados_toque.json").write_text(json.dumps(results, ensure_ascii=False, indent=1), encoding="utf-8")
    for e in engines:
        for pf in perfis:
            rs = [x for x in results if x["motor"] == e and x["perfil"] == pf]
            ok = sum(1 for x in rs if x["resultado"] == "APROVADO")
            print(f"RESUMO {e}/{pf}: {ok}/{len(rs)} aprovados")
    bad = [x for x in results if x["resultado"] != "APROVADO"]
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
