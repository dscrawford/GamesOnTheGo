"""Run the proxy, configured entirely from the environment.

Environment rather than a file, because that is what a Kubernetes Secret
mounts most naturally, and because a config file holding credentials is one
more thing to get the permissions of wrong.
"""

from __future__ import annotations

import os
import sys
import threading
from collections.abc import Mapping
from pathlib import Path

from ..catalog import CatalogStore
from ..hosts import HostStore
from ..logs import DEFAULT_MAX_UPLOAD_BYTES, DEFAULT_QUOTA_BYTES, LogsStore
from ..machines import MachineStore
from ..played import PlayedStore
from ..ports import DEFAULT_MAX_BYTES as PORTS_MAX_BYTES
from ..ports import DEFAULT_MAX_WIN_BYTES as PORTS_MAX_WIN_BYTES
from ..ports import PortsStore
from ..runtimes import root_from_env as runtimes_root_from_env
from ..saves import DEFAULT_KEEP, DEFAULT_MAX_BYTES, SavesStore
from ..tokens import TokenStore
from .app import Config, make_server
from .artcache import ArtCache


def _number(env: Mapping[str, str], name: str, fallback: float) -> float:
    """A float from the environment, or a refusal to start.

    Not a silent fallback: an operator who typed GOTG_UPSTREAM_RATE=2O meant
    to pace the upstream, and a service that quietly kept the default would
    lean on somebody else's quota at ten times the rate they asked for.
    """
    raw = env.get(name, "")
    if not raw:
        return fallback
    try:
        value = float(raw)
    except ValueError:
        raise ValueError(f"{name} is not a number: {raw!r}") from None
    if value < 0:
        raise ValueError(f"{name} cannot be negative: {raw!r}")
    return value


def _secret(env: Mapping[str, str], name: str) -> str:
    """A credential from NAME_FILE (a mounted Secret; wins) or NAME itself.

    A file that cannot be read is a refusal, not an empty secret: sign-in
    would otherwise look configured and fail on the first login.
    """
    path = env.get(name + "_FILE", "")
    if path:
        try:
            return Path(path).read_text().strip()
        except OSError as e:
            raise ValueError(f"{name}_FILE is unreadable: {e}") from None
    return env.get(name, "")


def _flag(env: Mapping[str, str], name: str, fallback: bool) -> bool:
    raw = env.get(name, "").strip().lower()
    if not raw:
        return fallback
    if raw in ("1", "true", "yes", "on"):
        return True
    if raw in ("0", "false", "no", "off"):
        return False
    raise ValueError(f"{name} is not a boolean: {raw!r}")


def _alias(env: Mapping[str, str], name: str, legacy: str) -> str:
    """NAME, or its earlier GOTG_OAUTH_* spelling. The new name wins."""
    return env.get(name, "") or env.get(legacy, "")


def _oidc_provider(env: Mapping[str, str]) -> str:
    provider = _alias(env, "GOTG_OIDC_PROVIDER", "GOTG_OAUTH_PROVIDER").strip().lower()
    # The OAUTH spelling defaulted to github once a client id was given.
    if not provider and _alias(env, "GOTG_OIDC_CLIENT_ID", "GOTG_OAUTH_CLIENT_ID"):
        return "github"
    return provider


def _oidc_redirect(env: Mapping[str, str]) -> str:
    explicit = _alias(env, "GOTG_OIDC_REDIRECT_URL", "GOTG_OAUTH_REDIRECT_URI")
    public = (env.get("GOTG_WEB_URL") or env.get("GOTG_PUBLIC_URL", "")).rstrip("/")
    if explicit or not public or not _alias(env, "GOTG_OIDC_CLIENT_ID", "GOTG_OAUTH_CLIENT_ID"):
        return explicit
    return f"{public}/auth/callback"


def _session_ttl(env: Mapping[str, str]) -> int:
    if env.get("GOTG_SESSION_TTL") or not env.get("GOTG_OAUTH_SESSION_DAYS"):
        return int(_number(env, "GOTG_SESSION_TTL", 604800))
    return int(_number(env, "GOTG_OAUTH_SESSION_DAYS", 7) * 86400)


