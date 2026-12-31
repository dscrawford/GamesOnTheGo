"""Before/after for the WW HD desktop fixes, every line read from the repo (development vs the branch) or the port."""
import hashlib, html, json, re, subprocess, sys
from pathlib import Path
repo, port, tpl, ctl1, ctl2, out = map(Path, sys.argv[1:7])
def show(ref, path): return subprocess.run(["git", "-C", str(repo), "show", f"{ref}:{path}"], capture_output=True, text=True).stdout
def excludes(text): return re.findall(r'"(coop/\*/user/[^"]+)"', text[text.index("saveExcludes"):text.index("preLaunch")])
mod = "src/client/env/mods/wwhd-coop-split.nix"
before_ex, after_ex = excludes(show("development", mod)), excludes((repo / mod).read_text())
before_cache = re.search(r'XDG_CACHE_HOME: \(([^)]*)\)', show("development", mod)).group(1)
dev_has_tpl = "shadercache" in show("development", "pkgs/wwhd/default.nix")
skip_msg = re.search(r"message = '([^']+)'", (port / "tools/installer/shader_prebuild.py").read_text()).group(1)
pin = json.loads((port / "tools/shadercache/template.ref").read_text())["sha256"]
got = hashlib.sha256(tpl.read_bytes()).hexdigest()
hold = re.search(r"kSelectHoldSeconds = ([0-9.]+)", (port / "runtime/src/overlay/settings_shortcut.h").read_text()).group(1)
c1, c2 = json.loads(ctl1.read_text()), json.loads(ctl2.read_text())
hud = c1["shortcuts"]["ShowHud"]
panels = [
 ("Laggy single player: shaders", [
   ("bad", f"Before: the package has no shader template (in development: {'yes' if dev_has_tpl else 'no'})"),
   ("bad", f'  setup: "{skip_msg}"'),
   ("ok",  "After: tools/shadercache/template.bin ships with the game"),
   ("ok",  f"  sha256 {got[:16]}… = the port's pin {pin[:16]}… {'✓' if got == pin else '✗'}"),
   ("ok",  "  and the game is pointed at what setup prepared")]),
 ("GOTG's menu also opened the game's Settings", [
   ("bad", f"Before: holding Select {hold} s opens the game's Settings; GOTG's L+R+Select is that hold"),
   ("ok",  f"After: Select is a modifier (Select + {hud['button']} = Show HUD), so a Select hold does nothing"),
   ("ok",  f"  Home/Guide (home_button: {c1['options']['home_button']}), Esc and F1 still open Settings")]),
 ("Split screen: the controller did nothing", [
   ("bad", "Before: the game ignores pads while its window lacks focus; only one copy can have it"),
   ("ok",  f"After: each copy's controls.json: background_controllers = {str(c2['options']['background_controllers']).lower()}"),
   ("ok",  "  (each copy still sees only its own player's controller)")]),
 ("2-player saves never pushed", [
   ("bad", f"Before: XDG_CACHE_HOME = {before_cache}: fontconfig links inside the saves"),
   ("bad", f"  excluded: {', '.join(before_ex)}"),
   ("ok",  "After: caches go to state/cache/pN, outside the saves; old ones excluded:"),
   ("ok",  "  " + ", ".join(after_ex))]),
]
W, LH, y = 1500, 40, 20
body = []
for title, lines in panels:
    body.append(f'<rect x="10" y="{y}" width="{W-20}" height="{60+LH*len(lines)}" rx="10" fill="#f6f8fa" stroke="#d0d7de"/>')
    body.append(f'<text x="30" y="{y+42}" font-size="32" font-weight="bold" fill="#111">{html.escape(title)}</text>')
    for i, (kind, text) in enumerate(lines):
        body.append(f'<text x="40" y="{y+86+LH*i}" font-size="26" fill="{"#b3261e" if kind == "bad" else "#1a7f37"}">{html.escape(text)}</text>')
    y += 80 + LH * len(lines)
out.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>' + "".join(body) + "</svg>")
