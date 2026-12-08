"""GYM TRACKER V1 - gera os ícones e imagens padrão próprios (R001; paleta da R002).

Desenho: halter estilizado com gradiente verde (#12866B -> #39D7AB) sobre #101419 e as letras "GT".
Também gera as imagens padrão neutras do app (sem fotos pessoais nem marcas):
  app/assets/img/app_icon.png, profile_default.jpg, banner_default.jpg.
Todas as imagens são desenhadas aqui (autoria própria) e salvas sem metadados.
Uso: python gerar_icones.py <pasta_web_do_app>
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

BG = (16, 20, 25, 255)  # #101419
C1 = (18, 134, 107)  # #12866B
C2 = (57, 215, 171)  # #39D7AB
SURF = (32, 40, 46)  # #20282E
ASSETS = Path(__file__).resolve().parents[1] / "app" / "assets" / "img"


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def draw_icon(size: int, maskable: bool, rounded: bool) -> Image.Image:
    s = size * 4  # supersampling
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if rounded and not maskable:
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=BG)
    else:
        d.rectangle([0, 0, s, s], fill=BG)
    k = 0.62 if maskable else 0.80  # área segura do ícone maskable
    cx, cy = s / 2, s * 0.42
    w = s * k
    # barra
    grad = Image.new("RGBA", (s, s))
    gd = ImageDraw.Draw(grad)
    for x in range(s):
        gd.line([(x, 0), (x, s)], fill=lerp(C1, C2, x / s) + (255,))
    mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(mask)
    bar_h = w * 0.07
    md.rounded_rectangle([cx - w / 2, cy - bar_h / 2, cx + w / 2, cy + bar_h / 2], radius=bar_h / 2, fill=255)
    for side in (-1, 1):
        for i, (off, ph, pw) in enumerate([(0.30, 0.42, 0.075), (0.385, 0.30, 0.06)]):
            px = cx + side * w * off
            md.rounded_rectangle([px - w * pw / 2, cy - w * ph / 2, px + w * pw / 2, cy + w * ph / 2],
                                 radius=w * 0.02, fill=255)
    img.paste(grad, (0, 0), mask)
    # texto
    font = None
    # Fonte Nunito ExtraBold (SIL OFL) do próprio projeto.
    for cand in [str(Path(__file__).resolve().parents[1] / "app" / "assets" / "fonts" / "Nunito-ExtraBold.ttf")]:
        if Path(cand).exists():
            font = ImageFont.truetype(cand, int(w * 0.30))
            break
    font = font or ImageFont.load_default()
    text = "GT"
    tb = d.textbbox((0, 0), text, font=font)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    d.text((cx - tw / 2 - tb[0], cy + w * 0.30 - tb[1]), text, font=font, fill=(255, 255, 255, 255))
    return img.resize((size, size), Image.LANCZOS)


def main(web: Path) -> None:
    icons = web / "icons"
    icons.mkdir(exist_ok=True)
    draw_icon(192, False, True).save(icons / "Icon-192.png")
    draw_icon(512, False, True).save(icons / "Icon-512.png")
    draw_icon(192, True, False).save(icons / "Icon-maskable-192.png")
    draw_icon(512, True, False).save(icons / "Icon-maskable-512.png")
    # Apple Touch Icon: 180x180, sem transparência (o iOS arredonda sozinho).
    draw_icon(180, False, False).convert("RGB").save(icons / "apple-touch-icon.png")
    draw_icon(64, False, True).save(web / "favicon.png")
    print("ícones gerados em", icons)
    draw_icon(192, False, True).save(ASSETS / "app_icon.png")
    profile_default(400).save(ASSETS / "profile_default.jpg", quality=90)
    banner_default(736, 414).save(ASSETS / "banner_default.jpg", quality=90)
    print("imagens padrão geradas em", ASSETS)


def profile_default(size: int) -> Image.Image:
    """Avatar neutro: silhueta genérica (círculo + ombros) sobre fundo escuro."""
    s = size * 2
    img = Image.new("RGB", (s, s), SURF)
    d = ImageDraw.Draw(img)
    col = lerp(C1, C2, 0.55)
    d.ellipse([s * 0.34, s * 0.20, s * 0.66, s * 0.52], fill=col)
    d.ellipse([s * 0.16, s * 0.58, s * 0.84, s * 1.25], fill=col)
    return img.resize((size, size), Image.LANCZOS)


def banner_default(w: int, h: int) -> Image.Image:
    """Faixa abstrata: gradiente diagonal com faixas suaves (sem fotos nem marcas)."""
    img = Image.new("RGB", (w, h), BG[:3])
    d = ImageDraw.Draw(img)
    for x in range(w):
        t = x / w
        d.line([(x, 0), (x, h)], fill=lerp(BG[:3], SURF, t))
    for i, a in enumerate((0.10, 0.16, 0.24)):
        off = w * (0.38 + i * 0.16)
        c = lerp(SURF, C2, a)
        d.polygon([(off, h), (off + h * 0.55, 0), (off + h * 0.55 + w * 0.07, 0), (off + w * 0.07, h)], fill=c)
    return img


if __name__ == "__main__":
    main(Path(sys.argv[1]))