def config_from_env(env: Mapping[str, str] | None = None) -> Config:
    env = os.environ if env is None else env
    return Config(
        token=env.get("GOTG_PROXY_TOKEN", ""),
        steamgriddb_key=env.get("STEAMGRIDDB_API_KEY", ""),
        upstream_cache_dir=env.get("GOTG_UPSTREAM_CACHE_DIR", ""),
        art_dir=env.get("GOTG_ART_DIR", ""),
        upstream_rate=_number(env, "GOTG_UPSTREAM_RATE", 2.0),
        upstream_burst=_number(env, "GOTG_UPSTREAM_BURST", 10.0),
        upstream_wait=_number(env, "GOTG_UPSTREAM_WAIT", 5.0),
        igdb_client_id=env.get("IGDB_CLIENT_ID", ""),
        igdb_client_secret=env.get("IGDB_CLIENT_SECRET", ""),
        index_token=env.get("GOTG_INDEX_TOKEN", ""),
        admin_token=env.get("GOTG_ADMIN_TOKEN", ""),
        library_token=env.get("GOTG_LIBRARY_TOKEN", ""),
        stream_token=env.get("GOTG_STREAM_TOKEN", ""),
        stream_allow_networks=tuple(
            n.strip() for n in env.get("GOTG_STREAM_ALLOW_NETWORKS", "").split(",") if n.strip()
        ),
        auth_url=env.get("GOTG_AUTH_URL", "").rstrip("/"),
        files_url=env.get("GOTG_FILES_URL", "").rstrip("/"),
        files_port_file=env.get("GOTG_FILES_PORT_FILE", ""),
        files_preferred_url=env.get("GOTG_FILES_PREFERRED_URL", "").rstrip("/"),
        legacy_user=env.get("GOTG_LEGACY_USER", "legacy"),
        admin_url=env.get("GOTG_ADMIN_URL", "").rstrip("/"),
        public_url=env.get("GOTG_PUBLIC_URL", "").rstrip("/"),
        web_url=env.get("GOTG_WEB_URL", "").rstrip("/"),
        admin_users=tuple(sorted({u.strip().lower() for u in env.get("GOTG_ADMIN_USERS", "").split(",") if u.strip()})),
        web_dir=env.get("GOTG_WEB_DIR", ""),
        oidc_provider=_oidc_provider(env),
        oidc_issuer_url=_alias(env, "GOTG_OIDC_ISSUER_URL", "GOTG_OAUTH_ISSUER").rstrip("/"),
        oidc_client_id=_alias(env, "GOTG_OIDC_CLIENT_ID", "GOTG_OAUTH_CLIENT_ID"),
        oidc_client_secret=_secret(env, "GOTG_OIDC_CLIENT_SECRET") or env.get("GOTG_OAUTH_CLIENT_SECRET", ""),
        oidc_redirect_url=_oidc_redirect(env),
        oidc_allowlist=tuple(
            sorted(
                {
                    p.strip().lower()
                    for p in _alias(env, "GOTG_OIDC_ALLOWLIST", "GOTG_OAUTH_ALLOW").replace("\n", ",").split(",")
                    if p.strip()
                }
            )
        ),
        oidc_authorize_url=_alias(env, "GOTG_OIDC_AUTHORIZE_URL", "GOTG_OAUTH_AUTHORIZE_URL"),
        oidc_token_url=_alias(env, "GOTG_OIDC_TOKEN_URL", "GOTG_OAUTH_TOKEN_URL"),
        oidc_userinfo_url=_alias(env, "GOTG_OIDC_USERINFO_URL", "GOTG_OAUTH_USERINFO_URL"),
        oidc_scopes=_alias(env, "GOTG_OIDC_SCOPES", "GOTG_OAUTH_SCOPES"),
        session_secret=_secret(env, "GOTG_SESSION_SECRET"),
        cookie_name=env.get("GOTG_COOKIE_NAME", "gotg_session"),
        cookie_secure=_flag(env, "GOTG_COOKIE_SECURE", True),
        cookie_samesite=env.get("GOTG_COOKIE_SAMESITE", "Lax").strip().capitalize(),
        session_ttl=_session_ttl(env),
        cors_origins=tuple(o.strip() for o in env.get("GOTG_CORS_ORIGINS", "").split(",") if o.strip()),
    ).validate()


def admin_port_from_env(env: Mapping[str, str] | None = None) -> int | None:
    """The port administration listens on, apart from everything else; None
    keeps it on the one listener, as every deployment had it before."""
    env = os.environ if env is None else env
    raw = env.get("GOTG_ADMIN_PORT", "")
    if not raw:
        return None
    try:
        port = int(raw)
    except ValueError:
        raise ValueError(f"GOTG_ADMIN_PORT must be a port number, not {raw!r}") from None
    if not 0 < port < 65536:
        raise ValueError(f"GOTG_ADMIN_PORT must be a port number, not {raw!r}")
    return port


def hosts_from_env(env: Mapping[str, str] | None = None) -> HostStore | None:
    """The streaming-host registry, or None: no database means /stream answers 503."""
    env = os.environ if env is None else env
    db = env.get("GOTG_HOSTS_DB", "")
    return HostStore(db=Path(db)) if db else None


