"""The overlay over a port: the N64 drawing with Z lit by either trigger, and the footer after X, from the branch's files."""
import re, sys, base64
from pathlib import Path

R = Path(sys.argv[1])
scene = (R / "rust/crates/gotg-killswitch/src/scene.rs").read_text()
const = lambda n: re.search(rf'pub const {n}: &str =\s*"([^"]*)"', scene)[1]
before = const("WHOLE_KEYS") + const("RESET_ALL_KEY") + const("CLOSE_KEY")
after = const("ASK_DEFAULTS")
yaml = (R / "config/controllers/n64.yaml").read_text()
also = dict(re.findall(r"^  ([a-z_]+): ([a-z_]+)$", yaml[yaml.index("\nalso:"):yaml.index("\n\n", yaml.index("\nalso:"))], re.M))
art = base64.b64encode((R / "src/ui/assets/controllers/n64.svg").read_bytes()).decode()
W = 1280
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="620" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#16181d"/>
<text x="40" y="50" fill="#f2f2f2" font-size="28" font-weight="bold">The overlay over a port: X on the whole drawing</text>
<text x="40" y="84" fill="#9aa0a6" font-size="17">The footer text is scene.rs's; also: in n64.yaml lights {", ".join(f"{k} as {v}" for k, v in also.items())} (Z), so RT lights Z too.</text>
<image x="380" y="110" width="520" height="300" xlink:href="data:image/svg+xml;base64,{art}"/>
<text x="40" y="460" fill="#9aa0a6" font-size="18">Before: X resets the walk; a mapping changed in the port's own menu stays</text>
<rect x="40" y="474" width="{W-80}" height="40" rx="8" fill="#23262d"/>
<text x="60" y="501" fill="#f2f2f2" font-size="18" xml:space="preserve">{before}</text>
<text x="40" y="556" fill="#5fd38d" font-size="18">After: then asks, and held A starts the game again on GOTG's mapping</text>
<rect x="40" y="570" width="{W-80}" height="40" rx="8" fill="#23262d" stroke="#5fd38d"/>
<text x="60" y="597" fill="#f2f2f2" font-size="18" xml:space="preserve">{after}</text>
</svg>'''
Path(sys.argv[2]).write_text(svg)
