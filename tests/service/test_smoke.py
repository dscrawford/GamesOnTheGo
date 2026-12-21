"""gotg-smoke against a real service: what the PostSync Job and the hourly check decide."""

from __future__ import annotations

import json

import pytest
from harness import serve

from gotg import smoke
from gotg.catalog import CatalogStore
from gotg.service.app import Config
from gotg.tokens import TokenStore

REV = "0123456789abcdef0123456789abcdef01234567"
ADMIN = "admin-token"


@pytest.fixture
def deployment(tmp_path):
    """gotg-api (tokens, admin) and gotg-library (catalog, asking gotg-api about bearers), as deployed."""
    root = tmp_path / "Games"
    (root / "n64").mkdir(parents=True)
    rom = root / "n64" / "zelda.z64"
    rom.write_bytes(b"rom")
    catalog = CatalogStore(db=tmp_path / "catalog.db", roots=[root])
    catalog.upsert(
        "n64",
        "usa.the_legend_of_zelda",
        {
            "handler": "single_file",
            "title": "Zelda",
            "files": [{"name": "zelda.z64", "path": str(rom), "size_bytes": 3, "mtime": 1}],
        },
    )
    tokens = TokenStore(tmp_path / "tokens.db")
    with serve(Config(token="client", admin_token=ADMIN), token_store=tokens, revision=REV) as api:
        library_config = Config(token="client", auth_url=api.url)
        with serve(library_config, None, catalog, revision=REV) as library:
            yield api.url, library.url, tokens


def test_a_good_deploy_passes_and_leaves_no_live_qa_token(deployment, capsys):
    api, library, tokens = deployment
    smoke.deploy(api, api, library, REV, ADMIN, suffix="abc123")
    out = capsys.readouterr().out
    assert "ok  gotg-library serves the catalog to it" in out
    [row] = [t for t in tokens.tokens() if t["name"] == "qa-smoke-abc123"]
    assert row["user"] == "qa-smoke" and row["revoked_at"] is not None


def test_a_pin_that_is_not_the_running_build_fails(deployment):
    api, library, _ = deployment
    with pytest.raises(smoke.Failed, match="gotg-api runs"):
        smoke.deploy(api, api, library, "f" * 40, ADMIN)


def test_a_wrong_admin_token_fails_before_anything_is_minted(deployment):
    api, library, tokens = deployment
    with pytest.raises(smoke.Failed, match="invite is minted"):
        smoke.deploy(api, api, library, REV, "wrong")
    assert tokens.tokens() == []


def test_the_cli_refuses_without_a_pinned_revision(capsys):
    assert smoke.main(["deploy", "--revision", "main"]) == 1
    assert "40-hex" in capsys.readouterr().err


@pytest.mark.parametrize(
    ("files", "pending"),
    [
        (["src/gotg/service/app.py", "docs/x.md"], ["src/gotg/service/app.py"]),
        (["src/gotg/indexer/rules.yaml", "src/client/bin/gotg"], []),
        (["pyproject.toml"], ["pyproject.toml"]),
        ([], []),
    ],
)
def test_only_what_the_image_serves_counts_as_behind(files, pending):
    assert smoke.needs_new_image(files) == pending


def fake_github(files, behind_by=0):
    def send(method, url, token=None, body=None):
        if url.startswith("https://api.github.com/"):
            assert url.endswith(f"/compare/{REV}...master")
            payload = {"ahead_by": len(files), "behind_by": behind_by, "files": [{"filename": f} for f in files]}
            return 200, {}, json.dumps(payload).encode()
        return smoke.call(method, url, token, body)

    return send


def test_behind_passes_when_master_changed_nothing_served(deployment):
    api, _, _ = deployment
    smoke.behind(api, "dscrawford/GamesOnTheGo", "master", send=fake_github(["docs/a.md", "src/client/lib/x.sh"]))


def test_behind_fails_when_master_changed_the_service(deployment):
    api, _, _ = deployment
    with pytest.raises(smoke.Failed, match="src/gotg/saves.py"):
        smoke.behind(api, "dscrawford/GamesOnTheGo", "master", send=fake_github(["src/gotg/saves.py"]))
