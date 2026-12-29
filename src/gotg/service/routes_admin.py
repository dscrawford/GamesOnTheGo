"""Claiming, whoami and `/admin`: everything about per-person tokens.

The handler's credential half, in its own file because it is the one part of
the service that is reachable before authentication (`_claim`, whose code *is*
the credential), the one that decides who somebody is (`_auth`), and the one
only the admin token opens (`_admin`). Kept apart from the proxy and the
stores so that "what can an unauthenticated or admin caller do" is one file to
read. `parse_invite` is the body's validation as a pure function.
"""

from __future__ import annotations

import hmac
import json
import sqlite3
import sys
import urllib.parse

from ..tokens import Absent, Claimed, Taken, default_user, is_web_session, sign_in_entry
from . import admin_page
from .oauth import Identity, allowed, user_slug

# The one body read before anybody is authenticated: {"code": …, "machine"?: …}
# around a 49-character code.
CLAIM_MAX_BODY = 256

MAX_INVITE_DAYS = 3650


def parse_invite(body: bytes | None) -> tuple[str, str | None, float]:
    """`(name, user, ttl_days)` from a mint request, or a ValueError whose
    message is the 400."""
    try:
        asked = json.loads(body or b"{}")
        name = asked.get("name", "")
        user = asked.get("user") or None
        ttl_days = float(asked.get("ttl_days", 7))
    except (ValueError, AttributeError, TypeError, OverflowError):
        # OverflowError: a JSON integer past float's range, which json parses
        # happily and float() refuses.
        raise ValueError('the body is {"name": ..., "user"?: ..., "ttl_days"?: ...}') from None
    # False for NaN, refuses Infinity: json accepts both, and either
    # overflows int() further down as an uncaught OverflowError.
    if not 0 < ttl_days <= MAX_INVITE_DAYS:
        raise ValueError("ttl_days must be between 0 and 3650")
    return name, user, ttl_days


