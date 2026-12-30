# Web sign-in (OAuth / OIDC)

Browsers and CLIs sign in through an identity provider; the service turns that
into an ordinary per-user `gotg_` token (`src/gotg/tokens.py`). Nothing new is
stored: `gotg admin tokens` lists these, `gotg admin revoke <name>` ends them,
and saves land under the same user as the person's invited devices.

Code: `service/oauth.py` (provider conversation, PKCE, allowlist),
`service/routes_oauth.py` (routes), `_principal()` in `service/app.py`.
Authorization code + PKCE (S256) + `state` (bound to the browser by a cookie).
Identity comes from the provider's **userinfo** endpoint; no JWT is verified.

## Configuration (environment)

One set of names, shared with the deployment (`docs/web-app.md` has the full
table and the Kubernetes wiring). Sign-in is on when any `GOTG_OIDC_*` is set;
`validate` then demands the rest. The earlier `GOTG_OAUTH_*` spellings are still
accepted as aliases; the `GOTG_OIDC_*` name wins when both are set.

| Variable (alias) | Meaning |
| --- | --- |
| `GOTG_OIDC_PROVIDER` (`GOTG_OAUTH_PROVIDER`) | `github` or `oidc`. Via the alias, a client id alone implies `github`. |
| `GOTG_OIDC_CLIENT_ID` (`GOTG_OAUTH_CLIENT_ID`) | The OAuth client id. |
| `GOTG_OIDC_CLIENT_SECRET[_FILE]` (`GOTG_OAUTH_CLIENT_SECRET`) | The `_FILE` form wins. |
| `GOTG_OIDC_ISSUER_URL` (`GOTG_OAUTH_ISSUER`) | oidc: endpoints found at `<issuer>/.well-known/openid-configuration`. |
| `GOTG_OIDC_AUTHORIZE_URL`, `_TOKEN_URL`, `_USERINFO_URL` (`GOTG_OAUTH_*`) | Explicit endpoints (override discovery / GitHub defaults); all three replace the issuer. |
| `GOTG_OIDC_SCOPES` (`GOTG_OAUTH_SCOPES`) | Default `read:user user:email` (github), `openid profile email` (oidc). |
| `GOTG_OIDC_ALLOWLIST` (`GOTG_OAUTH_ALLOW`) | Comma/newline list: usernames, verified emails, or `@domain`, case-insensitive. **Empty is refused.** |
| `GOTG_OIDC_REDIRECT_URL` (`GOTG_OAUTH_REDIRECT_URI`) | Register this at the provider. Through the aliases it defaults to `$GOTG_WEB_URL/auth/callback` (else `$GOTG_PUBLIC_URL`). |
| `GOTG_SESSION_TTL` (`GOTG_OAUTH_SESSION_DAYS`, days) | Session / device token lifetime in seconds, default 604800. |
| `GOTG_COOKIE_NAME`, `GOTG_COOKIE_SECURE`, `GOTG_COOKIE_SAMESITE` | The session cookie's name and flags (defaults `gotg_session`, Secure, Lax). The short-lived state cookie is always Lax. |
| `GOTG_SESSION_SECRET[_FILE]` | Required by the deployment's validation (>= 32 chars, distinct from every token). The cookie holds a `gotg_` token, which the token store checks, so nothing is signed with it yet. |
| `GOTG_PUBLIC_URL` | Origin the CSRF check compares `Origin` against, unless `GOTG_WEB_URL` is set. |
| `GOTG_WEB_URL` | Where browsers reach the UI, when that is not `GOTG_PUBLIC_URL`: e.g. `https://example.net/games` behind a proxy that strips `/games`. Its origin replaces `GOTG_PUBLIC_URL` in the CSRF check; its path scopes both cookies and prefixes every redirect (device pages, the login hop, the default `next` of `<prefix>/ui/`). `GOTG_PUBLIC_URL` keeps naming the API for claim links. |

Only a *verified* email counts (GitHub: primary and verified; oidc:
`email_verified: true`). The OIDC username is `preferred_username`.
Providers are called with urllib only, redirects not followed.

## Endpoints (public listener)

- `GET /auth/login[?next=/path]` -> 302 to the provider; sets `gotg_oauth_state`.
  `next` must be a same-site path, else `/` (`<prefix>/ui/` under `GOTG_WEB_URL`).
- `GET /auth/callback` -> on success 302 to `next`, setting `gotg_session`
  (`HttpOnly; Path=/` or `Path=<prefix>`, plus `Secure` and `SameSite` per config; Max-Age = session TTL).
  Errors are `{"error": ...}`: 400 bad/expired state, 403 refused or not on the
  allowlist, 502 provider failure.
