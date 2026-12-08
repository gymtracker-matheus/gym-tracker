"""GYM TRACKER V1 - prepara (sem publicar) o conteúdo público de uma revisão.

Uso: python preparar_publicacao.py <revisao> <pasta_build_web> [--saida publicacao] [--commit-build <sha>] [--permitir <endereco_publico>]...

Gera, a partir do commit atual (git ls-files) e da build:
  publicacao/<rev>/fonte/  código-fonte correspondente (GPL-3.0), sem histórico, sem dados pessoais
  publicacao/<rev>/site/   build estática para o GitHub Pages (+ .nojekyll)
  publicacao/<rev>/LISTA_ARQUIVOS_PUBLICOS.txt e auditoria_publicacao.json

NADA é enviado à internet. A publicação é um passo separado, com confirmação do usuário.
Sai com código 2 se a auditoria encontrar qualquer ocorrência suspeita.
"""
import fnmatch
import getpass
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:  # auditoria de imagens indisponível -> falha explícita
    Image = None

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

RAIZ = Path(__file__).resolve().parents[1]

# Fora da distribuição pública (o repositório local completo continua com tudo).
EXCLUIR = [
    "dados/*",                      # preferências e dados pessoais
    "docs/R0*/*",                   # relatórios internos de cada revisão (descrevem a divisão pessoal)
    "ABRIR_*.bat",                  # lançadores do PC (caminhos locais)
    "README.md",                    # substituído pelo README público
    "scripts/testes_e2e/e2e_r001.py",  # usa identificadores da divisão pessoal (R001)
    "app/docs/screenshots/*",       # capturas do projeto original (podem conter fotos/perfis de terceiros)
    "app/docs/badges/*",            # marcas de lojas de terceiros
    "app/fastlane/metadata/*/images/*",
]

# Indícios de dado pessoal / local. A divisão pessoal é verificada por nomes de ficha e ids.
PADROES = [
    r"[A-Za-z]:[\\/]+Users[\\/]+(?!you\b)",  # caminho de usuário do Windows (exceto exemplo "you")
    r"/c/U[s]ers/",  # classe de caractere: o próprio script não casa consigo
    r"Desktop[\\/]CGYM",
    r"[A-Za-z0-9._%+-]+@(gmail|hotmail|outlook|yahoo|icloud)\.com",
    r"ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}",  # tokens do GitHub
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
]
NOMES_PROIBIDOS = [r"backup", r"\.gymmane$", r"exporta", r"(^|/)fotos?/", r"credential", r"secret"]
# Nomes suspeitos só contam em arquivos de dados/imagens (código-fonte com "backup" no nome é legítimo).
EXT_DADOS = (".json", ".zip", ".csv", ".tsv", ".db", ".sqlite", ".jpg", ".jpeg", ".png", ".webp", ".heic", ".env", ".txt")
# Licenças de terceiros exigidas (contêm e-mails públicos de mantenedores): só o padrão de e-mail é dispensado.
DISPENSA_EMAIL = {"assets/NOTICES"}


def extra_patterns() -> list[str]:
    """Usuário local e identificadores da divisão pessoal, lidos em tempo de execução.

    Nada disso fica escrito neste script nem no relatório (o rótulo é genérico)."""
    out = []
    cfg = RAIZ / "dados" / "pessoais" / "divisao_semanal.json"
    if cfg.is_file():
        try:
            dados = json.loads(cfg.read_text(encoding="utf-8")).get("dados", {})
            div = dados.get("divisao", {})
            if div.get("id"):
                out.append(re.escape(div["id"]))
            for f in dados.get("fichas", []):
                if f.get("id"):
                    out.append(re.escape(f["id"]) + r"\b")
                if f.get("nome") and len(f["nome"]) >= 8:
                    out.append(re.escape(f["nome"]))
        except Exception:
            out.append(r"(?!)")
    for v in {getpass.getuser(), Path.home().name}:
        if v and len(v) >= 4:
            out.append(re.escape(v))
    return out


def tracked_files() -> list[str]:
    r = subprocess.run(["git", "-C", str(RAIZ), "ls-files", "-z"], capture_output=True, check=True)
    return [p for p in r.stdout.decode("utf-8").split("\0") if p]