def machines_from_env(env: Mapping[str, str] | None = None) -> MachineStore | None:
    """Each user's machines and the updates asked of them, or None: /machines answers 503."""
    env = os.environ if env is None else env
    db = env.get("GOTG_MACHINES_DB", "")
    return MachineStore(db=Path(db)) if db else None


def played_from_env(env: Mapping[str, str] | None = None) -> PlayedStore | None:
    """What each user last played, or None: /played answers 503."""
    env = os.environ if env is None else env
    db = env.get("GOTG_PLAYED_DB", "")
    return PlayedStore(db=Path(db)) if db else None


def token_store_from_env(env: Mapping[str, str] | None = None) -> TokenStore | None:
    env = os.environ if env is None else env
    db = env.get("GOTG_TOKENS_DB", "")
    return TokenStore(db=Path(db)) if db else None


def catalog_from_env(env: Mapping[str, str] | None = None) -> CatalogStore | None:
    """The catalog, or None: a deployment with no library roots is one that
    serves only the proxy and saves halves, and says so with a 503."""
    env = os.environ if env is None else env
    db = env.get("GOTG_CATALOG_DB", "")
    roots = [Path(r) for r in env.get("GOTG_LIBRARY_ROOTS", "").split(":") if r]
    if not db and not roots:
        return None
    if not (db and roots):
        raise ValueError("GOTG_CATALOG_DB and GOTG_LIBRARY_ROOTS are set together or not at all")
    return CatalogStore(db=Path(db), roots=roots)


def store_from_env(env: Mapping[str, str] | None = None) -> SavesStore | None:
    """The saves store, or None: a deployment with no data directory is one
    that serves only the proxy half, and says so with a 503."""
    env = os.environ if env is None else env
    root = env.get("GOTG_SAVES_DIR", "")
    if not root:
        return None
    return SavesStore(
        root=Path(root),
        keep=int(env.get("GOTG_SAVES_KEEP", str(DEFAULT_KEEP))),
        max_bytes=int(env.get("GOTG_SAVES_MAX_BYTES", str(DEFAULT_MAX_BYTES))),
    )


def logs_from_env(env: Mapping[str, str] | None = None) -> LogsStore | None:
    """The session-logs store, or None: no directory means /logs answers 503."""
    env = os.environ if env is None else env
    root = env.get("GOTG_LOGS_DIR", "")
    if not root:
        return None
    return LogsStore(
        root=Path(root),
        quota_bytes=int(env.get("GOTG_LOGS_QUOTA_BYTES", str(DEFAULT_QUOTA_BYTES))),
        max_upload_bytes=int(env.get("GOTG_LOGS_MAX_UPLOAD_BYTES", str(DEFAULT_MAX_UPLOAD_BYTES))),
    )


# The environment files the flake's ports and variants are named by: beside
# the service in a checkout; the package says where with GOTG_ENV_GAMES_DIR.
CHECKOUT_GAMES_DIR = Path(__file__).resolve().parents[2] / "client" / "env" / "games"


def games_dir_from_env(env: Mapping[str, str] | None = None) -> Path | None:
    """The environment files, which name a game's ports and variants with or without a ports store."""
    env = os.environ if env is None else env
    games = env.get("GOTG_ENV_GAMES_DIR", "")
    return Path(games) if games else (CHECKOUT_GAMES_DIR if CHECKOUT_GAMES_DIR.is_dir() else None)