- `POST /auth/logout` -> `{"ok": true}`, revokes the session token, clears the cookie.
- `GET /auth/whoami` (cookie or bearer) -> `{"name": "alice-web-1a2b3c", "user": "alice", "admin": false}`.
- `POST /auth/bearer` (cookie session only, `Origin` must be this site) ->
  `{"token": "gotg_…", "name": "alice-play-1a2b3c", "expires_in": 21600}`.
  The token is for byte hosts on another origin, which never see the cookie.
  The browser player asks for one and keeps it in memory. It is an ordinary
  personal token: listed under `/admin`, revocable, and expiring after 6 h.
  A request that already carries a bearer gets 400.
- `POST /auth/download` (cookie session only, `Origin` must be this site), body
  `{"platform", "id", "shell": "sh" | "ps1", "variant"?}` -> the game's download script as an
  attachment (`gotg-download-<id>.<shell>`, `Cache-Control: no-store`, the token's
  name in `X-Gotg-Token-Name`). The script fetches every file with `curl -C -`,
  across every byte host, checks each sha256, and resumes when it is run again.
  It asks `GET /catalog/<platform>/<id>` for today's `files_urls` first, because a
  byte host's port moves. With a `variant` whose Windows runtime ships (Darner),
  it also fetches those files into the game's folder through
  `/games/<platform>/<id>/<file>?runtime=<variant>` (`gotg-download-<id>.<variant>.<shell>`;
  404 for a variant with no runtime, 409 for an unhashed or clashing one). Its token, `<user>-dl-<hex>`, lasts 7 days and is
  **scoped** to that game: GET/HEAD under `/games/<platform>/<id>`, that game's
  catalog row and `/auth/whoami` (which reports `scope`, so a byte host asking
  `GOTG_AUTH_URL` keeps it), and 401 anywhere else, as a header, `?token=` or a
  cookie. 404 for a game with no files, 409 when a file has no sha256, 503 with no
  byte host up. The game page offers it for a game of several files or over 4 GiB,
  whose zip cannot resume.
  A request that already carries a bearer gets 400.
  `admin` is true only for a cookie session whose user is in `GOTG_ADMIN_USERS`.
- Cookie-authenticated writes whose `Origin` is not the web origin (`GOTG_WEB_URL`'s, else `GOTG_PUBLIC_URL`) get 403.

### Device flow (CLI / Deck)

1. `POST /auth/device` -> `{"device_code", "user_code": "BCDF-GHJK", "verification_uri", "verification_uri_complete", "expires_in": 600, "interval": 5}`
2. The person opens `verification_uri_complete` in a browser, signs in if needed, presses Allow
   (`POST /auth/device/approve`, session cookie, `user_code` as form or JSON).
3. The device polls `POST /auth/device/token` with `{"device_code": ...}`:
   200 `{"name": "alice-cli-1a2b3c", "user": "alice", "token": "gotg_..."}` once (single use), or
   400 `{"error": "authorization_pending" | "slow_down" | "expired_token"}`.

Tokens are named `<user>-web-<hex>` / `<user>-cli-<hex>`, one per login, so
signing in elsewhere never logs anyone out. The user is the login lowercased
(sanitized, with a hash suffix when it had to change).

## Admin by session

`GOTG_ADMIN_USERS` (comma list of token-store users, i.e. the slugs `whoami`
shows as `user`) lets a **signed-in cookie session** of one of those users call
`/admin/*`, beside the admin bearer token. Needs sign-in on, else the service
refuses to start. Only the cookie counts: any bearer other than the admin token,
including the same person's CLI token, is not admin. A write (`POST`/`DELETE`)
from a session must carry an `Origin` equal to the web origin (a missing
Origin is refused), on top of `SameSite`. Revoking the session token ends it.

On a split deployment the `public` listener answers `/admin/*` to such a session
too (a request with a session cookie and no bearer), and `GET /admin` there
redirects to the web UI's Admin tab (`<web>/ui/#/admin`, so `dcraw.net/games/admin`).
The admin token is never taken on the public listener: it stays on the `admin`
one, the tailnet's, where `/auth` is still 404. Setting `GOTG_ADMIN_USERS` is
the decision to expose `/admin` to those sign-ins on the internet.

## Installing on a device

- `POST /auth/install` (cookie session only, `Origin` must be this site) ->
  `{"user": "alice", "code": "gotgi_…", "install_url": "https://<public>/install#gotgi_…", "expires_in": 86400}`.
  The invite an admin would mint, for the caller alone: single use, a day, and
  the machine named at claim, so it signs in as `alice-<machine>`. At most 3
  open at once (429). The link names `GOTG_PUBLIC_URL`, the API host the
  installed client talks to. The web UI's Install tab, shown only to a
  signed-in user, makes one and opens or copies it.
