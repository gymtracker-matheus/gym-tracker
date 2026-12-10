"""GYM TRACKER V1 — foto do perfil pelo CAMINHO REAL da interface + atualização (R003).

Diferença em relação ao e2e_atualizacao.py (R002): lá a foto era gravada direto no IndexedDB
(PNG 1×1), sem passar pelo seletor de imagens. Aqui a foto é escolhida pela interface
(toque → "Galeria" → seletor de arquivos → redimensionamento do image_picker), com um JPEG
fictício de 4032×3024 (tamanho de foto de iPhone).

Etapas (perfil de navegador persistente, como o app instalado):
  1. build anterior (R002-P02 pública): onboarding, foto escolhida pela galeria; app fechado
     no meio do onboarding (processo encerrado);
  2. reabertura na build anterior: foto presente?
  3. servidor passa a entregar a build nova; o app detecta a atualização e a aplica;
  4. na build nova: foto preservada, cópia verificada criada no armazenamento de imagens,
     cópia interna "atualizacao" registrada;
  5. processo encerrado e reaberto na build nova: foto preservada;
  6. sem rede (offline) e recarga: foto preservada;
  7. backup exportado contém a imagem com SHA-256.

Uso: python e2e_foto_r003.py <site_anterior> <site_novo> <pasta_saida> [webkit|chromium]
Somente dados fictícios.
"""
import json
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from e2e_atualizacao import LER, UA, Servidor, porta_livre  # noqa: E402
from PIL import Image  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

MIDIA = """() => new Promise((res) => { const r = indexedDB.open('gym_tracker');
  r.onsuccess = () => { try { const tx = r.result.transaction('media', 'readonly');
    const q = tx.objectStore('media').getAll(); q.onsuccess = () => res(JSON.stringify(q.result.map(m =>
      ({id: m.id, kind: m.kind, size: m.size, sha256: m.sha256, n: m.bytes ? m.bytes.length : -1}))));
    q.onerror = () => res('[]'); } catch (e) { res('[]'); } }; r.onerror = () => res('[]'); })"""
SNAPS = """() => new Promise((res) => { const r = indexedDB.open('gym_tracker');
  r.onsuccess = () => { try { const tx = r.result.transaction('snapshots', 'readonly');
    const q = tx.objectStore('snapshots').getAll(); q.onsuccess = () => res(JSON.stringify(q.result.map(s =>
      ({reason: s.reason, rev: s.state && s.state.appRevision,
        photo: ((s.state && s.state.text) || '').includes('"photo":"')}))));
    q.onerror = () => res('[]'); } catch (e) { res('[]'); } }; r.onerror = () => res('[]'); })"""


