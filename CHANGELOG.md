# Changelog

## Unreleased

- Android app: the terminal's size is sent again once the connection is
  made (a first layout during a slow connect was lost, so tmux drew for
  80x24); the store screenshots can be retaken with
  `just android-screenshots`.

## 0.4.0

- Sessions: ttyd now runs `webterm-session`, which starts the shell as
  before or, with `?arg=attach&arg=NAME` in the URL, a named tmux session
  that outlives the connection. `arg=list`, `arg=kill&arg=NAME` and
  `arg=info` answer with one `WEBTERM-API:` JSON line, for clients.
  `WEBTERM_SESSIONS=false` restores the old behaviour.
- Android app in `webterm-android/` (Flutter): sessions that survive a
  locked phone, the same login as the web page, key bar, tabs, pinch
  zoom, colour schemes, copy and paste, snippets.
- e2e: `--arg` opens the session with URL arguments, `--api` sends a
  session request. The completion marker is typed in two halves and found
  anywhere in the output, so the check also works inside tmux.

## 0.3.1

- Entrypoint: a directory at `WEBTERM_DOTFILES_DIR` that is not a git
  checkout is no longer removed before cloning. With a persistent home
  that could delete files; now the clone fails and the start stops.
- Key bar: Home and End follow application cursor mode; Ctrl and Alt
  apply to PgUp, PgDn, Home and End; a held arrow keeps its modifier
  while it repeats; sliding a finger off a key no longer presses it.
- e2e: the websocket reader keeps its place when a read times out in the
  middle of a frame (it used to lose the frame header and misread the
  rest of the session).
- e2e: the DevTools client is its own module (`e2e/devtools.py`), starts
  Chrome on a free port and removes its profile, so two runs can overlap.
- Tests: the entrypoint is unit-tested with a stub ttyd
  (`tests/entrypoint_test.py`); the browser check covers modifier keys,
  hold-to-repeat and the visible-area height.
- Helm chart: no empty `annotations:` on the Ingress.
- README screenshot: `just screenshot` draws a browser window (tab,
  toolbar, address bar) around the terminal. The address bar shows a
  placeholder name.

## 0.3.0

- Phones and tablets: ttyd's page gets a viewport (it was laid out 980px
  wide, with unreadable text), follows the on-screen keyboard so the
  prompt stays visible, and uses the whole screen of a notched phone.
- Touch key bar: Esc, Tab, one-shot Ctrl and Alt (they also apply to the
  next key typed on the on-screen keyboard), arrows with hold-to-repeat,
  paste, PgUp/PgDn, Home/End and common shell characters.
- Touch gestures: swipe scrolls full-screen programs (tmux, less, vim);
  pinch changes the font size, remembered per browser.
- The terminal refits whenever its box changes, not only on a window
  resize, and the page background matches the terminal (no white flash).
- `webterm-build-index` builds the served page from the pinned ttyd's own
  page plus `image/client/`; `WEBTERM_INDEX=` (empty) serves ttyd's page
  unchanged.
- Helm chart: `traefik.compress.enabled` gzips the page.
- `just e2e-client`: browser check (headless Chrome, phone and desktop).

## 0.2.0

- Persistent home: the image's home moves into a skeleton at build time
  (`webterm-freeze-home`), and the entrypoint copies it into `$HOME` on
  every start (newer files only). A volume mounted on the home keeps your
  files across restarts and image upgrades.
- Dotfiles: an existing checkout is fast-forwarded instead of re-cloned;
  one that cannot fast-forward is kept with a warning.
- Helm chart: `persistence.*` (own claim with `resource-policy: keep`, or
  `existingClaim`), `fsGroup` for the home volume.

## 0.1.0

- Fedora base image with pinned, sha256-checked ttyd 1.7.7, an
  environment-configured entrypoint (dotfiles clone, setup command), a
  Helm chart with optional Traefik basic auth, and a standard-library
  end-to-end checker.
