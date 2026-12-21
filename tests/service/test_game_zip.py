"""GET /games/<platform>/<id>: a whole game as one stored zip, built as it streams."""

from __future__ import annotations

import io
import os
import struct
import zipfile
import zlib

import pytest
from harness import send, serve, world_subprocess

from gotg.catalog import CatalogStore
from gotg.service import gamezip
from gotg.service.app import Config
from gotg.service.routes_files import MemberReader

CLIENT = "client-token"
GAME = "world.big_game"
FILES = {
    "default.xex": b"\x00XEX" * 1000,
    "game/levels.rpf": bytes(range(256)) * 4096,
    "game/dlc/pack_000.rpf": b"pack zero",
    "empty.txt": b"",
}


@pytest.fixture
def library(tmp_path):
    root = tmp_path / "Torrents"
    for name, data in FILES.items():
        path = root / "release" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    return root


@pytest.fixture
def catalog(tmp_path, library):
    store = CatalogStore(db=tmp_path / "state" / "catalog.db", roots=[library])
    store.upsert(
        "xboxseries",
        GAME,
        {
            "handler": "xbox_series_dump",
            "title": "Big Game",
            "files": [
                {"name": n, "path": str(library / "release" / n), "size_bytes": len(d), "mtime": 1700000000}
                for n, d in FILES.items()
            ],
        },
    )
    return store


@pytest.fixture
def tokens(tmp_path):
    from gotg.tokens import TokenStore

    return TokenStore(db=tmp_path / "state" / "tokens.db")


@pytest.fixture
def base(catalog, tokens):
    with serve(Config(token=CLIENT), None, catalog, token_store=tokens) as server:
        yield server.url


def get(base, path, **kwargs):
    return send(f"{base}{path}", **kwargs)


def unzip(body):
    archive = zipfile.ZipFile(io.BytesIO(body))
    assert archive.testzip() is None  # every CRC checks out
    return {info.filename: archive.read(info) for info in archive.infolist()}


def test_a_multi_file_game_streams_as_one_zip_of_every_member(base):
    status, headers, body = get(base, f"/games/xboxseries/{GAME}")
    assert status == 200
    assert headers["Content-Type"] == "application/zip"
    assert headers["Content-Length"] == str(len(body))
    assert headers["Content-Disposition"] == f"attachment; filename*=UTF-8''{GAME}.zip"
    assert headers["Accept-Ranges"] == "none"
    assert unzip(body) == {f"{GAME}/{n}": d for n, d in FILES.items()}


def test_members_are_stored_not_compressed(base):
    _, _, body = get(base, f"/games/xboxseries/{GAME}")
    for info in zipfile.ZipFile(io.BytesIO(body)).infolist():
        assert info.compress_type == zipfile.ZIP_STORED
        assert info.compress_size == info.file_size
    # The bytes of a member appear verbatim, right after its local header.
    assert FILES["game/levels.rpf"] in body


def test_head_promises_the_length_get_sends(base):
    status, headers, body = get(base, f"/games/xboxseries/{GAME}", method="HEAD")
    assert status == 200 and body == b""
    _, _, full = get(base, f"/games/xboxseries/{GAME}")
    assert headers["Content-Length"] == str(len(full))


def test_a_range_is_ignored_and_the_whole_archive_sent(base):
    status, headers, body = get(base, f"/games/xboxseries/{GAME}", headers={"Range": "bytes=100-"})
    assert status == 200 and "Content-Range" not in headers
    assert unzip(body).keys() == {f"{GAME}/{n}" for n in FILES}


def test_the_zip64_records_are_written_and_read_back(base, monkeypatch):
    # Every size and offset counts as overflowing, so the ZIP64 path runs on small files.
    monkeypatch.setattr(gamezip, "ZIP64_AT", 1)
    monkeypatch.setattr(gamezip, "MAX_ENTRIES", 1)
    status, headers, body = get(base, f"/games/xboxseries/{GAME}")
    assert status == 200 and headers["Content-Length"] == str(len(body))
    assert struct.pack("<I", 0x06064B50) in body and struct.pack("<I", 0x07064B50) in body
    assert unzip(body) == {f"{GAME}/{n}": d for n, d in FILES.items()}


