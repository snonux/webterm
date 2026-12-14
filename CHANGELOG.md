# Changelog

## 0.4.1

- Security: ttyd now runs with `-O`, so a websocket is accepted only from
  the terminal's own origin. Before, a web page elsewhere could open a
  terminal (or send a session request) with the basic-auth login the
  visitor's browser had saved. Clients that are not browsers must send
  `Origin: scheme://host[:port]`: the e2e checker and the Android app
  from 0.1.1 do, **app 0.1.0 can no longer connect**.
  `WEBTERM_CHECK_ORIGIN=false` restores the old behaviour for a reverse
  proxy that rewrites the `Host` header.
- ttyd runs under `tini`: as process 1 it never reaped processes it did
  not start, so every ended tmux server or client stayed a zombie until
  the container restarted. `WEBTERM_INIT` selects another init or none.
- `webterm-session` always ends with status 0 under ttyd. A refused
  request or a killed tmux server closed the websocket abnormally (1006),
  which clients take for a lost link: the Android app reattached for
  ever and recreated sessions that had been ended.
- e2e: every check also verifies that a websocket from another origin is
  refused (`--any-origin` skips it).
- Android app 0.1.1:
  - sends the page's origin with its websocket, as the server now asks;
  - a swipe scrolls tmux's history (the terminal library numbered wheel
    events as Shift+wheel, which tmux ignores);
  - a long press selects text again on lines tmux has scrolled;
  - the terminal's size is sent again once the connection is made (a
    first layout during a slow connect was lost, so tmux drew for 80x24);
  - sticky Ctrl and Alt are used up by any typed input, also an emoji or
    a swiped word, and no longer by a tap on a tmux screen;
  - closing a tab left of the shown one no longer switches terminals;
    removing a server closes its terminals;
  - an unexpected connection error (unreadable keystore, an answer in
    another encoding) is shown and retried instead of "Connecting…" for
    ever; damaged stored settings no longer keep the app from starting;
  - no Android backup of the app's data (stored passwords could not be
    read after a restore anyway).
- Release workflow: the tag is checked out as `refs/tags/…`, no stored
  git credentials, and the F-Droid token reaches only the step using it.
- The on-device test (`just android-device-e2e`) now walks through every
  feature; `just android-screenshots` retakes the store screenshots.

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
