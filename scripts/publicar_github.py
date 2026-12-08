"""GYM TRACKER V1 — publica uma revisão já auditada no GitHub (ramos main e gh-pages).

Uso:
  python publicar_github.py <revisao> <pasta_build_publica> <url_do_repositorio> --commit-build <sha> [--enviar]

Etapas:
  1. Roda scripts/preparar_publicacao.py (auditoria). Qualquer ocorrência → para aqui.
  2. Prepara dois clones de trabalho em publicacao/_git/ (fora do repositório local):
     main     ← publicacao/<rev>/fonte  (código-fonte, sem o histórico privado)
     gh-pages ← publicacao/<rev>/site   (app compilado + .nojekyll)
     Cada publicação é um commit NOVO sobre o anterior (nunca --force), com identidade genérica.
  3. Só com --enviar: git push dos dois ramos. A autenticação é feita pelo Git Credential
     Manager no navegador; este script nunca pede nem guarda senha ou token.
Sem --enviar, apenas mostra o que seria enviado (git status/diff --stat).
"""
import re
import shutil
import subprocess
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[1]
IDENT = ["-c", "user.name=GYM TRACKER", "-c", "user.email=gym-tracker@localhost"]

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


def git(cwd, *args, check=True, capture=False):
    print("  $ git " + " ".join(args), flush=True)
    r = subprocess.run(["git", *args], cwd=cwd, text=True, capture_output=capture, encoding="utf-8")
    if check and r.returncode != 0:
        sys.exit(f"git {' '.join(args)} falhou ({r.returncode})\n{r.stderr if capture else ''}")
    return r


def prepare_branch(work: Path, remote: str, branch: str, content: Path, message: str) -> bool:
    """Deixa `work` no ramo `branch` com exatamente o conteúdo de `content`. Devolve True se houve mudança."""
    if not (work / ".git").is_dir():
        work.parent.mkdir(parents=True, exist_ok=True)
        git(work.parent, "-c", "core.autocrlf=false", "clone", "--no-checkout", remote, work.name)
    # Bytes idênticos à build auditada: sem conversão de fim de linha (o Service Worker confere tamanhos).
    git(work, "config", "core.autocrlf", "false")
    git(work, "config", "core.safecrlf", "false")
    # O .gitattributes do projeto original normaliza fins de linha; aqui nada é convertido.
    (work / ".git" / "info").mkdir(parents=True, exist_ok=True)
    (work / ".git" / "info" / "attributes").write_text("* -text\n", encoding="utf-8")
    git(work, "fetch", "origin", check=False)
    has_remote = git(work, "ls-remote", "--exit-code", "--heads", "origin", branch, check=False,
                     capture=True).returncode == 0
    if has_remote:
        git(work, "checkout", "-B", branch, f"origin/{branch}")
    else:
        git(work, "checkout", "--orphan", branch, check=False)
        git(work, "rm", "-rf", "--cached", ".", check=False, capture=True)
    for p in work.iterdir():
        if p.name == ".git":
            continue
        shutil.rmtree(p) if p.is_dir() else p.unlink()
    for p in content.iterdir():
        dst = work / p.name
        shutil.copytree(p, dst) if p.is_dir() else shutil.copy2(p, dst)
    git(work, "add", "-A", "--force")  # --force: o .gitignore público não pode esconder nenhum arquivo auditado
    n_idx = len([x for x in git(work, "ls-files", "-z", capture=True).stdout.split("\0") if x])
    n_dir = sum(1 for p in content.rglob("*") if p.is_file())
    if n_idx != n_dir:
        sys.exit(f"{branch}: {n_idx} arquivos no commit ≠ {n_dir} auditados")
    # Conferência byte a byte: o blob de cada arquivo no índice = hash do arquivo auditado, sem filtros.
    lista = [x for x in git(work, "ls-files", "-s", "-z", capture=True).stdout.split("\0") if x]
    idx = {ln.split("\t", 1)[1]: ln.split()[1] for ln in lista}
    caminhos = sorted(idx)
    # Caminhos ABSOLUTOS: dentro de um repositório, --stdin-paths resolve caminhos relativos a partir da
    # raiz desse repositório (e não da pasta atual), o que compararia com os arquivos errados.
    r = subprocess.run(["git", "hash-object", "--no-filters", "--stdin-paths"], cwd=work, text=True,
                       input="\n".join(str((content / c).resolve()) for c in caminhos) + "\n",
                       capture_output=True, encoding="utf-8")
    disco = dict(zip(caminhos, r.stdout.split()))
    difer = [c for c in caminhos if disco.get(c) != idx[c]]
    if r.returncode != 0 or difer:
        sys.exit(f"{branch}: {len(difer)} arquivo(s) não idênticos à build auditada, ex.: {difer[:3]}")
    print(f"  {branch}: {len(caminhos)} arquivos idênticos byte a byte ao conteúdo auditado", flush=True)
    changed = git(work, "diff", "--cached", "--quiet", check=False).returncode != 0
    if changed:
        git(work, *IDENT, "commit", "-q", "-m", message)
    git(work, "--no-pager", "log", "--oneline", "-3", check=False)
    return changed


def main():
    a = sys.argv[1:]
    if len(a) < 3 or "--commit-build" not in a:
        sys.exit(__doc__)
    rev, build, remote = a[0], Path(a[1]).resolve(), a[2]
    cb = a[a.index("--commit-build") + 1]
    enviar = "--enviar" in a
    py = sys.executable
    print("1) Auditoria de privacidade e segurança", flush=True)
    dono = re.search(r"github\.com[/:]([^/]+)/", remote).group(1)
    permitir = ["--permitir", f"{dono}.github.io", "--permitir", f"github.com/{dono}"]
    r = subprocess.run([py, "-I", str(RAIZ / "scripts" / "preparar_publicacao.py"), rev, str(build), "--commit-build", cb,
                        *permitir])
    if r.returncode != 0:
        sys.exit("Auditoria REPROVADA: nada foi enviado.")
    pub = RAIZ / "publicacao" / rev
    print("2) Ramos de publicação (publicacao/_git)", flush=True)
    work = RAIZ / "publicacao" / "_git"
    m = prepare_branch(work / "main", remote, "main", pub / "fonte", f"Publicação {rev} — código-fonte (GPL-3.0)")
    g = prepare_branch(work / "gh-pages", remote, "gh-pages", pub / "site", f"Publicação {rev} — aplicativo")
    if not enviar:
        print("Simulação: nada enviado. Use --enviar após conferir.")
        return
    print("3) Envio (autenticação pelo navegador, via Git Credential Manager)", flush=True)
    for name, changed in (("main", m), ("gh-pages", g)):
        git(work / name, "push", "origin", f"{name}:{name}")
    print("Publicado.")


if __name__ == "__main__":
    main()