def test_a_member_past_4_gib_is_zip64_with_its_real_size_and_offset(tmp_path):
    # The real thresholds, on a sparse file: a 5 GiB member and one after it at an offset past 4 GiB.
    big = gamezip.Member("g/levels.rpf", 5 << 30, 1700000000)
    small = gamezip.Member("g/after.bin", 5, 1700000000)
    members = [big, small]
    offsets, total = gamezip.layout(members)
    assert offsets[1] > 0xFFFFFFFF
    path = tmp_path / "sparse.zip"
    with path.open("wb") as out:
        out.write(gamezip.local_header(big))
        out.seek(big.size, 1)
        out.write(gamezip.descriptor(big, 0))
        out.write(gamezip.local_header(small) + b"after" + gamezip.descriptor(small, zlib.crc32(b"after")))
        cd_offset = out.tell()
        central = gamezip.central_header(big, 0, offsets[0]) + gamezip.central_header(
            small, zlib.crc32(b"after"), offsets[1]
        )
        out.write(central + gamezip.end_records(2, cd_offset, len(central)))
        assert out.tell() == total
    with zipfile.ZipFile(path) as archive:
        first, second = archive.infolist()
        assert (first.file_size, first.compress_size, first.header_offset) == (5 << 30, 5 << 30, 0)
        assert second.header_offset == offsets[1]
        assert archive.read(second) == b"after"


def test_the_length_is_known_before_any_byte_is_read():
    members = [gamezip.Member(f"g/{i}", 1000 * i, 0) for i in range(5)]
    _, total = gamezip.layout(members)
    body = b"".join(gamezip.stream(members, lambda i, at, n: b"x" * n))
    assert len(body) == total


def test_a_member_cut_short_while_streaming_raises_rather_than_send_less():
    members = [gamezip.Member("g/a", 10, 0)]
    with pytest.raises(OSError, match="early"):
        b"".join(gamezip.stream(members, lambda i, at, n: b"x" * min(n, 4) if at == 0 else b""))


def test_an_unknown_game_or_a_missing_member_is_a_404(base, library):
    status, _, _ = get(base, "/games/xboxseries/world.no_such_game")
    assert status == 404
    (library / "release" / "game" / "dlc" / "pack_000.rpf").unlink()
    status, _, body = get(base, f"/games/xboxseries/{GAME}")
    assert status == 404 and b"pack_000.rpf" in body


def test_the_archive_needs_the_same_credentials_as_a_file(base, tokens):
    path = f"/games/xboxseries/{GAME}"
    assert get(base, path, token=None)[0] == 401
    token = tokens.issue("frank-play-abc123", "frank", 3600)
    # The web UI sends a short-lived personal token in the link, or the session cookie.
    assert get(base, f"{path}?token={token}", token=None)[0] == 200
    assert get(base, path, token=None, headers={"Cookie": f"gotg_session={token}"})[0] == 200
    assert get(base, f"{path}?token={CLIENT}", token=None)[0] == 401


def test_a_game_of_more_files_than_the_fd_limit_still_zips(tmp_path):
    """Members open one at a time: 300 files through a process allowed 64 open at once."""
    root = tmp_path / "Torrents"
    files = {f"disc/{i:03d}.bin": f"member {i}".encode() * (i + 1) for i in range(300)}
    for name, data in files.items():
        (root / "release" / name).parent.mkdir(parents=True, exist_ok=True)
        (root / "release" / name).write_bytes(data)
    db = tmp_path / "state" / "catalog.db"
    CatalogStore(db=db, roots=[root]).upsert(
        "xboxseries",
        GAME,
        {
            "handler": "xbox_series_dump",
            "title": "Many Files",
            "files": [
                {"name": n, "path": str(root / "release" / n), "size_bytes": len(d), "mtime": 1700000000}
                for n, d in files.items()
            ],
        },
    )
    env = {"GOTG_CATALOG_DB": str(db), "GOTG_LIBRARY_ROOTS": str(root)}
    with world_subprocess(tmp_path, nofile=64, **env) as svc:
        status, _, body = svc.call("GET", f"/games/xboxseries/{GAME}")
    assert status == 200, body[:200]
    assert unzip(body) == {f"{GAME}/{n}": d for n, d in files.items()}


def test_a_member_replaced_after_it_was_sized_is_refused_not_served(tmp_path):
    path = tmp_path / "member.bin"
    path.write_bytes(b"sized")
    opener = lambda: os.open(path, os.O_RDONLY)  # noqa: E731
    st = os.stat(path)
    reader = MemberReader([opener], [(st.st_dev, st.st_ino, st.st_size)])
    assert reader.read(0, 0, 5) == b"sized"
    reader.close()
    replacement = tmp_path / "new.bin"
    replacement.write_bytes(b"other bytes")
    replacement.replace(path)
    with pytest.raises(OSError, match="changed"):
        reader.read(0, 0, 5)
    reader.close()
