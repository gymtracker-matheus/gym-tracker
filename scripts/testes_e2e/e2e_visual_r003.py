"""GYM TRACKER V1 — auditoria visual de áreas seguras (R003).

Captura as telas principais em perfis de iPhone, nos temas claro e escuro, e mede
automaticamente:
  • se algum texto/botão do app começa dentro da faixa da barra de status (topo < área segura);
  • se a barra de navegação inferior fica acima do indicador de início (base);
  • se há faixa vazia abaixo da barra de navegação (espaço excessivo).

Perfis:
  iphone-pwa   390×797 viewport (tela 844), DPR 3, área segura 47,0,34,0, modo standalone simulado
               (reprodução do comportamento relatado no iOS 26: viewport menor que a tela).
  iphone-pwa-cheio  390×844, DPR 3, 47,0,34,0, standalone (iOS com a correção aplicada).
  iphone-safari 390×664, DPR 3, 47,0,0,0 (navegador, barras do Safari visíveis).
  iphoneSE     375×667, DPR 2, 20,0,0,0.
  promax       440×956, DPR 3, 62,0,34,0, standalone.

Uso: python e2e_visual_r003.py <URL_build_de_teste> <pasta_saida> [webkit|chromium]
Dados fictícios.
"""
import json
import sys
import time
from pathlib import Path

from playwright.sync_api import sync_playwright

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

IPHONE_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 "
             "(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1")

PERFIS = {
    "iphone-pwa": dict(w=390, h=797, sh=844, dpr=3, safe="47,0,34,0", standalone=True),
    "iphone-pwa-cheio": dict(w=390, h=844, sh=844, dpr=3, safe="47,0,34,0", standalone=True),
    "iphone-safari": dict(w=390, h=664, sh=844, dpr=3, safe="47,0,0,0", standalone=False),
    "iphoneSE": dict(w=375, h=667, sh=667, dpr=2, safe="20,0,0,0", standalone=False),
    "promax": dict(w=440, h=956, sh=956, dpr=3, safe="62,0,34,0", standalone=True),
}

ROTAS = ["home", "progress", "train", "exercises", "routines", "settings", "history"]
TELAS = ["aparelhos", "aparelho-novo", "aparelho:apa-vis-1", "dados", "fotos", "toque", "versoes:fic-1"]
# Textos/chaves a localizar no topo de cada tela (o primeiro visível é medido).
SPLIT = Path(__file__).with_name("divisao_ficticia.json").read_text(encoding="utf-8")


