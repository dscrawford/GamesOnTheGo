"""Compose GOTG's own Steam artwork as SVGs, for resvg to rasterise.

Usage: render.py <logo.svg> <theme.json> <out-dir>

Writes capsule.svg, wide.svg, hero.svg, logo.svg and icon.svg, at Steam's sizes
(partner.steamgames.com/doc/store/assets/libraryassets), and the website's
installed-app icons: web.svg, maskable.svg and apple-touch.svg. default.nix turns
these into the PNGs and the .ico.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

WORDMARK = "GOTG"
TAGLINE = "GAMES ON THE GO"
FONT = "FreeSans"


def rgb(colour: list[int]) -> str:
    return "#{:02x}{:02x}{:02x}".format(*colour)


def mark(logo: str, x: float, y: float, size: float, opacity: float = 1.0) -> str:
    """The logo as a nested svg at (x, y), size pixels square."""
    body = re.sub(r"<\?xml.*?\?>|<!--.*?-->", "", logo, flags=re.S).strip()
    body = re.sub(
        r"<svg\b[^>]*>",
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" '
        f'x="{x}" y="{y}" width="{size}" height="{size}">',
        body,
        count=1,
    )
    return body if opacity == 1.0 else f'<g opacity="{opacity}">{body}</g>'


def text(x: float, y: float, size: float, fill: str, words: str, *, spacing: float = 0, anchor: str = "middle", weight: str = "bold") -> str:
    return (
        f'<text x="{x}" y="{y}" font-family="{FONT}" font-weight="{weight}" '
        f'font-size="{size}" letter-spacing="{spacing}" text-anchor="{anchor}" '
        f'fill="{fill}">{words}</text>'
    )


class Scene:
    def __init__(self, theme: dict, logo: str):
        c = theme["colours"]
        self.logo = logo
        self.bg = rgb(c["background"])
        self.panel = rgb(c["panel"])
        self.glow = rgb(c["tile_selected"])
        self.text = rgb(c["text"])
        self.dim = rgb(c["text_dim"])
        self.players = [rgb(p) for p in theme["players"]]

    def backdrop(self, w: int, h: int, cx: float, cy: float, r: float) -> str:
        """The picker's background, lit from behind the mark in its selection blue."""
        return (
            "<defs>"
            f'<radialGradient id="glow" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">'
            f'<stop offset="0" stop-color="{self.glow}" stop-opacity="0.55"/>'
            f'<stop offset="0.55" stop-color="{self.glow}" stop-opacity="0.12"/>'
            f'<stop offset="1" stop-color="{self.glow}" stop-opacity="0"/>'
            "</radialGradient>"
            f'<linearGradient id="shade" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="{self.panel}"/>'
            f'<stop offset="1" stop-color="{self.bg}"/>'
            "</linearGradient>"
            "</defs>"
            f'<rect width="{w}" height="{h}" fill="url(#shade)"/>'
            f'<rect width="{w}" height="{h}" fill="url(#glow)"/>'
        )

    def stripe(self, x: float, y: float, w: float, h: float) -> str:
        """The four player colours, in seat order, as one bar."""
        step = w / len(self.players)
        return "".join(
            f'<rect x="{x + i * step}" y="{y}" width="{step}" height="{h}" fill="{p}"/>'
            for i, p in enumerate(self.players)
        )

    def capsule(self) -> str:
        w, h = 600, 900
        return svg(
            w,
            h,
            self.backdrop(w, h, 300, 330, 420)
            + mark(self.logo, 70, 110, 460)
            + text(300, 690, 150, self.text, WORDMARK, spacing=6)
            + text(300, 760, 34, self.dim, TAGLINE, spacing=6)
            + self.stripe(0, h - 18, w, 18),
        )

    def wide(self) -> str:
        w, h = 920, 430
        return svg(
            w,
            h,
            self.backdrop(w, h, 260, 215, 360)
            + mark(self.logo, 60, 45, 340)
            + text(650, 235, 150, self.text, WORDMARK, spacing=4)
            + text(650, 295, 30, self.dim, TAGLINE, spacing=5)
            + self.stripe(0, h - 12, w, 12),
        )

    def hero(self) -> str:
        """No text: Steam lays logo.png over it, centred or at the bottom left."""
        w, h = 3840, 1240
        return svg(
            w,
            h,
            self.backdrop(w, h, 1920, 620, 1500)
            + mark(self.logo, 2620, 40, 1160, opacity=0.16)
            + self.stripe(0, h - 24, w, 24),
        )

    def logotype(self) -> str:
        """Transparent: the mark and the wordmark, for the top of the hero."""
        w, h = 1280, 400
        return svg(
            w,
            h,
            mark(self.logo, 0, 20, 360)
            + text(390, 265, 250, self.text, WORDMARK, spacing=8, anchor="start")
            + text(398, 345, 54, self.dim, TAGLINE, spacing=9, anchor="start"),
        )

    def icon(self) -> str:
        """The mark on a rounded tile, which is what a list icon reads as at 16px."""
        s = 256
        return svg(
            s,
            s,
            f'<rect width="{s}" height="{s}" rx="48" fill="{self.panel}"/>'
            f'<rect width="{s}" height="{s}" rx="48" fill="{self.glow}" opacity="0.35"/>'
            + mark(self.logo, 8, 8, 240),
        )


    def web(self) -> str:
        """The installed app's icon where the platform draws it as is (desktop, Chrome's lists)."""
        return self.icon()

    def maskable(self) -> str:
        """Android crops this to its own shape: opaque to the edge, the mark inside
        the central 80 % circle that every mask keeps (w3.org/TR/appmanifest, maskable)."""
        s = 512
        inner = s * 0.8 / 2**0.5  # the square inside the safe circle
        return svg(
            s,
            s,
            self.backdrop(s, s, s / 2, s / 2, s * 0.6) + mark(self.logo, (s - inner) / 2, (s - inner) / 2, inner),
        )

    def apple_touch(self) -> str:
        """iOS rounds the corners itself and shows transparency as black: square and opaque."""
        s = 180
        return svg(s, s, self.backdrop(s, s, s / 2, s / 2, s * 0.6) + mark(self.logo, 14, 14, s - 28))


def svg(w: int, h: int, body: str) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
        f'viewBox="0 0 {w} {h}">{body}</svg>\n'
    )


def main() -> None:
    logo_path, theme_path, out = (Path(a) for a in sys.argv[1:4])
    scene = Scene(json.loads(theme_path.read_text()), logo_path.read_text())
    out.mkdir(parents=True, exist_ok=True)
    for name, draw in {
        "capsule": scene.capsule,
        "wide": scene.wide,
        "hero": scene.hero,
        "logo": scene.logotype,
        "icon": scene.icon,
        "web": scene.web,
        "maskable": scene.maskable,
        "apple-touch": scene.apple_touch,
    }.items():
        (out / f"{name}.svg").write_text(draw())


if __name__ == "__main__":
    main()