class AdminRoutes:
    def _claim_body(self) -> tuple[str, str | None] | None:
        """`(code, machine)` from a pre-auth body, or None once the 400 is sent.
        The code arrives as a body so that no log holds it; read before
        authentication, so it carries its own cap rather than the post-auth ones."""
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            self._problem(400, "malformed Content-Length")
            return
        if not 0 < length <= CLAIM_MAX_BODY:
            self._problem(400, 'a claim is {"code": "gotgi_…"}')
            return None
        try:
            asked = json.loads(self.rfile.read(length))
            code, machine = asked.get("code", ""), asked.get("machine")
        except (ValueError, AttributeError):
            code, machine = "", None
        if not isinstance(code, str) or not code or not isinstance(machine, (str, type(None))):
            self._problem(400, 'a claim is {"code": "gotgi_…", "machine"?: "deck"}')
            return None
        return code, machine

    def _claim_from_body(self) -> None:
        asked = self._claim_body()
        if asked is not None:
            self._claim(*asked)

    def _claim_peek(self) -> None:
        """`POST /claim/peek {code}`: whose invite it is, for the install page.
        Spends nothing; 404 and 410 as a claim says them."""
        asked = self._claim_body()
        if asked is None:
            return
        if self.token_store is None:
            self._problem(503, "this deployment holds no token store")
            return
        outcome = self.token_store.peek(asked[0])
        if outcome is Absent:
            self._problem(404, "no such claim code")
        elif outcome is Claimed:
            self._problem(410, "this claim code was already used or has expired")
        else:
            self._json(200, outcome)

    def _claim(self, code: str, machine: str | None = None) -> None:
        """One POST, one token. 410 for a code that existed (reuse means the
        real holder should hear about it — logged), 404 for one that never
        did; the split leaks only to whoever already holds the code."""
        if self.token_store is None:
            self._problem(503, "this deployment holds no token store")
            return
        try:
            outcome = self.token_store.claim(code, machine)
        except ValueError as error:
            self._problem(400, str(error))
            return
        if outcome is Taken:
            self._problem(409, "that machine name belongs to someone else; pick another")
            return
        if outcome is Absent:
            self._problem(404, "no such claim code")
            return
        if outcome is Claimed:
            print(f"claim code reused or expired: …{code[-4:]}", file=sys.stderr)
            self._problem(410, "this claim code was already used or has expired")
            return
        name, token = outcome
        self._json(200, {"name": name, "token": token})

    def _auth(self, rest: str, principal: str) -> None:
        if rest.split("?")[0] != "whoami":
            self._problem(404, "nothing lives at /auth but whoami")
            return
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "whoami is a GET")
            return
        reply: dict = {"name": principal}
        user = self.config.legacy_user if principal == "legacy" else None
        if self.token_store is not None:
            user = self.token_store.user_for(principal) or user
            if user and principal != "legacy":
                reply["user"] = user
        reply["admin"] = self._is_admin(principal)
        # So the picker and the web UI can hide what this user cannot use.
        reply["stream"] = bool(user) and self.token_store is not None and self.token_store.has_grant(user, "stream")
        self._json(200, reply)

    def _session_admin(self, principal: str) -> bool:
        """A signed-in browser session whose user is on the admin allowlist.
        Cookie only, and only the sign-in token: a bearer that is not the admin
        token is never admin, nor is a play, CLI or stream token sent as a cookie."""
        if self._bearer() or not self.config.admin_users or self.token_store is None:
            return False
        user = self.token_store.user_for(principal)
        return bool(user) and is_web_session(principal, user) and user.lower() in self.config.admin_users

    def _admin_bearer(self) -> bool:
        # The bearer, not the name — what _is_index does, and for the same
        # reason. A principal is "admin" either because the token matched here
        # or because {auth_url}/auth/whoami said so, and that reply is parsed
        # unvalidated. Nothing can currently make a peer say "admin", but the
        # gate on the credential store should not rest on that staying true.
        return bool(self.config.admin_token) and hmac.compare_digest(self._bearer(), self.config.admin_token.encode())

    def _is_admin(self, principal: str) -> bool:
        return self._admin_bearer() or self._session_admin(principal)

    def _needs_admin(self, principal: str) -> bool:
        if not self.config.admin_token and not self.config.admin_users:
            self._problem(503, "no admin token is configured; administration is off")
            return True
        if self._admin_bearer():
            return False
        if self._session_admin(principal):
            # A cookie rides along on cross-site requests, so a write must come from our own page:
            # a missing Origin is refused here, unlike the general check.
            if self.command not in ("GET", "HEAD") and self.headers.get("Origin") != self._origin():
                self._problem(403, "an admin write from a session must carry this site's Origin")
                return True
            return False
        self._problem(403, "administration needs the admin token or an admin session")
        return True

    def _admin_scan(self, query: str) -> None:
        """`GET /admin/scan` — what the library gained, and what has gone from it.

        The missing half stats every member file, which is most of why this
        sits behind the admin token: it is not a thing a client may ask for.
        The added half is only as current as the indexer's last pass, since
        nothing else turns a payload into a titled entry.
        """
        if self.catalog is None:
            self._problem(503, "this service holds no catalog")
            return
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "a scan is a GET")
            return
        since = urllib.parse.parse_qs(query).get("since", [""])[0] or None
        # One sweep at a time. It is thousands of blocking stats against a
        # network mount, and a person who thinks it has hung will retry —
        # which buys nothing and parks a second thread that a hung mount will
        # not give back. The same discipline as the streaming semaphore.
        if not self.scans.acquire(blocking=False):
            self._problem(503, "a scan is already running; try again in a moment")
            return
        try:
            report = self.catalog.scan(since=since)
        except ValueError as error:
            self._problem(400, str(error))
            return
        # As in _catalog: the message itself never reaches the client, because
        # a storage error string typically embeds server paths.
        except sqlite3.Error as error:
            print(f"catalog scan storage error: {error}", file=sys.stderr)
            self._problem(500, "catalog storage error")
            return
        except OSError as error:
            print(f"catalog scan error: {error}", file=sys.stderr)
            self._problem(500, "catalog storage error")
            return
        finally:
            self.scans.release()
        self._json(200, report)

    def _admin(self, rest: str, body: bytes | None, principal: str) -> None:
        if self._needs_admin(principal):
            return
        # partition, not urlsplit: on a doubled slash urlsplit reads the next
        # segment as a netloc and drops it, so /admin//anything/tokens would
        # reach the token routes that /admin/<one segment>/tokens must not.
        # It also strips a #fragment, and raises on an unbalanced [ .
        path, _, query = rest.partition("?")
        segments = path.strip("/").split("/")

        # The library half of /admin, and the only part that needs no token
        # store: a deployment can hold a catalog without holding one.
        if segments == ["scan"]:
            self._admin_scan(query)
            return
        if segments == ["hosts"]:
            self._admin_hosts()
            return
        if segments == ["machines"]:
            self._admin_machines()
            return

        if self.token_store is None:
            self._problem(503, "this deployment holds no token store")
            return

        if segments == ["info"]:
            self._json(200, {"public_url": self.config.public_url})
        elif segments == ["invites"] and self.command in ("GET", "HEAD"):
            self._json(200, {"invites": self.token_store.invites()})
        elif segments == ["invites"]:
            self._admin_mint(body)
        elif len(segments) == 2 and segments[0] == "invites":
            self._admin_cancel_invite(segments[1])
        elif segments == ["tokens"]:
            self._admin_tokens()
        elif len(segments) == 2 and segments[0] == "tokens":
            self._admin_revoke(segments[1])
        elif segments == ["sign-ins"]:
            self._admin_sign_ins()
        elif len(segments) == 2 and segments[0] == "sign-ins":
            self._admin_sign_in(urllib.parse.unquote(segments[1]), principal)
        elif segments == ["grants"]:
            self._admin_grants()
        elif len(segments) == 3 and segments[0] == "grants":
            self._admin_grant(segments[1], segments[2])
        else:
            self._problem(
                404, ("nothing lives at /admin but info, invites, tokens, grants, sign-ins, hosts, machines and scan")
            )

    def _admin_sign_ins(self) -> None:
        """`GET /admin/sign-ins`: who may sign in. `fixed` entries come from
        GOTG_OIDC_ALLOWLIST and cannot be removed here, so no admin can lock everyone out."""
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "the sign-in list is a GET")
            return
        fixed = [{"entry": e.strip().lower(), "fixed": True} for e in self.config.oidc_allowlist if e.strip()]
        added = [{**e, "fixed": False} for e in self.token_store.sign_ins()]
        self._json(200, {"enabled": self.config.oidc_enabled, "sign_ins": fixed + added})

    def _admin_sign_in(self, raw: str, principal: str) -> None:
        """`PUT /admin/sign-ins/<entry>` lets a login, email or @domain sign in;
        DELETE takes it away and ends that login's sign-in sessions."""
        if self.command not in ("PUT", "DELETE"):
            self._problem(405, "a sign-in is added with PUT and removed with DELETE")
            return
        try:
            entry = sign_in_entry(raw)
        except ValueError as error:
            self._problem(400, str(error))
            return
        if entry in {e.strip().lower() for e in self.config.oidc_allowlist}:
            self._problem(409, f"{entry} is set by GOTG_OIDC_ALLOWLIST; change it there")
            return
        if self.command == "PUT":
            by = self.token_store.user_for(principal) or principal
            changed = self.token_store.allow_sign_in(entry, by)
            self._json(200, {"entry": entry, "allowed": True, "changed": changed, "revoked": []})
            return
        changed = self.token_store.remove_sign_in(entry)
        revoked: list[str] = []
        # Only a login maps to a token-store user; an email or @domain's sessions
        # are revoked by hand from the token list.
        if changed and "@" not in entry:
            person = Identity(login=entry, email="", subject="")
            remaining = self.config.oidc_allowlist + tuple(e["entry"] for e in self.token_store.sign_ins())
            if not allowed(person, remaining):
                revoked = self.token_store.revoke_sign_ins(user_slug(person))
        self._json(200, {"entry": entry, "allowed": False, "changed": changed, "revoked": revoked})

    def _admin_grants(self) -> None:
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "the grant list is a GET")
            return
        self._json(200, {"grants": self.token_store.grants()})

    def _admin_grant(self, grant: str, user: str) -> None:
        """`PUT /admin/grants/<grant>/<user>` allows it; DELETE withdraws it."""
        if self.command not in ("PUT", "DELETE"):
            self._problem(405, "a grant is given with PUT and withdrawn with DELETE")
            return
        change = self.token_store.grant if self.command == "PUT" else self.token_store.revoke_grant
        try:
            changed = change(user, grant)
        except ValueError as error:
            self._problem(400, str(error))
            return
        self._json(200, {"user": user, "grant": grant, "held": self.command == "PUT", "changed": changed})

    def _admin_hosts(self) -> None:
        if self.hosts is None:
            self._problem(503, "this service holds no stream hosts store")
            return
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "the host list is a GET")
            return
        self._json(200, {"hosts": self.hosts.all()})

    def _admin_machines(self) -> None:
        if self.machines is None:
            self._problem(503, "this service holds no machines store")
            return
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "the machine list is a GET")
            return
        self._json(200, {"machines": self.machines.all()})

    def _admin_mint(self, body: bytes | None) -> None:
        if self.command != "POST":
            self._problem(405, "minting an invite is a POST")
            return
        try:
            name, user, ttl_days = parse_invite(body)
        except ValueError as error:
            self._problem(400, str(error))
            return
        try:
            code = self.token_store.mint_invite(name, ttl=ttl_days * 86400, user=user)
        except (ValueError, TypeError, OverflowError) as error:
            self._problem(400, str(error))
            return
        self._json(200, {"name": name, "user": user or default_user(name), "code": code})

    def _admin_cancel_invite(self, invite_id: str) -> None:
        if self.command != "DELETE":
            self._problem(405, "cancelling an invite is a DELETE")
            return
        if invite_id.isdecimal() and self.token_store.cancel_invite(int(invite_id)):
            self._json(200, {"cancelled": int(invite_id)})
        else:
            self._problem(404, f"no open invite {invite_id!r}")

    def _admin_tokens(self) -> None:
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "the token list is a GET")
            return
        self._json(200, {"tokens": self.token_store.tokens()})

    def _admin_revoke(self, name: str) -> None:
        if self.command != "DELETE":
            self._problem(405, "revoking is a DELETE")
            return
        if self.token_store.revoke(name):
            self._json(200, {"revoked": name})
        else:
            self._problem(404, f"nothing live to revoke for {name!r}")

    def _send_page(self, body: bytes, content_type: str) -> None:
        """The admin and install pages, as strict as a page can be: their own
        script and style only, nothing framed, nothing cached, no referrer --
        one is typed an admin token into, the other holds a claim code."""
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Security-Policy", admin_page.POLICY)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