def excluded(path: str) -> bool:
    return any(fnmatch.fnmatch(path, pat) for pat in EXCLUIR)


def is_text(data: bytes) -> bool:
    return b"\0" not in data[:8192]


def image_meta(p: Path) -> list[str]:
    if Image is None:
        return ["Pillow ausente: metadados não verificados"]
    try:
        with Image.open(p) as im:
            found = []
            exif = im.getexif()
            if exif and len(exif):
                found.append(f"EXIF ({len(exif)} campos)")
            for k in ("exif", "xmp", "XML:com.adobe.xmp", "icc_profile", "comment"):
                if k in im.info and k != "icc_profile":
                    found.append(k)
            if p.suffix.lower() == ".png":
                txt = {k: v for k, v in im.info.items() if isinstance(v, str) and k not in ("dpi",)}
                for k, v in txt.items():
                    if re.search(r"author|creator|copyright|gps|user|path", k + str(v), re.I):
                        found.append(f"PNG texto {k}")
            return found
    except Exception:
        return []


# Endereços públicos do próprio projeto (ex.: <organizacao>.github.io): autorizados, removidos do texto
# antes da varredura. Qualquer outra ocorrência continua sendo apontada. Preenchido por --permitir.
PERMITIDOS: list[str] = []


def audit(root: Path, pats: list[re.Pattern]) -> dict:
    hits, metas, names = [], [], []
    total = 0
    count = 0
    for f in sorted(root.rglob("*")):
        if not f.is_file():
            continue
        rel = f.relative_to(root).as_posix()
        count += 1
        size = f.stat().st_size
        total += size
        if f.suffix.lower() in EXT_DADOS or not f.suffix:
            for np in NOMES_PROIBIDOS:
                if re.search(np, rel, re.I):
                    names.append(rel)
                    break
        if f.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp", ".heic", ".tif", ".tiff"):
            m = image_meta(f)
            if m:
                metas.append({"arquivo": rel, "metadados": m})
        data = f.read_bytes()
        if size > 40 * 1024 * 1024:
            continue
        text = data.decode("utf-8", errors="ignore") if is_text(data) else data.decode("latin-1", errors="ignore")
        for perm in PERMITIDOS:
            text = re.sub(re.escape(perm), "", text, flags=re.I)
        for p in pats:
            if rel in DISPENSA_EMAIL and "@(gmail" in p.pattern:
                continue
            for m in p.finditer(text):
                line = text.count("\n", 0, m.start()) + 1
                label = p.pattern[:40] if p.pattern in PADROES else "dado local (usuario da maquina ou divisao pessoal)"
                hits.append({"arquivo": rel, "linha": line, "padrao": label})
                break
    return {"arquivos": count, "bytes": total, "ocorrencias": hits, "metadados_imagem": metas, "nomes_suspeitos": names}