def ports_from_env(env: Mapping[str, str] | None = None) -> PortsStore | None:
    """The ports store, or None: no directory means /ports keeps no builds."""
    env = os.environ if env is None else env
    root = env.get("GOTG_PORTS_DIR", "")
    if not root:
        return None
    return PortsStore(
        root=Path(root),
        max_bytes=int(env.get("GOTG_PORTS_MAX_BYTES", str(PORTS_MAX_BYTES))),
        max_win_bytes=int(env.get("GOTG_PORTS_MAX_WIN_BYTES", str(PORTS_MAX_WIN_BYTES))),
        games_dir=games_dir_from_env(env),
    )


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    port = int(os.environ.get("PORT", "8080"))
    try:
        config = config_from_env()
        admin_port = admin_port_from_env()
        if admin_port == port:
            raise ValueError("GOTG_ADMIN_PORT must differ from PORT: it is the point of it")
        catalog = catalog_from_env()
        store = store_from_env()
        logs = logs_from_env()
        ports = ports_from_env()
        token_store = token_store_from_env()
        hosts = hosts_from_env()
        machines = machines_from_env()
        played = played_from_env()
        art = ArtCache(Path(config.art_dir)) if config.art_dir else None
        # A catalog row grants read on its path, so the library must not be
        # able to name what the service itself writes.
        if store and catalog:
            saves_root = Path(os.path.realpath(store.root))
            for root in catalog.roots:
                if saves_root.is_relative_to(root):
                    raise ValueError(f"the saves directory {store.root} is inside library root {root}")
        # Same rule, same reason.
        if ports and catalog:
            ports_root = Path(os.path.realpath(ports.root))
            for root in catalog.roots:
                if ports_root.is_relative_to(root):
                    raise ValueError(f"the ports directory {ports.root} is inside library root {root}")
        if art and catalog:
            art_root = Path(os.path.realpath(art.root))
            for root in catalog.roots:
                if art_root.is_relative_to(root):
                    raise ValueError(f"the art directory {art.root} is inside library root {root}")
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    files_dir = Path(os.environ["GOTG_FILES_DIR"]) if os.environ.get("GOTG_FILES_DIR") else None
    ejs_dir = Path(os.environ["GOTG_EJS_DIR"]) if os.environ.get("GOTG_EJS_DIR") else None
    patches = os.environ.get("GOTG_PLAY_PATCHES_DIR", "")
    play_patches_dir = Path(patches) if patches else None
    roms = os.environ.get("GOTG_PLAY_ROMS_DIR", "")
    play_roms_dir = Path(roms) if roms else None
    recipes = os.environ.get("GOTG_PLAY_RECIPES_DIR", "")
    play_recipes_dir = Path(recipes) if recipes else None
    # Beside the catalog's database by default: the state volume of the pod with the ROMs.
    builds = os.environ.get("GOTG_PLAY_BUILDS_DIR", "") or (str(catalog.db.parent / "play-builds") if catalog else "")
    play_builds_dir = Path(builds) if builds else None
    try:
        stream_slots = int(os.environ.get("GOTG_STREAM_SLOTS", "4"))
        if stream_slots < 1:
            raise ValueError(stream_slots)
    except ValueError:
        print("error: GOTG_STREAM_SLOTS must be a positive integer", file=sys.stderr)
        return 1
    shared = {
        "store": store,
        "logs": logs,
        "ports": ports,
        "catalog": catalog,
        "files_dir": files_dir,
        "ejs_dir": ejs_dir,
        "play_patches_dir": play_patches_dir,
        "play_roms_dir": play_roms_dir,
        "play_recipes_dir": play_recipes_dir,
        "play_builds_dir": play_builds_dir,
        "games_dir": games_dir_from_env(),
        "runtimes_dir": runtimes_root_from_env(),
        "stream_slots": stream_slots,
        "token_store": token_store,
        "hosts": hosts,
        "machines": machines,
        "played": played,
        "art": art,
        # The flake revision the image was built from (nix/packages.nix).
        "revision": os.environ.get("GOTG_REVISION", "") or "unknown",
    }
    server = make_server(  # noqa: S104 — a container listens on all of its own
        "0.0.0.0", port, config, listener="public" if admin_port else "both", **shared
    )
    if admin_port:
        # Its own socket, which the deployment exposes on the tailnet only:
        # gotg-api.dcraw.net reaches the public one from the internet.
        admin = make_server("0.0.0.0", admin_port, config, listener="admin", **shared)  # noqa: S104
        threading.Thread(target=admin.serve_forever, name="admin", daemon=True).start()
    held = [name for name, on in (("steamgriddb", config.steamgriddb_key), ("igdb", config.igdb_client_id)) if on]
    saves = f"saves under {store.root}" if store else "no saves store"
    saves += f", logs under {logs.root}" if logs else ", no logs store"
    saves += f", ports under {ports.root}" if ports else ", no ports store"
    saves += f", stream hosts at {hosts.db}" if hosts else ", no stream hosts"
    saves += f", machines at {machines.db}" if machines else ", no machines"
    saves += f", plays at {played.db}" if played else ", no play history"
    games = f"catalog at {catalog.db}" if catalog else "no catalog"
    creds = ", ".join(held) or "nothing"
    if token_store:
        tokens = f"tokens at {token_store.db}"
    elif config.auth_url:
        tokens = f"tokens asked of {config.auth_url}"
    else:
        tokens = "legacy token only"
    pictures = f"art cached at {art.root}" if art else "no art cache"
    administration = f"administration on :{admin_port} only" if admin_port else "administration on this port"
    print(
        f"gotg service on :{server.server_port}, holding credentials for: {creds}; {saves}; {games}; {tokens};"
        f" {pictures}; {administration}",
        flush=True,
    )
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
