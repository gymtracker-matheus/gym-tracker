"""GYM TRACKER V1 - pós-processamento da compilação web (R001).

1. Remove símbolos de depuração (*.symbols): não são carregados pelo app.
2. Injeta revisão/build no index.html.
3. Classifica os arquivos (essenciais, renderizador, biblioteca, opcionais),
   calcula hash e tamanho e gera o sw.js a partir do modelo.
4. Audita URLs externas presentes nos arquivos de código.
5. Varredura de privacidade: falha se encontrar caminhos/usuário locais.
6. Grava gt_build_info.json (tamanhos por grupo, auditoria).

Uso: python gt_postbuild.py <build_web> <revisao> <build_id> "<data hora>" [--reprocessar]

--reprocessar: reaplica a uma pasta já processada (usado nos testes de atualização):
troca revisão/build no index.html e regenera o sw.js.
"""
import getpass
import hashlib
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SKIP = {"sw.js", "gt_build_info.json"}


def group_of(rel: str) -> str:
    if rel in ("main.dart.js", "main.dart.wasm", "main.dart.mjs") or rel.startswith("canvaskit/"):
        return "renderer"
    if rel.startswith("assets/assets/art/"):
        return "lib"
    if rel.startswith("assets/assets/food/") or "/peek-" in rel:
        return "optional"
    return "core"


def main() -> None:
    public = "--publica" in sys.argv
    args = [a for a in sys.argv[1:] if a not in ("--reprocessar", "--publica")]
    reprocess = "--reprocessar" in sys.argv
    build = Path(args[0]).resolve()
    revision, build_id, built_at = args[1], args[2], args[3]

    removed = 0
    for p in list(build.rglob("*.symbols")):
        removed += p.stat().st_size
        p.unlink()

    index = build / "index.html"
    html = index.read_text(encoding="utf-8")
    if "__GT_REVISION__" in html:
        html = html.replace("__GT_REVISION__", revision).replace("__GT_BUILD_ID__", build_id)
    elif reprocess:
        html = re.sub(r'(<meta name="gt-revision" content=")[^"]*', lambda m: m.group(1) + revision, html)
        html = re.sub(r'(<meta name="gt-build" content=")[^"]*', lambda m: m.group(1) + build_id, html)
        html = re.sub(r'(<div id="gm-rev">)[^<]*', lambda m: m.group(1) + revision, html)
    else:
        sys.exit("index.html sem marcadores do GYM TRACKER")
    base = re.search(r'<base href="([^"]+)"', html)
    if not base:
        sys.exit("index.html sem <base href>")
    index.write_text(html, encoding="utf-8")

    # Build pública: ajustes ANTES do manifesto (o Service Worker confere tamanho de cada arquivo).
    if public:
        js = build / "gt_pwa.js"
        t = js.read_text(encoding="utf-8")
        if "var TEST_PARAMS = true; // GT_TEST_PARAMS" not in t:
            sys.exit("gt_pwa.js sem o marcador GT_TEST_PARAMS")
        js.write_text(t.replace("var TEST_PARAMS = true; // GT_TEST_PARAMS", "var TEST_PARAMS = false; // build pública"),
                      encoding="utf-8")
        # A configuração local do PC nunca faz parte da build pública.
        for f in build.rglob("gt-config-local.json"):
            f.unlink()

    manifest = {"rev": revision, "build": build_id, "builtAt": built_at, "core": [], "renderer": [], "lib": [], "optional": []}
    sizes = {k: 0 for k in ("core", "renderer", "lib", "optional")}
    for p in sorted(build.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(build).as_posix()
        if rel in SKIP:
            continue
        data = p.read_bytes()
        g = group_of(rel)
        manifest[g].append({"u": rel, "h": hashlib.sha256(data).hexdigest()[:16], "s": len(data)})
        sizes[g] += len(data)

    # Autoverificação: cada arquivo do manifesto confere com o disco (tamanho e hash).
    for g in ("core", "renderer", "lib", "optional"):
        for f in manifest[g]:
            data = (build / f["u"]).read_bytes()
            if len(data) != f["s"] or hashlib.sha256(data).hexdigest()[:16] != f["h"]:
                sys.exit(f"manifesto divergente do arquivo: {f['u']}")

    tpl = (ROOT / "pwa" / "sw.template.js").read_text(encoding="utf-8")
    sw = tpl.replace("__GT_MANIFEST__", json.dumps(manifest, separators=(",", ":")))
    (build / "sw.js").write_text(sw, encoding="utf-8")

    # Auditoria de URLs externas nos arquivos de código/HTML.
    url_re = re.compile(rb"https?://[a-zA-Z0-9.\-]+")
    domains: dict = {}
    for p in build.rglob("*"):
        if p.is_file() and p.suffix in (".js", ".mjs", ".html", ".json", ".wasm"):
            for m in set(url_re.findall(p.read_bytes())):
                d = m.decode(errors="replace")
                domains.setdefault(d, set()).add(p.relative_to(build).as_posix())
    external = {d: sorted(v)[:5] for d, v in sorted(domains.items())}

    # Varredura de privacidade: nenhum caminho/usuário local no que será publicado.
    user = getpass.getuser()
    home = os.path.expanduser("~")
    forbidden = [home.encode(), home.replace("\\", "/").encode(), ("Users\\" + user).encode(), ("Users/" + user).encode(),
                 b"GYM_TRACKER\\ferramentas", b"GYM_TRACKER/ferramentas"]
    hits = []
    for p in build.rglob("*"):
        if p.is_file():
            data = p.read_bytes()
            for f in forbidden:
                if f and f in data:
                    hits.append(f"{p.relative_to(build).as_posix()}: contém '{f.decode(errors='replace')}'")
    info = {
        "projeto": "GYM TRACKER V1",
        "revisao": revision,
        "build": build_id,
        "gerado_em": built_at,
        "base_href": base.group(1),
        "publica": public,
        "simbolos_removidos_bytes": removed,
        "grupos": {k: {"arquivos": len(manifest[k]), "bytes": sizes[k]} for k in sizes},
        "urls_externas_encontradas": external,
        "privacidade_ocorrencias": hits,
    }
    (build / "gt_build_info.json").write_text(json.dumps(info, ensure_ascii=False, indent=1), encoding="utf-8")
    for k, v in info["grupos"].items():
        print(f"{k:9s} {v['arquivos']:5d} arquivos {v['bytes'] / 1048576:8.2f} MB")
    print(f"símbolos removidos: {removed / 1048576:.2f} MB")
    print(f"domínios externos citados no código: {len(external)}")
    if hits:
        print("FALHA DE PRIVACIDADE:\n  " + "\n  ".join(hits))
        sys.exit(2)
    print("varredura de privacidade: OK")


if __name__ == "__main__":
    main()