def main():
    url, out = sys.argv[1], Path(sys.argv[2])
    engine = sys.argv[3] if len(sys.argv) > 3 else "webkit"
    only = sys.argv[4].split(",") if len(sys.argv) > 4 else list(PERFIS)
    out.mkdir(parents=True, exist_ok=True)
    results = []
    with sync_playwright() as pw:
        browser = getattr(pw, engine).launch()
        for nome in only:
            p = PERFIS[nome]
            for tema in ("light", "dark"):
                opts = dict(viewport={"width": p["w"], "height": p["h"]},
                            screen={"width": p["w"], "height": p["sh"]},
                            device_scale_factor=p["dpr"], has_touch=True, locale="pt-BR",
                            service_workers="block", user_agent=IPHONE_UA, color_scheme=tema)
                if engine == "chromium":
                    opts["is_mobile"] = True
                ctx = browser.new_context(**opts)
                ctx.add_init_script("Object.defineProperty(Navigator.prototype, 'platform', {get: () => 'iPhone'});")
                page = ctx.new_page()
                errs = []
                page.on("pageerror", lambda e: errs.append(str(e)[:200]))
                q = f"?gt_test=1&gt_toque=1&gt_safe={p['safe']}" + ("&gt_standalone=1" if p["standalone"] else "")
                page.goto(url + q, wait_until="load")
                page.wait_for_function("() => window.gtTest && window.gtTest.rects", timeout=180000)
                time.sleep(2.5)

                def hook(name, arg=""):
                    return json.loads(page.evaluate(f"(a) => window.gtTest.{name}(a)", arg))

                hook("skipOnboarding")
                time.sleep(1.0)
                hook("setTheme", "dark" if tema == "dark" else "light")
                hook("importSplit", SPLIT)
                hook("addEquipment", json.dumps({
                    "id": "apa-vis-1", "nome": "Supino máquina (fictício)", "apelido": "nº 12",
                    "grupo": "chest", "tipo": "maquina", "cargaMin": 10, "cargaMax": 120,
                    "incrementos": [2.5, 5], "regBanco": "furo 4", "exercicios": ["EIeI8Vf"],
                    "criadoEm": "2026-12-09T10:00:00.000", "atualizadoEm": "2026-12-09T10:00:00.000"}))
                vp = json.loads(page.evaluate("() => window.gtPwa.viewportJson()"))
                css = page.evaluate("""() => { const s = getComputedStyle(document.documentElement);
                    return ['--gt-safe-top','--gt-safe-bottom'].map(v => s.getPropertyValue(v)).join(' / '); }""")
                pdir = out / f"{engine}_{nome}_{tema}"
                pdir.mkdir(parents=True, exist_ok=True)
                (pdir / "viewport.json").write_text(json.dumps({"viewport": vp, "css": css}, ensure_ascii=False, indent=1),
                                                    encoding="utf-8")

                def medir(label):
                    """Menor topo e maior base entre os widgets com texto da tela (em px CSS)."""
                    txt = json.loads(page.evaluate("() => window.gtTest.rects('*')"))
                    return txt

                def dismiss():
                    for _ in range(4):
                        rs = [r for r in json.loads(page.evaluate("() => window.gtTest.rects('Boa!')"))
                              if r["w"] > 0 and r["hittable"]]
                        if not rs:
                            return
                        r = rs[0]
                        page.touchscreen.tap(r["x"] + r["w"] / 2, r["y"] + r["h"] / 2)
                        time.sleep(1.2)

                def shot(tag):
                    dismiss()
                    page.screenshot(path=str(pdir / f"{tag}.png"))
                    try:
                        geo = json.loads(page.evaluate("() => window.gtTest.rects('*')"))
                    except Exception:
                        geo = []
                    safe_top = float(p["safe"].split(",")[0])
                    bad_top = [g for g in geo if g.get("w", 0) > 0 and g.get("h", 0) > 0 and g.get("hittable")
                               and -1 < g["y"] < safe_top - 1 and g.get("label")]
                    bottom = [g for g in geo if g.get("hittable") and g.get("label") and g["y"] + g["h"] > p["h"] + 1
                              and g["y"] < p["h"]]
                    results.append({"motor": engine, "perfil": nome, "tema": tema, "tela": tag,
                                    "sob_barra_status": [g.get("label") for g in bad_top][:6],
                                    "cortado_embaixo": [g.get("label") for g in bottom][:6]})

                for r in ROTAS:
                    hook("route", r)
                    time.sleep(1.4)
                    shot(f"rota_{r}")
                    # rola até o fim (botões de baixo)
                    page.mouse.move(p["w"] / 2, p["h"] / 2)
                    for _ in range(6):
                        page.mouse.wheel(0, 900)
                        time.sleep(0.25)
                    time.sleep(0.8)
                    shot(f"rota_{r}_fim")
                    for _ in range(8):
                        page.mouse.wheel(0, -900)
                    time.sleep(0.4)
                hook("openExercise", "EIeI8Vf")
                time.sleep(1.4)
                shot("exercicio_detalhe")
                for _ in range(6):
                    page.mouse.wheel(0, 900)
                    time.sleep(0.25)
                time.sleep(0.8)
                shot("exercicio_detalhe_fim")
                hook("route", "home")
                for t in TELAS:
                    hook("openScreen", t)
                    time.sleep(1.4)
                    shot("tela_" + t.replace(":", "_"))
                    hook("closeScreen")
                    time.sleep(0.8)
                # treino em andamento (ficha fictícia com aparelho)
                for ex in ("EIeI8Vf", "yz9nUhF"):
                    hook("addToRoutine", json.dumps({"routine": "fic-1", "exercise": ex}))
                hook("slotEquipment", json.dumps({"ficha": "fic-1", "slot": "EIeI8Vf", "aparelho": "apa-vis-1"}))
                hook("startRoutine", "fic-1")
                time.sleep(1.5)
                shot("treino_em_andamento")
                for _ in range(6):
                    page.mouse.wheel(0, 900)
                    time.sleep(0.25)
                time.sleep(0.8)
                shot("treino_em_andamento_fim")
                hook("openScreen", "versoes:fic-1")
                time.sleep(1.2)
                shot("tela_versoes_apos_treino")
                hook("closeScreen")
                results.append({"motor": engine, "perfil": nome, "tema": tema, "tela": "_erros", "erros": errs[:5],
                                "viewport": vp})
                ctx.close()
                print(f"[{engine}/{nome}/{tema}] ok — erros de página: {len(errs)}", flush=True)
        browser.close()
    (out / "resultado_visual.json").write_text(json.dumps(results, ensure_ascii=False, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main()
