"""Run the API contract's cases against any base URL; stdlib only, so it runs inside the service image too.

A case is a named list of steps; each step sends one request as a principal
and checks the answer: the status exactly, the JSON as a subset (the contract
is additive), header values, and shape matchers ("$int", "$hex64", ...) where a
value is not fixed. `capture` names a value for later steps as "$name".

    python -m contract.runner --url http://127.0.0.1:8080 --token alice=gotg_... [--read-only] [--web]
"""

from __future__ import annotations

import argparse
import base64
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterator
from pathlib import Path

CASES = Path(__file__).resolve().parent / "cases"

MATCHERS: dict[str, Callable[[object], bool]] = {
    "$any": lambda v: True,
    "$int": lambda v: isinstance(v, int) and not isinstance(v, bool),
    "$bool": lambda v: isinstance(v, bool),
    "$str": lambda v: isinstance(v, str),
    "$nonempty": lambda v: isinstance(v, str | list | dict) and len(v) > 0,
    "$list": lambda v: isinstance(v, list),
    "$dict": lambda v: isinstance(v, dict),
    "$null": lambda v: v is None,
    "$hex16": lambda v: isinstance(v, str) and re.fullmatch(r"[0-9a-f]{16}", v) is not None,
    "$hex40": lambda v: isinstance(v, str) and re.fullmatch(r"[0-9a-f]{40}", v) is not None,
    "$hex64": lambda v: isinstance(v, str) and re.fullmatch(r"[0-9a-f]{64}", v) is not None,
    "$iso8601": lambda v: isinstance(v, str) and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", v) is not None,
    "$token": lambda v: isinstance(v, str) and re.fullmatch(r"gotg_[A-Za-z0-9_-]{40,50}", v) is not None,
    "$code": lambda v: isinstance(v, str) and v.startswith("gotgi_"),
}

# Principal -> request headers. Each target authenticates its own way: bearers on the service, a cookie on the mock.
Auth = Callable[[str | None], dict[str, str]]


class Mismatch(AssertionError):
    pass


def load(paths: list[Path] | None = None) -> list[dict]:
    """Every case, each with its `area` (the file it came from)."""
    out = []
    for path in sorted(paths or CASES.glob("*.json")):
        for case in json.loads(path.read_text()):
            out.append({**case, "area": path.stem})
    return out


def substitute(value: object, bound: dict[str, object]) -> object:
    """`$name` (whole string) or `{name}` (inside one) replaced by what was captured."""
    if isinstance(value, str):
        if value.startswith("$") and value[1:] in bound:
            return bound[value[1:]]
        return re.sub(r"\{(\w+)\}", lambda m: str(bound[m[1]]) if m[1] in bound else m[0], value)
    if isinstance(value, list):
        return [substitute(v, bound) for v in value]
    if isinstance(value, dict):
        return {k: substitute(v, bound) for k, v in value.items()}
    return value


def match(expected: object, actual: object, where: str = "$") -> None:
    """`expected` is a subset of `actual`: objects by key, lists element by element at equal length."""
    if isinstance(expected, str) and expected in MATCHERS:
        if not MATCHERS[expected](actual):
            raise Mismatch(f"{where}: {actual!r} is not {expected}")
        return
    if isinstance(expected, dict):
        if not isinstance(actual, dict):
            raise Mismatch(f"{where}: expected an object, got {actual!r}")
        if "$len" in expected:
            if not isinstance(actual, list | dict) or len(actual) != expected["$len"]:
                raise Mismatch(f"{where}: length {len(actual)} != {expected['$len']}")
            return
        for key, value in expected.items():
            if key not in actual:
                raise Mismatch(f"{where}: no {key!r} in {sorted(actual)}")
            match(value, actual[key], f"{where}.{key}")
        return
    if isinstance(expected, list):
        if not isinstance(actual, list) or len(actual) != len(expected):
            raise Mismatch(f"{where}: expected {len(expected)} items, got {actual!r}")
        for i, (e, a) in enumerate(zip(expected, actual, strict=True)):
            match(e, a, f"{where}[{i}]")
        return
    if expected != actual:
        raise Mismatch(f"{where}: {actual!r} != {expected!r}")


