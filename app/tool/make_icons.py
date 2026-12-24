#!/usr/bin/env python3
"""Generate the app logo in every size the website and Android need.

Logo: a white house with a ₹ inside, on the app's blue. Run from app/ with any Python that has
Pillow, e.g.:  ~/Downloads/mcp-servers/files-and-drive-tools/.venv/bin/python tool/make_icons.py
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

APP = Path(__file__).resolve().parent.parent
BLUE, DARK = (47, 109, 181), (30, 78, 140)
WHITE = (255, 255, 255)
FONT_BOLD = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
FONT = "/System/Library/Fonts/Supplemental/Arial.ttf"


def house(draw: ImageDraw.ImageDraw, cx: float, cy: float, size: float):
    """White house centred at (cx, cy), `size` wide, with a blue ₹ in the body."""
    w = size
    roof_h, body_h = w * 0.42, w * 0.50
    top = cy - (roof_h + body_h) / 2
    body_l, body_r = cx - w * 0.36, cx + w * 0.36
    draw.polygon([(cx - w / 2, top + roof_h), (cx, top), (cx + w / 2, top + roof_h)], fill=WHITE)            # roof
    draw.rectangle([body_l, top + roof_h - 1, body_r, top + roof_h + body_h], fill=WHITE)                    # body
    draw.rectangle([cx + w * 0.20, top + roof_h * 0.30, cx + w * 0.31, top + roof_h * 0.85], fill=WHITE)     # chimney
    rupee(draw, cx, top + roof_h + body_h * 0.53, body_h * 0.70)


def rupee(draw: ImageDraw.ImageDraw, cx: float, cy: float, h: float):
    """Draw a ₹ as strokes (no system font has the glyph reliably): two bars, the bowl, the leg."""
    w, t = h * 0.62, max(1, h * 0.11)                     # glyph width, stroke thickness
    x0, x1, y0 = cx - w / 2, cx + w / 2, cy - h / 2
    y_top, y_mid, y_bowl = y0 + t / 2, y0 + h * 0.30, y0 + h * 0.54
    draw.line([(x0, y_top), (x1, y_top)], fill=BLUE, width=int(t))           # top bar
    draw.line([(x0, y_mid), (x1, y_mid)], fill=BLUE, width=int(t))           # second bar
    bx0, bx1 = x0 - w * 0.10, x0 + w * 0.78                                  # bowl: right half of an ellipse
    draw.arc([bx0, y_top, bx1, y_bowl], start=-90, end=90, fill=BLUE, width=int(t))
    draw.line([(x0, y_bowl - t / 2), ((bx0 + bx1) / 2, y_bowl - t / 2)], fill=BLUE, width=int(t))  # bowl foot
    draw.line([(x0 + w * 0.10, y_bowl - t / 2), (x1 - w * 0.02, y0 + h)], fill=BLUE, width=int(t * 1.1))  # leg


def icon(size: int, maskable: bool = False) -> Image.Image:
    """Square icon. Maskable = full-bleed background with the house inside the 80% safe zone."""
    scale = 4  # draw big, then downsample for smooth edges
    s = size * scale
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if maskable:
        d.rectangle([0, 0, s, s], fill=BLUE)
        house(d, s / 2, s / 2, s * 0.50)
    else:
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=s * 0.22, fill=BLUE)
        house(d, s / 2, s / 2, s * 0.64)
    return img.resize((size, size), Image.LANCZOS)


def og_image() -> Image.Image:
    """1200x630 link-preview card (WhatsApp, iMessage, Slack...)."""
    W, H = 1200, 630
    img = Image.new("RGB", (W, H), BLUE)
    d = ImageDraw.Draw(img)
    d.rectangle([0, H - 14, W, H], fill=DARK)
    img.paste(icon(300), (90, (H - 300) // 2), icon(300))
    d.text((450, 235), "Home expenses", font=ImageFont.truetype(FONT_BOLD, 76), fill=WHITE, anchor="lm")
    d.text((452, 330), "Setup · rent · bills · groceries · helpers", font=ImageFont.truetype(FONT, 36), fill=(220, 232, 247), anchor="lm")
    d.text((452, 385), "Who paid, and who owes whom", font=ImageFont.truetype(FONT, 36), fill=(220, 232, 247), anchor="lm")
    return img


def main():
    web = APP / "web"
    (web / "icons").mkdir(exist_ok=True)
    icon(48).save(web / "favicon.png")
    # browsers that ask for /favicon.ico directly get the same house, not the app page
    icon(256).save(web / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48), (64, 64)])
    icon(180).save(web / "apple-touch-icon.png")
    for n in (192, 512):
        icon(n).save(web / "icons" / f"Icon-{n}.png")
        icon(n, maskable=True).save(web / "icons" / f"Icon-maskable-{n}.png")
    og_image().save(web / "og-image.png", optimize=True)

    res = APP / "android/app/src/main/res"
    for folder, n in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        icon(n).save(res / f"mipmap-{folder}" / "ic_launcher.png")
    print("icons written")


if __name__ == "__main__":
    main()
