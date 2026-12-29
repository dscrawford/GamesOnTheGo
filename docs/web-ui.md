# Web UI

A build-less SPA (plain HTML, CSS and ES modules) in `src/gotg/service/static`,
served by the service at `/ui/` before authentication. It ports the picker's
browse (platform, region, search), game detail with art, saves and the admin
screen. All network access is `static/js/api.js`, whose header states the
contract it assumes (cookie session, `/auth/login`, `/auth/whoami`, and the
existing `/catalog`, `/art`, `/saves`, `/admin` routes).

A game's page asks `/play/plan/<platform>/<id>` how the game plays:
- a browser system gets "Play in browser", which opens `/play/` signed in with
  the same cookie (`docs/browser-play.md`);
- anything else shows its `nix run gotg#…` command;
- a service without the player (404) shows neither.

The Stream tab lists `GET /stream/hosts` (`docs/streaming-plan.md`, the
registry's wire format): the signed-in user's own hosts, then the shared cluster
ones, each with a `moonlight://` link and "Play in browser" to
`/stream/play/<name>`. The server decides who sees what; the page only splits on
`shared` and hides a record past its `expires_at`.

A controller drives the site when the browser has one (`js/gamepad.js`, with
the pure `padnav.js` and `spatial.js`): the D-pad or left stick moves the focus
to the nearest control that way, A presses it, B closes the stream chooser or
goes back, LB/RB change tab and LT/RT turn the library's page. The press that
makes the browser reveal a pad does nothing. `/stream/play/<host>` uses the same
module until a stream starts: B goes back to the game's page, and a pad still
holding the button that pressed Play reads as idle to the host until it lets go
(`heldBack`). A stream started from a pad may be refused sound, since a pad press
is not a user gesture; it then plays muted, with a "Sound on" button.

While a stream runs the bar is out of the keyboard's reach (`stream/bar.js`):
Android also turns a pad's D-pad and A into keys, which would walk and press
Stop mid-game. Every key but Escape and F11 is swallowed. The bar goes away
three seconds after the last touch, and a tap or a mouse move brings it back.
Fullscreen toggles. On a touch screen a tap on Play enters it too; a pad's
press cannot.

Develop without the real service:

```bash
PYTHONPATH=src python tests/web/mock_server.py 8099   # sign in at /auth/login?as=admin
PYTHONPATH=src python -m pytest tests/web -q
PLAYWRIGHT_BROWSERS_PATH=... PYTHONPATH=src:tests/web python tests/web/e2e_render.py   # needs playwright
```

## Serving

`/ui/` serves the files packaged with the service, or, when `GOTG_WEB_DIR` is
set (the web image sets it), that directory instead: same layout as
`src/gotg/service/static`, nothing mixed in from the packaged copy, and a
directory that does not exist is refused at start. The `gotg-web` Nix package is
the packaged static directory. Bare `/ui` redirects (302) to `/ui/`, keeping the
query, because the page's relative URLs resolve against `/ui/`.

The saves view lists environments from `GET /saves` (`docs/web-api.md`) and
looks a game up by its candidate names (`env-<platform>[-<id>]`) only to offer a
first upload where none exists. Identity is `GET /auth/whoami`, whose `admin`
decides whether the Admin tab shows. The Install tab shows to a signed-in user
and makes a device install link (`POST /auth/install`, `docs/web-auth.md`).