def pick(obj: object, path: str) -> object:
    for part in path.split("."):
        obj = obj[int(part)] if isinstance(obj, list) else obj[part]
    return obj


def send(base: str, method: str, path: str, headers: dict[str, str], body: bytes | None, timeout: float = 15):
    request = urllib.request.Request(f"{base}{path}", data=body, method=method, headers=headers)
    opener = urllib.request.build_opener(_NoRedirect)
    try:
        with opener.open(request, timeout=timeout) as response:
            return response.status, dict(response.headers), response.read()
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers or {}), error.read()


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def steps(case: dict, base: str, auth: Auth) -> Iterator[tuple[dict, int, dict, object]]:
    """Run a case, yielding `(step, status, headers, json-or-bytes)` after each step's checks passed."""
    bound: dict[str, object] = {}
    for number, step in enumerate(case["steps"], 1):
        step = substitute(step, bound)
        asked = step["request"]
        headers = {**auth(step.get("as")), **asked.get("headers", {})}
        body = None
        if "json" in asked:
            body = json.dumps(asked["json"]).encode()
            headers.setdefault("Content-Type", "application/json")
        elif "body_b64" in asked:
            body = base64.b64decode(asked["body_b64"])
        elif "body" in asked:
            body = asked["body"].encode()
        path = asked["path"]
        if "query" in asked:
            path += "?" + urllib.parse.urlencode(asked["query"])
        status, got_headers, raw = send(base, asked["method"], path, headers, body)
        expect = step.get("expect", {})
        label = f"{case['area']}: {case['name']}: step {number} {asked['method']} {path}"
        try:
            parsed = (
                json.loads(raw) if raw and got_headers.get("Content-Type", "").startswith("application/json") else raw
            )
        except ValueError:
            parsed = raw
        try:
            if "status" in expect and status != expect["status"]:
                raise Mismatch(f"status {status} != {expect['status']}: {raw[:300]!r}")
            for name, want in expect.get("headers", {}).items():
                value = {k.lower(): v for k, v in got_headers.items()}.get(name.lower())
                match(want, value, f"header {name}")
            if "json" in expect:
                match(expect["json"], parsed)
            if "body_b64" in expect and raw != base64.b64decode(expect["body_b64"]):
                raise Mismatch(f"body {raw[:80]!r} is not the expected bytes")
            for name, where in expect.get("capture", {}).items():
                bound[name] = pick(parsed, where)
        except (Mismatch, KeyError, IndexError, TypeError) as error:
            raise Mismatch(f"{label}: {error}") from None
        yield step, status, got_headers, parsed


def run_case(case: dict, base: str, auth: Auth) -> None:
    for _ in steps(case, base, auth):
        pass


def bearer_auth(tokens: dict[str, str]) -> Auth:
    def auth(principal: str | None) -> dict[str, str]:
        return {"Authorization": f"Bearer {tokens[principal]}"} if principal else {}

    return auth


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--url", required=True)
    parser.add_argument("--token", action="append", default=[], help="principal=bearer, once per principal")
    parser.add_argument("--read-only", action="store_true", help="only cases marked mutates: false")
    parser.add_argument("--web", action="store_true", help="only cases the web app depends on")
    args = parser.parse_args(argv)
    tokens = dict(t.split("=", 1) for t in args.token)
    failed = 0
    for case in load():
        if (args.read_only and case.get("mutates", True)) or (args.web and not case.get("web")):
            continue
        if any(p not in tokens for p in case_principals(case)):
            print(f"skip {case['area']}: {case['name']} (needs {sorted(case_principals(case))})")
            continue
        try:
            run_case(case, args.url.rstrip("/"), bearer_auth(tokens))
            print(f"ok   {case['area']}: {case['name']}")
        except Mismatch as error:
            failed += 1
            print(f"FAIL {error}", file=sys.stderr)
    return 1 if failed else 0


def case_principals(case: dict) -> set[str]:
    return {s["as"] for s in case["steps"] if s.get("as")}


if __name__ == "__main__":
    sys.exit(main())
