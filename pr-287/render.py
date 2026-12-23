"""Before/after of PR 287 from the gdb probe logs and objdump of both builds."""
import html, subprocess, sys
before_log, after_log, before_bin, after_bin, out = sys.argv[1:6]

def dis(b):
    r = subprocess.run(["objdump","-d","-M","intel","--no-show-raw-insn",
        "--start-address=0xcaad70","--stop-address=0xcaad9e",b],capture_output=True,text=True).stdout
    ls=[l.split("\t",1)[0].strip()+"  "+" ".join(l.split("\t")[1:]).split("#")[0].strip()
            for l in r.splitlines() if l.startswith("  caa")]
    out=[]
    for l in ls:
        out.append(l)
        if " jmp " in l: return out+["(then padding, never run)"]
    return out

def log(p):
    keep=[]
    for l in open(p,errors="replace"):
        l=l.rstrip()
        if any(k in l for k in ("ENTER mRF","RETURN mRF","SIGSEGV","#0 ","#1 ","#2 ","mounting forest")):
            for k2 in ("ENTER mRF","RETURN mRF"):
                if k2 in l: l=l[l.index(k2):]
            keep.append(l.replace("[INFO | game] [PC]","").strip())
    hits=sum("HIT block setup" in l for l in open(p,errors="replace"))
    return keep, hits

cols=[]
for title,lg,b in (("Before: Nookery 1.0 as released",before_log,before_bin),
                   ("After: PR 287 patched",after_log,after_bin)):
    k,h=log(lg)
    lines=[f"gdb, every block forced to collision NULL, type 255 ({h} block(s) reached)"]+k[:8]+["","block setup at 0xcaad70:"]+dis(b)
    cols.append((title,lines))

W,lh,pad=720,17,14
H=max(len(c[1]) for c in cols)*lh+90
svg=[f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W}" height="{H+30}"><rect width="100%" height="100%" fill="#1e1e1e"/>']
for i,(t,ls) in enumerate(cols):
    x=i*W+pad
    svg.append(f'<text x="{x}" y="32" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="{"#ff7b72" if i==0 else "#7ee787"}">{html.escape(t)}</text>')
    for j,l in enumerate(ls):
        c="#ff7b72" if "SIGSEGV" in l or "#0" in l else "#7ee787" if ("test" in l and "r12" in l) or "je " in l or "RETURN" in l else "#d0d0d0"
        svg.append(f'<text x="{x}" y="{64+j*lh}" font-family="DejaVu Sans Mono" font-size="12.5" fill="{c}" xml:space="preserve">{html.escape(l[:96])}</text>')
svg.append(f'<text x="{pad}" y="{H+18}" font-family="DejaVu Sans" font-size="13" fill="#9a9a9a">Legend: red = the Nookery#144 crash (SIGSEGV in mRF_CheckBeastRoad); green = the added NULL-collision skip, and the function returning.</text></svg>')
open(out+".svg","w").write("\n".join(svg))
subprocess.run(["rsvg-convert","-o",out,out+".svg"],check=True)
