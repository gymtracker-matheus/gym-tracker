"""GYM TRACKER V1 - mede a composição de uma compilação web por categoria.

Uso: python medir_build.py <pasta_build> [saida.json]
"""
import json
import os
import sys


def categoria(p: str) -> str:
    if p.startswith("assets/assets/art/"):
        return "animacoes (assets/art)"
    if p.startswith("assets/assets/food/") or "/peek-" in p:
        return "imagens da nutricao"
    if p.endswith(".symbols"):
        return "simbolos de depuracao"
    if p.startswith("canvaskit/chromium/"):
        return "renderizador canvaskit-chromium"
    if p.startswith("canvaskit/skwasm_heavy"):
        return "renderizador skwasm_heavy"
    if p.startswith("canvaskit/skwasm"):
        return "renderizador skwasm"
    if p.startswith("canvaskit/wimp"):
        return "renderizador wimp"
    if p.startswith("canvaskit/"):
        return "renderizador canvaskit"
    if p in ("main.dart.wasm", "main.dart.mjs"):
        return "codigo do app (wasm)"
    if p == "main.dart.js":
        return "codigo do app (js)"
    if p.endswith((".ttf", ".otf")):
        return "fontes"
    if p.startswith("assets/assets/badges"):
        return "medalhas"
    if p.startswith(("assets/assets/img", "assets/assets/icon", "icons/")):
        return "imagens e icones"
    if p.startswith("assets/assets/data"):
        return "dados da nutricao (tsv)"
    if p.startswith("assets/assets/audio"):
        return "audio"
    return "outros (html, js de carga, manifestos, NOTICES)"


def medir(root: str) -> dict:
    cats: dict = {}
    for base, _, files in os.walk(root):
        for f in files:
            full = os.path.join(base, f)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            k = categoria(rel)
            n, s = cats.get(k, (0, 0))
            cats[k] = (n + 1, s + os.path.getsize(full))
    return {k: {"arquivos": n, "bytes": s} for k, (n, s) in sorted(cats.items(), key=lambda x: -x[1][1])}


if __name__ == "__main__":
    res = medir(sys.argv[1])
    total = sum(v["bytes"] for v in res.values())
    for k, v in res.items():
        print(f"{k:48s} {v['arquivos']:5d} arq  {v['bytes'] / 1048576:8.2f} MB")
    print(f"{'TOTAL':48s} {sum(v['arquivos'] for v in res.values()):5d} arq  {total / 1048576:8.2f} MB")
    if len(sys.argv) > 2:
        with open(sys.argv[2], "w", encoding="utf-8") as fh:
            json.dump({"total_bytes": total, "categorias": res}, fh, ensure_ascii=False, indent=1)
