"""GYM TRACKER V1 - servidor HTTP local somente para testes no Windows.

Uso: python servir_local.py <pasta_web> [porta] [--prefixo /gym-tracker/] [--no-browser] [--sem-coop]
     [--config-local CAMINHO.json]
Escuta apenas em 127.0.0.1 (nada é exposto na rede).
Com --prefixo, a pasta é servida num subdiretório, como no GitHub Pages.
Com --config-local, o arquivo pessoal (ex.: dados/pessoais/divisao_semanal.json) é servido
como <prefixo>gt-config-local.json SOMENTE neste servidor local; ele não entra na build.
"""
import functools
import http.server
import mimetypes
import sys
import webbrowser
from pathlib import Path

mimetypes.add_type("application/wasm", ".wasm")
mimetypes.add_type("text/javascript", ".mjs")
mimetypes.add_type("text/javascript", ".js")
mimetypes.add_type("application/manifest+json", ".webmanifest")


def make_handler(root: str, prefix: str, coop: bool, config_local: Path | None = None):
    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *a, **kw):
            super().__init__(*a, directory=root, **kw)

        def log_message(self, fmt, *args):  # silencioso
            pass

        def _strip(self):
            if prefix == "/":
                return True
            path = self.path.split("?", 1)[0]
            if path + "/" == prefix:
                self.send_response(301)
                self.send_header("Location", prefix)
                self.end_headers()
                return False
            if not self.path.startswith(prefix):
                self.send_error(404, "fora do prefixo")
                return False
            self.path = "/" + self.path[len(prefix):]
            return True

        def _config(self) -> bool:
            if config_local is None or self.path.split("?", 1)[0] != "/gt-config-local.json":
                return False
            data = config_local.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command == "GET":
                self.wfile.write(data)
            return True

        def do_GET(self):
            if self._strip() and not self._config():
                super().do_GET()

        def do_HEAD(self):
            if self._strip() and not self._config():
                super().do_HEAD()

        def end_headers(self):
            if coop:
                self.send_header("Cross-Origin-Opener-Policy", "same-origin")
                self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
            self.send_header("Cache-Control", "no-cache")
            super().end_headers()

    return Handler


def main() -> None:
    args = [a for a in sys.argv[1:]]
    prefix = "/"
    if "--prefixo" in args:
        i = args.index("--prefixo")
        prefix = args[i + 1]
        del args[i:i + 2]
        if not prefix.startswith("/"):
            prefix = "/" + prefix
        if not prefix.endswith("/"):
            prefix += "/"
    config_local = None
    if "--config-local" in args:
        i = args.index("--config-local")
        config_local = Path(args[i + 1]).resolve()
        del args[i:i + 2]
        if not config_local.is_file():
            print(f"Aviso: configuração local não encontrada ({config_local.name}); seguindo sem ela.", flush=True)
            config_local = None
    flags = {a for a in args if a.startswith("--")}
    pos = [a for a in args if not a.startswith("--")]
    root = Path(pos[0] if pos else ".").resolve()
    port = int(pos[1]) if len(pos) > 1 else 8765
    if not (root / "index.html").is_file():
        sys.exit(f"index.html não encontrado em {root}")
    handler = make_handler(str(root), prefix, "--sem-coop" not in flags, config_local)
    url = f"http://127.0.0.1:{port}{prefix}"
    with http.server.ThreadingHTTPServer(("127.0.0.1", port), handler) as httpd:
        print(f"Servindo {root}\nAbra {url}  (Ctrl+C para encerrar)", flush=True)
        if "--no-browser" not in flags:
            webbrowser.open(url)
        httpd.serve_forever()


if __name__ == "__main__":
    main()
