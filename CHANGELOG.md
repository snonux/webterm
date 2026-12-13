# Changelog

## Unreleased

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