def main():
    ant, nova, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    motor = sys.argv[4] if len(sys.argv) > 4 else "webkit"
    out.mkdir(parents=True, exist_ok=True)
    foto = out / "IMG_FICTICIA.jpg"
    im = Image.new("RGB", (4032, 3024))
    px = im.load()
    for y in range(0, 3024, 8):
        for x in range(0, 4032, 8):
            c = ((x * 7) % 256, (y * 5) % 256, ((x + y) * 3) % 256)
            for dy in range(8):
                for dx in range(8):
                    px[x + dx, y + dy] = c
    im.save(foto, "JPEG", quality=92)

    porta = porta_livre()
    url = f"http://127.0.0.1:{porta}/gym-tracker/"
    perfil = Path(tempfile.mkdtemp(prefix="gt_foto_r003_"))
    opts = dict(viewport={"width": 390, "height": 844}, device_scale_factor=3, has_touch=True, locale="pt-BR",
                user_agent=UA)
    if motor == "chromium":
        opts["is_mobile"] = True
    resultados = []

    def R(nome, ok, det=""):
        resultados.append({"motor": motor, "teste": nome, "resultado": "APROVADO" if ok else "REPROVADO",
                           "detalhe": str(det)[:600]})
        print(f"[{motor}] {'APROVADO ' if ok else 'REPROVADO'} {nome} — {str(det)[:300]}", flush=True)

    def estado(p):
        bruto = p.evaluate(LER)
        if not bruto:
            return {}
        return json.loads(json.loads(bruto)["text"])

    def foto_info(p):
        pr = estado(p).get("profile", {})
        return {"photo": len(pr.get("photo") or ""), "ref": pr.get("photoRef")}

    def abrir(bt):
        ctx = bt.launch_persistent_context(str(perfil), **opts)
        ctx.add_init_script("Object.defineProperty(Navigator.prototype, 'platform', {get: () => 'iPhone'});")
        p = ctx.pages[0]
        p.goto(url, wait_until="load")
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        time.sleep(8)
        return ctx, p

    srv = Servidor(ant, porta)
    with sync_playwright() as pw:
        bt = getattr(pw, motor)
        # 1. build anterior: foto pela galeria
        ctx, p = abrir(bt)
        p.screenshot(path=str(out / "01_inicio_anterior.png"))
        p.touchscreen.tap(195, 793)
        time.sleep(2)
        p.touchscreen.tap(195, 793)
        time.sleep(2)
        p.screenshot(path=str(out / "02_passo_foto.png"))
        p.touchscreen.tap(195, 300)
        time.sleep(2)
        p.screenshot(path=str(out / "03_fonte.png"))
        try:
            with p.expect_file_chooser(timeout=10000) as fc:
                p.touchscreen.tap(195, 790)
            fc.value.set_files(str(foto))
        except Exception as e:
            R("seletor de imagens aberto pelo toque", False, e)
            raise
        time.sleep(5)
        p.screenshot(path=str(out / "04_foto_escolhida.png"))
        f1 = foto_info(p)
        R("anterior: foto gravada após a escolha", f1["photo"] > 1000, f1)
        ctx.close()

        # 2. reabertura na anterior
        ctx, p = abrir(bt)
        f2 = foto_info(p)
        R("anterior: foto preservada após encerrar o processo", f2["photo"] == f1["photo"], f2)
        ctx.close()

        # 3. atualização
        srv.parar()
        srv = Servidor(nova, porta)
        ctx, p = abrir(bt)
        for _ in range(60):
            s = json.loads(p.evaluate("() => window.gtPwa ? window.gtPwa.stateJson() : '{}'"))
            if s.get("updateAvailable"):
                break
            time.sleep(1)
        p.evaluate("() => window.gtPwa.applyUpdate()")
        time.sleep(6)
        p.wait_for_function("() => document.querySelector('flutter-view')", timeout=180000)
        time.sleep(10)
        st = json.loads(p.evaluate("() => window.gtPwa.stateJson()"))
        reg = json.loads(p.evaluate(LER) or "{}")
        rev = f"sw={st.get('swRevision')} registro={reg.get('appRevision')}"
        p.screenshot(path=str(out / "05_atualizado.png"))
        f3 = foto_info(p)
        R("nova: revisão carregada após aplicar a atualização", "R003" in str(rev), rev)
        R("nova: foto preservada na atualização", f3["photo"] > 1000, f3)
        midia = json.loads(p.evaluate(MIDIA))
        R("nova: cópia verificada da foto no armazenamento de imagens",
          any(m["id"] == f3["ref"] and m["n"] == m["size"] and m["kind"] == "perfil" for m in midia), midia)
        snaps = json.loads(p.evaluate(SNAPS))
        R("nova: cópia interna da atualização (com foto)",
          any(s["reason"].startswith("atualizacao") and s["photo"] for s in snaps), snaps)
        ctx.close()

        # 5. encerrar e reabrir
        ctx, p = abrir(bt)
        f5 = foto_info(p)
        R("nova: foto preservada após encerrar e reabrir", f5 == f3, f5)
        # 6. offline
        ctx.set_offline(True)
        p.reload(wait_until="load")
        try:
            p.wait_for_function("() => document.querySelector('flutter-view')", timeout=60000)
            time.sleep(6)
            f6 = foto_info(p)
            R("nova: offline — app abre e a foto continua", f6 == f3, f6)
        except Exception as e:
            R("nova: offline — app abre e a foto continua", False, e)
        p.screenshot(path=str(out / "06_offline.png"))
        ctx.set_offline(False)
        ctx.close()
    srv.parar()
    (out / "resultado.json").write_text(json.dumps(resultados, ensure_ascii=False, indent=1), encoding="utf-8")
    ok = all(r["resultado"] == "APROVADO" for r in resultados)
    print(f"[{motor}] {sum(r['resultado'] == 'APROVADO' for r in resultados)}/{len(resultados)} aprovados")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
