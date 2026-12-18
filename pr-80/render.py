"""PR #80: the picker's streaming rows on master vs the Stream + chooser of the PR branch."""
import re, sys, html
before_md, after_md, out = sys.argv[1:4]
B, A = open(before_md).read(), open(after_md).read()
clean = lambda s: re.sub(r"[*`]", "", s).strip()
old = re.search(r"- \*\*The picker\.\*\* (.*?)\n- \*\*", B, re.S).group(1)
old_row = clean(re.search(r"under \*\*Play Game\*\*: (\*\*[^*]+\*\*)", old).group(1))
assert "one row per runnable host" in old
sec = re.search(r"- \*\*The picker: one Stream, then the machine\.\*\*(.*?)\n- \*\*", A, re.S).group(1)
states = [[clean(c) for c in r.strip().strip("|").split("|")] for r in sec.splitlines()
          if r.strip().startswith("| ") and "State |" not in r]
quote = " ".join(re.search(r"\"(I go to a game[^\"]+)\"", A).group(1).split())
def t(x, y, s, size=15, w="normal", fill="#1f2328", anchor="start"):
    return f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="{w}" fill="{fill}" text-anchor="{anchor}">{html.escape(s)}</text>'
def box(x, y, w, h, fill="#fff", stroke="#d0d7de"):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{fill}" stroke="{stroke}" stroke-width="1.5"/>'
W, H = 1500, 530
p = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>',
     t(30, 40, "PR #80: streaming a game from the picker, before and after", 24, "bold"),
     t(30, 68, f'The owner: "{quote}"', 15, fill="#57606a"),
     t(30, 92, "Rows and states parsed from docs/streaming-per-game.md §4 on master and on the PR branch; host names are the doc's examples.", 13, fill="#57606a")]
# before
p += [t(30, 135, "Before (master): one row per host", 18, "bold", "#57606a"), box(30, 150, 420, 230, "#f6f8fa"),
      t(50, 180, "Zelda — game menu", 16, "bold")]
rows = ["Play Game", old_row, old_row.replace("desktop", "laptop") + "  (greyed: busy)", "…one more row per host"]
for i, r in enumerate(rows):
    p.append(t(60, 220 + i * 36, ("▸ " if i == 1 else "  ") + r, 15, fill="#8c959f" if "greyed" in r or "…" in r else "#1f2328"))
# after: menu
p += [t(500, 135, "After (this PR): one Stream, then choose the machine", 18, "bold", "#1a7f37"), box(500, 150, 300, 160, "#f6f8fa"),
      t(520, 180, "Zelda — game menu", 16, "bold"), t(530, 220, "  Play Game", 15), t(530, 256, "▸ Stream", 15, "bold", "#0969da"),
      '<path d="M 800 250 L 850 250" stroke="#0969da" stroke-width="2.5" marker-end="url(#a)"/>',
      '<defs><marker id="a" markerWidth="10" markerHeight="10" refX="8" refY="5" orient="auto"><path d="M0,0 L10,5 L0,10 z" fill="#0969da"/></marker></defs>']
# chooser
ch_h = 70 + 34 * len(states)
p += [box(860, 150, 610, ch_h, "#fff", "#0969da"), t(880, 180, "Stream Zelda from…", 16, "bold")]
for i, (state, frm, ok) in enumerate(states):
    grey = ok.lower().startswith("greyed")
    label = f"desktop  {state}" if i == 0 else f"host {i+1}  {state}"
    reason = ok if grey else ("choosable" if ok.startswith("yes") else ok)
    y = 214 + i * 34
    p.append(t(880, y, ("▸ " if i == 0 else "  ") + label, 15, "bold" if i == 0 else "normal", "#8c959f" if grey else "#1f2328"))
    p.append(t(1110, y, reason.split(" (")[0][:52], 13, fill="#8c959f" if grey else "#1a7f37"))
y = 150 + ch_h + 40
for line in ["Greyed entries stay listed with their reason. The chooser opens even when only one machine can run the game.",
             "Choosing a machine runs gotg stream play <host> <game>. The website's game page (card 11) works the same way."]:
    p.append(t(500, y, line, 14, fill="#57606a")); y += 24
p.append("</svg>")
open(out, "w").write("\n".join(p))
