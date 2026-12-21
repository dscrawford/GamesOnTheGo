"""Post-deploy checks of a running GOTG, stdlib only so they run from the service image itself.

`gotg-smoke deploy` is the Argo PostSync Job: health, the pinned revision, the
catalog through the library, and a throwaway token claimed, used and revoked.
`gotg-smoke behind` is the hourly one: the deployed revision against master.
"""

from __future__ import annotations

import argparse
import json
import os
import secrets
import sys
import urllib.error
import urllib.request
from collections.abc import Callable, Iterable

# Changes to these on master are not live until a new image is pinned.
SERVED_FROM_IMAGE = ("src/gotg/", "pyproject.toml", "nix/gotg-proxy.nix", "nix/gotg-web.nix", "nix/emulatorjs.nix")
NOT_SERVED = ("src/gotg/indexer/",)
TIMEOUT = 20


class Failed(Exception):
    """A check that did not hold; its message says which and what was seen."""


def call(
    method: str, url: str, token: str | None = None, body: object | None = None, timeout: float = TIMEOUT
) -> tuple[int, dict[str, str], bytes]:
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        request.add_header("Content-Type", "application/json")
    request.add_header("User-Agent", "gotg-smoke")
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310 -- URLs come from our flags
            return response.status, dict(response.headers), response.read()
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers or {}), error.read()


def expect(what: str, ok: bool, seen: object = "") -> None:
    if not ok:
        raise Failed(f"{what}: {seen}")
    print(f"ok  {what}", flush=True)


def check_version(name: str, base: str, revision: str, send=call) -> None:
    status, headers, body = send("GET", f"{base}/healthz")
    expect(f"{name} /healthz", status == 200, status)
    status, headers, body = send("GET", f"{base}/version")
    expect(f"{name} /version answers", status == 200, status)
    said = json.loads(body)
    expect(f"{name} runs {revision[:12]}", said.get("revision") == revision, said.get("revision"))
    expect(f"{name} names its revision on every answer", headers.get("X-Gotg-Revision") == revision, headers)


def deploy(
    api: str,
    admin: str,
    library: str,
    revision: str,
    admin_token: str,
    send: Callable = call,
    suffix: str | None = None,
) -> None:
    """Everything a deploy must have got right, in the order a failure is easiest to read."""
    for name, base in (("gotg-api", api), ("gotg-library", library)):
        check_version(name, base, revision, send)

    name = f"qa-smoke-{suffix or secrets.token_hex(3)}"
    status, _, body = send(
        "POST", f"{admin}/admin/invites", admin_token, {"name": name, "user": "qa-smoke", "ttl_days": 1}
    )
    expect("an invite is minted for a throwaway qa user", status == 200, (status, body[:200]))
    code = json.loads(body)["code"]
    token = ""
    try:
        status, _, body = send("POST", f"{api}/claim", None, {"code": code})
        expect("the invite claims once", status == 200, (status, body[:200]))
        token = json.loads(body)["token"]
        status, _, body = send("POST", f"{api}/claim", None, {"code": code})
        expect("and not twice", status == 410, status)
        status, _, body = send("GET", f"{api}/auth/whoami", token)
        expect("gotg-api knows the new token", status == 200 and json.loads(body).get("name") == name, body[:200])
        status, _, body = send("GET", f"{library}/catalog", token)
        games = json.loads(body).get("games", []) if status == 200 else []
        expect("gotg-library serves the catalog to it", status == 200 and len(games) > 0, (status, len(games)))
    finally:
        status, _, _ = send("DELETE", f"{admin}/admin/tokens/{name}", admin_token)
    expect("the qa token is revoked", status == 200, status)
    status, _, _ = send("GET", f"{api}/auth/whoami", token)
    expect("and refused after", status == 401, status)


def needs_new_image(files: Iterable[str]) -> list[str]:
    """The changed paths that the service images serve."""
    return [f for f in files if f.startswith(SERVED_FROM_IMAGE) and not f.startswith(NOT_SERVED)]


def behind(api: str, repo: str, branch: str, send: Callable = call) -> None:
    """Fail when `branch` changed what the image serves since the deployed revision."""
    status, _, body = send("GET", f"{api}/version")
    expect("gotg-api /version answers", status == 200, status)
    deployed = json.loads(body)["revision"]
    expect("the deployed image names a commit", len(deployed) == 40, deployed)
    status, _, body = send("GET", f"https://api.github.com/repos/{repo}/compare/{deployed}...{branch}")
    expect(f"GitHub compares {deployed[:12]} with {branch}", status == 200, (status, body[:200]))
    compared = json.loads(body)
    if compared.get("behind_by", 0):
        print(f"note: {deployed[:12]} has commits {branch} lacks: a branch build is deployed", flush=True)
    pending = needs_new_image(f["filename"] for f in compared.get("files", []))
    expect(
        f"nothing on {branch} that the service serves is undeployed ({compared.get('ahead_by', 0)} commits ahead)",
        not pending,
        ", ".join(pending[:10]),
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="gotg-smoke", description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    one = sub.add_parser("deploy", help="the PostSync checks")
    one.add_argument("--api", default=os.environ.get("GOTG_SMOKE_API", "http://gotg-api"))
    one.add_argument("--admin", default=os.environ.get("GOTG_SMOKE_ADMIN", "http://gotg-api-admin"))
    one.add_argument("--library", default=os.environ.get("GOTG_SMOKE_LIBRARY", "http://gotg-library"))
    one.add_argument("--revision", default=os.environ.get("GOTG_SMOKE_REVISION", ""))
    two = sub.add_parser("behind", help="is the deployed revision behind what master serves")
    two.add_argument("--api", default=os.environ.get("GOTG_SMOKE_API", "http://gotg-api"))
    two.add_argument("--repo", default="dscrawford/GamesOnTheGo")
    two.add_argument("--branch", default="master")
    args = parser.parse_args(argv)
    try:
        if args.command == "deploy":
            if len(args.revision) != 40:
                raise Failed(f"--revision must be the pinned 40-hex commit, not {args.revision!r}")
            admin_token = os.environ.get("GOTG_ADMIN_TOKEN", "")
            if not admin_token:
                raise Failed("GOTG_ADMIN_TOKEN is not set")
            deploy(args.api.rstrip("/"), args.admin.rstrip("/"), args.library.rstrip("/"), args.revision, admin_token)
        else:
            behind(args.api.rstrip("/"), args.repo, args.branch)
    except (Failed, OSError, ValueError, KeyError) as error:
        print(f"FAIL {error}", file=sys.stderr, flush=True)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
