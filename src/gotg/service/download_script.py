"""A game's download as a script a person saves and runs: each file resumed and checked by its sha256.

The page's zip cannot resume, and a 200 GiB game outlives one connection."""

from __future__ import annotations

import urllib.parse

SHELLS = ("sh", "ps1")


def _sh(value: str) -> str:
    return "'" + value.replace("'", "'\\''") + "'"


def _ps(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def _url_path(name: str) -> str:
    return "/".join(urllib.parse.quote(s, safe="") for s in name.split("/"))


def filename(game_id: str, shell: str, variant: str = "") -> str:
    return f"gotg-download-{game_id}{'.' + variant if variant else ''}.{shell}"


def render(
    shell: str,
    *,
    game: dict,
    token: str,
    api: str,
    hosts: list[str],
    page: str,
    expires: str,
    runtime: tuple[str, str, list[dict]] | None = None,
) -> str:
    """The script for `game` (a catalog row: platform, id, title, files).

    `runtime` is `(variant, name, files)`: a mod's Windows runtime (`{name, size, sha256}`),
    fetched into the game's folder through `?runtime=<variant>`."""
    files = [{**f, "url": _url_path(f["name"])} for f in game["files"]]
    title = " ".join(str(game.get("title") or game["id"]).split())
    if runtime is not None:
        variant, name, extra = runtime
        q = urllib.parse.quote(variant, safe="")
        files += [
            {
                "name": f["name"],
                "size_bytes": f["size"],
                "sha256": f.get("sha256"),
                "url": f"{_url_path(f['name'])}?runtime={q}",
            }
            for f in extra
        ]
        title = f"{title} + {' '.join(name.split())} for Windows"
    if not all(f.get("sha256") for f in files):
        raise ValueError("every file needs a sha256 to be checked")
    game = {**game, "title": title}
    variant = runtime[0] if runtime else ""
    args = dict(
        game=game,
        token=token,
        api=api.rstrip("/"),
        hosts=hosts,
        page=page,
        expires=expires,
        files=files,
        variant=variant,
    )
    if shell == "sh":
        return _render_sh(**args)
    if shell == "ps1":
        return _render_ps1(**args)
    raise ValueError(f"no such shell: {shell!r}")


def _render_sh(*, game, token, api, hosts, page, expires, files, variant) -> str:
    total = sum(f["size_bytes"] for f in files)
    lines = "\n".join(
        f"fetch {_sh(f['url'])} {_sh(f['name'])} {int(f['size_bytes'])} {_sh(f['sha256'])}" for f in files
    )
    return f"""#!/bin/sh
# Downloads {game["title"]} ({game["platform"]}/{game["id"]}) from GOTG, resuming where it stopped.
#   sh {filename(game["id"], "sh", variant)} [folder]     (default ./{game["id"]})
# Run it again to carry on after a cut-off. Its token reads this game alone until
# {expires}; then get a new script from {page}
set -eu

API={_sh(api)}
GAME={_sh(f"{game['platform']}/{game['id']}")}
PAGE={_sh(page)}
TOKEN={_sh(token)}
HOSTS={_sh(" ".join(hosts))}
DEST=${{1:-{_sh(game["id"])}}}
COUNT={len(files)}
TOTAL={total}

die() {{ printf 'gotg-download: %s\\n' "$*" >&2; exit 1; }}
command -v curl >/dev/null 2>&1 || die "needs curl"
if command -v sha256sum >/dev/null 2>&1; then
  sha() {{ sha256sum "$1" | cut -d' ' -f1; }}
elif command -v shasum >/dev/null 2>&1; then
  sha() {{ shasum -a 256 "$1" | cut -d' ' -f1; }}
else
  die "needs sha256sum or shasum"
fi
size() {{ if [ -f "$1" ]; then wc -c <"$1" | tr -d ' '; else echo 0; fi; }}
auth="Authorization: Bearer $TOKEN"

# A byte host's port moves when its tunnel reconnects: ask for today's, else use the ones above.
fresh=$(curl -fsS --connect-timeout 20 -H "$auth" "$API/catalog/$GAME" 2>/dev/null | tr -d '\\n' |
  sed -n 's/.*"files_urls": *\\[\\([^]]*\\)\\].*/\\1/p' | tr -d '" ' | tr ',' ' ') || fresh=""
[ -n "$fresh" ] && HOSTS=$fresh

mkdir -p "$DEST"
printf 'Downloading %s files (%s bytes) into %s\\n' "$COUNT" "$TOTAL" "$DEST"
n=0

fetch() {{
  url=$1 name=$2 want=$3 sum=$4 out="$DEST/$2" part="$DEST/$2.part"
  n=$((n + 1))
  # A file is moved into place only once its sha256 matched.
  [ "$(size "$out")" = "$want" ] && return 0
  mkdir -p "$(dirname "$out")"
  [ "$(size "$part")" -gt "$want" ] && rm -f "$part"
  printf '[%s/%s] %s\\n' "$n" "$COUNT" "$name"
  for _ in 1 2; do
    for host in $HOSTS; do
      [ "$(size "$part")" = "$want" ] && break
      if code=$(curl -fL -# -C - --connect-timeout 20 --retry 5 --retry-delay 5 --retry-connrefused \\
        -H "$auth" -w '%{{http_code}}' -o "$part" "$host/games/$GAME/$url"); then
        break
      fi
      case $code in
        401 | 403) die "the token in this script has expired or was revoked: download a new one from $PAGE" ;;
        416) rm -f "$part" ;;
      esac
      printf 'gotg-download: %s did not finish from %s; trying the next host\\n' "$name" "$host" >&2
    done
    [ "$(size "$part")" = "$want" ] || die "$name: no host could send it; run this script again later"
    [ "$(sha "$part")" = "$sum" ] && {{ mv -f "$part" "$out"; return 0; }}
    printf 'gotg-download: %s arrived damaged; fetching it again\\n' "$name" >&2
    rm -f "$part"
  done
  die "$name: the bytes do not match the catalog; download a new script from $PAGE"
}}

{lines}

printf 'Done: %s files in %s\\n' "$COUNT" "$DEST"
"""


def _render_ps1(*, game, token, api, hosts, page, expires, files, variant) -> str:
    rows = ",\n".join(
        f"  [pscustomobject]@{{ Url = {_ps(f['url'])}; Name = {_ps(f['name'])}; "
        f"Size = {int(f['size_bytes'])}; Sha = {_ps(f['sha256'])} }}"
        for f in files
    )
    host_list = ", ".join(_ps(h) for h in hosts)
    return f"""# Downloads {game["title"]} ({game["platform"]}/{game["id"]}) from GOTG, resuming where it stopped.
#   powershell -ExecutionPolicy Bypass -File {filename(game["id"], "ps1", variant)} [folder]   (default .\\{game["id"]})
# Run it again to carry on after a cut-off. Its token reads this game alone until
# {expires}; then get a new script from {page}
$ErrorActionPreference = 'Stop'

$Api = {_ps(api)}
$Game = {_ps(f"{game['platform']}/{game['id']}")}
$Page = {_ps(page)}
$Token = {_ps(token)}
$Hosts = @({host_list})
$Dest = if ($args.Count -gt 0) {{ $args[0] }} else {{ {_ps(game["id"])} }}
$Files = @(
{rows}
)

function Die($message) {{ [Console]::Error.WriteLine("gotg-download: $message"); exit 1 }}
function Size($path) {{ if (Test-Path -LiteralPath $path) {{ (Get-Item -LiteralPath $path).Length }} else {{ 0 }} }}
# curl.exe ships with Windows 10 and later; plain `curl` in Windows PowerShell is another command.
$Curl = Get-Command curl.exe, curl -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $Curl) {{ Die 'needs curl.exe (Windows 10 or later)' }}
$Auth = "Authorization: Bearer $Token"

# A byte host's port moves when its tunnel reconnects: ask for today's, else use the ones above.
try {{
  $asked = @{{ Uri = "$Api/catalog/$Game"; Headers = @{{ Authorization = "Bearer $Token" }}; TimeoutSec = 20 }}
  $fresh = (Invoke-RestMethod @asked).files_urls
  if ($fresh) {{ $Hosts = @($fresh) }}
}} catch {{ }}

New-Item -ItemType Directory -Force -Path $Dest | Out-Null
$total = ($Files | Measure-Object -Property Size -Sum).Sum
Write-Host "Downloading $($Files.Count) files ($total bytes) into $Dest"
$n = 0
foreach ($f in $Files) {{
  $url, $name, $want, $sum = $f.Url, $f.Name, $f.Size, $f.Sha
  $n++
  $out = Join-Path $Dest $name
  $part = "$out.part"
  # A file is moved into place only once its sha256 matched.
  if ((Size $out) -eq $want) {{ continue }}
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
  if ((Size $part) -gt $want) {{ Remove-Item -LiteralPath $part }}
  Write-Host "[$n/$($Files.Count)] $name"
  $done = $false
  foreach ($attempt in 1, 2) {{
    foreach ($h in $Hosts) {{
      if ((Size $part) -eq $want) {{ break }}
      $code = & $Curl.Source -fL -# -C - --connect-timeout 20 --retry 5 --retry-delay 5 --retry-connrefused `
        -H $Auth -w '%{{http_code}}' -o $part "$h/games/$Game/$url"
      if ($LASTEXITCODE -eq 0) {{ break }}
      if ($code -eq '401' -or $code -eq '403') {{
        Die "the token in this script has expired or was revoked: download a new one from $Page"
      }}
      if ($code -eq '416') {{ Remove-Item -LiteralPath $part -ErrorAction SilentlyContinue }}
      [Console]::Error.WriteLine("gotg-download: $name did not finish from $h; trying the next host")
    }}
    if ((Size $part) -ne $want) {{ Die "${{name}}: no host could send it; run this script again later" }}
    if ((Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash.ToLower() -eq $sum) {{
      Move-Item -Force -LiteralPath $part -Destination $out
      $done = $true
      break
    }}
    [Console]::Error.WriteLine("gotg-download: $name arrived damaged; fetching it again")
    Remove-Item -LiteralPath $part
  }}
  if (-not $done) {{ Die "${{name}}: the bytes do not match the catalog; download a new script from $Page" }}
}}
Write-Host "Done: $($Files.Count) files in $Dest"
"""