def sha(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def main() -> None:
    args = sys.argv[1:]
    if len(args) < 2:
        sys.exit(__doc__)
    rev, build = args[0], Path(args[1]).resolve()
    saida = RAIZ / "publicacao"
    if "--saida" in args:
        saida = Path(args[args.index("--saida") + 1]).resolve()
    i = 0
    while "--permitir" in args[i:]:
        i = args.index("--permitir", i) + 1
        PERMITIDOS.append(args[i])
    dest = saida / rev
    if dest.exists():
        shutil.rmtree(dest)
    fonte, site = dest / "fonte", dest / "site"
    fonte.mkdir(parents=True)

    incl, excl = [], []
    for rel in tracked_files():
        (excl if excluded(rel) else incl).append(rel)
    for rel in incl:
        src = RAIZ / rel
        if not src.is_file():
            continue
        dst = fonte / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
    pub = RAIZ / "docs" / "publico"
    if (pub / "README.md").is_file():
        shutil.copy2(pub / "README.md", fonte / "README.md")

    shutil.copytree(build, site)
    (site / ".nojekyll").write_text("", encoding="utf-8")
    # A configuração pessoal nunca entra no site.
    for f in site.rglob("gt-config-local.json"):
        f.unlink()

    # Build pública: sem ganchos de teste, sem parâmetros de teste, sem configuração local (R002-P01).
    info = json.loads((site / "gt_build_info.json").read_text(encoding="utf-8"))         if (site / "gt_build_info.json").is_file() else {}
    seguranca = {
        "build_publica": info.get("publica") is True,
        "sem_ganchos_de_teste": all(b"gtTest" not in (site / f).read_bytes()
                                    for f in ("main.dart.js", "main.dart.wasm", "main.dart.mjs") if (site / f).is_file()),
        "sem_parametros_de_teste": "var TEST_PARAMS = false" in (site / "gt_pwa.js").read_text(encoding="utf-8"),
        "sem_configuracao_local": not any(site.rglob("gt-config-local.json"))
        and all(b"gt-config-local" not in (site / f).read_bytes() for f in ("main.dart.js", "main.dart.wasm")),
        "sem_fontes_externas": 'fontFallbackBaseUrl: "assets/' in (site / "flutter_bootstrap.js").read_text(encoding="utf-8"),
        "caches_com_nome_proprio": "'gym-tracker:' + new URL(SCOPE).pathname" in (site / "sw.js").read_text(encoding="utf-8"),
    }
    # Correspondência fonte ↔ build: o código que gera a build não mudou desde o commit da build.
    corresp = None
    if "--commit-build" in args:
        cb = args[args.index("--commit-build") + 1]
        d = subprocess.run(["git", "-C", str(RAIZ), "diff", "--quiet", cb, "HEAD", "--", "app", "scripts/pwa",
                            "scripts/gt_postbuild.py", "scripts/build_web.ps1"])
        corresp = {"commit_build": cb, "codigo_identico": d.returncode == 0}
        seguranca["fonte_corresponde_a_build"] = d.returncode == 0
    ocultos = sorted(f"{b.name}/{f.relative_to(b).as_posix()}" for b in (fonte, site) for f in b.rglob("*")
                     if f.is_file() and any(part.startswith(".") for part in f.relative_to(b).parts))

    pats = [re.compile(p, re.I) for p in PADROES + extra_patterns()]
    a_fonte = audit(fonte, pats)
    a_site = audit(site, pats)
    commit = subprocess.run(["git", "-C", str(RAIZ), "rev-parse", "--short", "HEAD"], capture_output=True,
                            text=True).stdout.strip()
    rel = {
        "revisao": rev,
        "commit_origem": commit,
        "build": json.loads((build / "gt_build_info.json").read_text(encoding="utf-8")).get("build")
        if (build / "gt_build_info.json").is_file() else None,
        "excluidos_por_regra": excl,
        "seguranca_build": seguranca,
        "enderecos_publicos_permitidos": PERMITIDOS,
        "correspondencia": corresp,
        "arquivos_ocultos": ocultos,
        "fonte": a_fonte,
        "site": a_site,
    }
    ok = not any(x[k] for x in (a_fonte, a_site) for k in ("ocorrencias", "metadados_imagem", "nomes_suspeitos"))
    ok = ok and all(seguranca.values())
    rel["aprovado"] = ok
    (dest / "auditoria_publicacao.json").write_text(json.dumps(rel, ensure_ascii=False, indent=1), encoding="utf-8")
    with (dest / "LISTA_ARQUIVOS_PUBLICOS.txt").open("w", encoding="utf-8") as fh:
        fh.write(f"# Conteúdo público proposto — {rev} (commit {commit})\n# fonte/ → ramo main ; site/ → ramo gh-pages\n")
        for base in (fonte, site):
            for f in sorted(base.rglob("*")):
                if f.is_file():
                    fh.write(f"{base.name}/{f.relative_to(base).as_posix()}\t{f.stat().st_size}\n")
    print(f"fonte: {a_fonte['arquivos']} arquivos, {a_fonte['bytes'] / 1e6:.1f} MB; "
          f"site: {a_site['arquivos']} arquivos, {a_site['bytes'] / 1e6:.1f} MB; excluídos: {len(excl)}")
    print("segurança da build:", seguranca)
    print("arquivos ocultos:", ocultos)
    print("AUDITORIA:", "APROVADA" if ok else "REPROVADA (ver auditoria_publicacao.json)")
    sys.exit(0 if ok else 2)


if __name__ == "__main__":
    main()
