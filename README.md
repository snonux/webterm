# webterm

<img src="assets/logo.svg" alt="webterm logo" width="150" />

A real shell on a backend server, in your browser. webterm packages
[ttyd](https://github.com/tsl0922/ttyd) into a small, reproducible container
image with an entrypoint that keeps your home directory on a persistent
volume, keeps your dotfiles up to date and runs a setup step on every
start. A Helm chart puts it behind an ingress with basic auth, and an
end-to-end checker logs in and runs a command the way the browser does.

<img src="assets/screenshot.png" alt="A fish shell running in webterm in the browser" />

The screenshot is a fresh `just run` container: fish as user `term`,
passwordless sudo, ttyd's xterm.js client. It is regenerated with
`just screenshot`, which types those commands through headless Chrome and
draws a browser window around the result. The address bar shows a
placeholder name (`term.f3s.foo.zone`), not where a real instance runs.

> **A web shell is remote code execution by design.** Never expose it
> without authentication and TLS in front. The chart refuses to enable the
> Traefik basic-auth middleware without its Secret; it does not add auth
> for other ingress controllers, so configure that yourself.

## What is in here

| Path | What |
|------|------|
| `image/Dockerfile` | Base image: Fedora (pinned by digest), ttyd (pinned release, sha256-checked), bash, fish, git, OpenSSH client, tmux, sudo, one unprivileged user. |
| `image/webterm-entrypoint` | Home skeleton sync, optional dotfiles clone or fast-forward, setup command, then `exec ttyd`. Configured by environment variables. |
| `image/webterm-freeze-home` | Moves an image's home into the skeleton at build time, so a persistent volume can be mounted on the home. |
| `image/webterm-session` | What ttyd runs per connection: the shell, or a named tmux session the URL asks for; also lists and ends sessions for clients ([Sessions](#sessions)). |
| `image/install-ttyd` | Downloads and verifies the pinned ttyd binary (x86_64, aarch64). |
| `image/client/`, `image/webterm-build-index` | Additions to ttyd's page for phones and touch (viewport, key bar, keyboard-aware sizing, gestures), and the build step that inserts them. |
| `webterm-android/` | Android app (Flutter): the terminal as a native client with persistent sessions ([Android app](#android-app)). |
| `deploy/helm/webterm` | Helm chart: Deployment, Service, optional Ingress and Traefik basic auth. |
| `e2e/webterm_e2e.py` | Standard-library-only end-to-end check: TLS, 401 without credentials, ttyd token, websocket session, prompt, command output. |
| `e2e/client_e2e.py` | Browser check in headless Chrome: phone emulation (layout, key bar, gestures) and a desktop window. |
| `e2e/devtools.py` | The small Chrome DevTools client the browser check and the screenshot tool use. |
| `tools/screenshot.py` | Regenerates `assets/screenshot.png`; `tools/browser-frame.html` is the window drawn around it. |

## Quick start

```sh
just build        # podman build -f image/Dockerfile -t localhost/webterm:dev .
just run          # http://127.0.0.1:17681/ (no auth: loopback only)
just e2e-local    # log in through the websocket and run a command
just e2e-client   # load the page in headless Chrome: phone and desktop
just test         # unit tests, chart render tests, shellcheck, helm lint
```

## Image

Build arguments:

| Argument | Default | Meaning |
|----------|---------|---------|
| `BASE` | Fedora 45 amd64, by digest | Base image. |
| `WEBTERM_USER` | `term` | Account the shell runs as. |
| `WEBTERM_UID` | `1000` | Its uid. |
| `WEBTERM_LOGIN_SHELL` | `/usr/bin/fish` | Its login shell, and the default ttyd program. |
| `WEBTERM_SUDO` | `true` | Passwordless sudo for that user. |

The container itself stays unprivileged. sudo works because its binary is
setuid, so do not set `allowPrivilegeEscalation: false` if you want it.

Runtime environment (read by `webterm-entrypoint`):

| Variable | Default | Meaning |
|----------|---------|---------|
| `WEBTERM_PORT` | `7681` | ttyd listen port. |
| `WEBTERM_SHELL` | user's login shell | Program ttyd starts per session. |
| `WEBTERM_TTYD_ARGS` | empty | Extra ttyd flags, e.g. `-t fontSize=17`. |
| `WEBTERM_SESSIONS` | `true` | ttyd runs `webterm-session`: a shell, or the tmux session the URL asks for ([Sessions](#sessions)). `false`: the shell only, URL arguments ignored. |
| `WEBTERM_CHECK_ORIGIN` | `true` | ttyd `-O`: a websocket is accepted only from the page's own origin, so a page elsewhere cannot open a terminal with the login the browser has saved. Clients that are not browsers send `Origin: scheme://host[:port]` of the terminal. `false`: any origin, for a reverse proxy that rewrites the `Host` header. |
| `WEBTERM_INIT` | `tini` | Init that runs ttyd as process 1's child and reaps orphaned processes (ended tmux servers and clients), which ttyd does not. Empty: none, for a runtime that brings its own. |
| `WEBTERM_INDEX` | `/usr/local/share/webterm/index.html` | Page ttyd serves: ttyd's own plus the additions below. Empty: ttyd's page unchanged. |
| `WEBTERM_HOME_SKEL` | `/usr/local/share/webterm/home-skel` | Skeleton copied into `$HOME` on every start. |
| `WEBTERM_DOTFILES_URL` | unset | Git URL of your dotfiles: cloned if missing, fast-forwarded if present. |
| `WEBTERM_DOTFILES_DIR` | `$HOME/dotfiles` | Checkout path. |
| `WEBTERM_GIT_KEY` | unset | SSH key for the clone (copied to a private 0600 file first). |
| `WEBTERM_GIT_KNOWN_HOSTS` | unset | Required with a key; host keys are checked strictly. |
| `WEBTERM_SETUP` | unset | Shell command run after the clone, before ttyd. |

A failing clone or setup exits before ttyd starts, so a broken start is
visible as a restarting pod rather than a half-configured shell. A
dotfiles checkout that cannot fast-forward (local commits or edits) is
left alone with a warning, and a directory at `WEBTERM_DOTFILES_DIR` that
is not a checkout is never removed (the clone fails instead); webterm
never discards work in your home.

### Phones, tablets and touch

ttyd's page is built for a desktop browser. The image serves that page
with a few additions (`image/client/`, inserted by `webterm-build-index`
at build time, so they always sit on the pinned ttyd's own client):

- A viewport, so a phone shows the terminal at a readable size and uses
  the whole screen, including around a notch.
- The page is as high as the visible area. When the on-screen keyboard
  opens, the terminal shrinks and the prompt stays above it.
- On touch devices a key bar: `esc`, `tab`, `ctrl`, `alt`, arrows (hold
  to repeat), `paste`, `|`, `/`, `-`, `~`, `pgup`, `pgdn`, `home`, `end`.
  `ctrl` and `alt` are one-shot: tap `ctrl`, then `c` on the keyboard.
  The bar scrolls sideways.
- Swipe scrolls: scrollback at the prompt, and the program itself in
  tmux, less or vim. Pinch changes the font size; the browser remembers
  it.

A desktop browser sees the same terminal as before, without the bar.
Copying text out of the terminal on a phone is not solved: select with a
mouse, or use your shell's or tmux's copy mode. Add the page to the home
screen for a full-screen terminal without browser bars.

A phone that locks or switches apps drops the connection; ttyd reconnects
on return and starts a new shell. Open a [session](#sessions) if the
shell should survive that.

### Sessions

ttyd starts one shell per connection, and the shell ends with it. The
image therefore lets ttyd run `webterm-session`, which starts the shell as
before, or, when the page URL asks for it, a named tmux session that
keeps running without a connection:

| URL | What opens |
| --- | --- |
| `https://host/` | A shell, as before. |
| `https://host/?arg=attach&arg=main` | The tmux session `main`, created if it does not exist. Reload, lock the phone, come back from another device: the same screen. |
| `https://host/?arg=attach&arg=main&arg=mouse` | The same with tmux mouse mode on, so a swipe or the wheel scrolls tmux's history. |

Bookmark the second form (or add it to the home screen) for a terminal
that is always where you left it. The sessions are ordinary tmux sessions
of the user: `tmux ls` shows them, and your tmux configuration applies.

The same mechanism is a small API for clients such as the
[Android app](#android-app). A websocket opened with one of these
arguments gets one line, `WEBTERM-API:` and a JSON object. The client
closes the connection when it has read the line (the server does after
five seconds):

| Arguments | Reply |
| --- | --- |
| `arg=info` | `{"ok":true,"api":1,"sessions":true}` (`sessions` is false without tmux) |
| `arg=list` | `{"ok":true,"sessions":[{"name":"main","windows":1,"attached":0,"created":1700000000,"activity":1700000300}]}` |
| `arg=kill&arg=NAME` | `{"ok":true}`, or `{"ok":false,"error":"no such session"}` |

It runs on the terminal's own websocket, behind whatever authentication
protects the terminal, so there is no second port or login to configure,
and it offers nothing a logged-in user could not type. Arguments are
still checked strictly: only these verbs, names of at most 32 letters,
digits, `-` and `_`, and nothing else is ever executed.
A websocket is accepted only from the terminal's own page
(`WEBTERM_CHECK_ORIGIN`), so no other web page can send these requests
with a visitor's saved login; a client that is not a browser sends
`Origin: scheme://host[:port]` of the terminal with its handshake.
`WEBTERM_SESSIONS=false` turns all of it off; ttyd then runs the shell
directly and ignores URL arguments. `python3 e2e/webterm_e2e.py URL --api
list` talks to it from a script.

## Android app

`webterm-android/` is a native Android client (Flutter): the same
terminal without a browser around it. It speaks ttyd's websocket protocol
and logs in with the same user name and password as the web page, so
there is one set of accounts. Sessions are tmux sessions on the server:
the app lists, starts and ends them, and reattaches by itself after the
phone was locked, the network changed or the app was in the background.
It also has a key bar (Esc, Tab, sticky Ctrl and Alt, arrows and more),
several terminals as tabs, pinch to change the font size, colour schemes,
copy and paste, and saved snippets. See
[webterm-android/README.md](webterm-android/README.md) for building and
releasing it.

### Persistent home

The image's home directory is empty; its files (shell config, tools a
derived image put in `~/go/bin`, ...) live in a skeleton that
`webterm-freeze-home` creates at build time. On every start the
entrypoint copies the skeleton into `$HOME` with `cp -a -u`: a file is
written only when the image's copy is newer. So you can mount a volume on
the home: your files survive restarts and image upgrades, and tools the
image ships are refreshed when the image is. Without a volume the
container behaves as before, with a fresh home each start.

### Build your own on top

Add your tools in a derived image and keep the entrypoint:

```dockerfile
FROM localhost/webterm:dev
USER root
RUN dnf install -y golang helix && dnf clean all
USER term
RUN go install golang.org/x/tools/gopls@latest   # lands in ~/go/bin
# Anything written under the home must go into the skeleton:
USER root
RUN webterm-freeze-home term
USER term
ENV WEBTERM_SETUP='~/dotfiles/install.sh'
```

Build the base with `--build-arg WEBTERM_USER=you` if the account should
have your name.

## Kubernetes

```sh
kubectl create secret generic webterm-auth --from-file=users=./htpasswd
helm install term deploy/helm/webterm \
  --set image.repository=registry.example.org/webterm \
  --set image.digest=sha256:... \
  --set ingress.enabled=true --set ingress.className=traefik \
  --set 'ingress.hosts[0]=term.example.org' \
  --set traefik.basicAuth.enabled=true \
  --set traefik.basicAuth.existingSecret=webterm-auth
```

Add `--set persistence.enabled=true --set persistence.mountPath=/home/term`
to keep the home on a PersistentVolumeClaim (`persistence.existingClaim`
for one you manage yourself, e.g. a static PV). The chart's own claim has
`helm.sh/resource-policy: keep`, so uninstalling does not delete the home.
`--set traefik.compress.enabled=true` gzips the page (about 740 kB
otherwise), which matters on a mobile network.

`htpasswd -nB you > htpasswd` makes the users file; Traefik reloads the
Secret on change, so rotating the password needs no restart. See
`deploy/helm/webterm/values.yaml` for dotfiles, sidecars and extra
volumes.

## End-to-end check

```sh
WEBTERM_PASSWORD=... python3 e2e/webterm_e2e.py https://term.example.org \
  --user you --run 'id -un' --expect you
python3 e2e/webterm_e2e.py https://term.example.org --user you \
  --password-command 'pass show term' --bad-password   # must fail
```

`--connect ADDR` bypasses DNS, `--prompt REGEX` matches your prompt's last
line, and `--expect` may be given several times. The password is never
printed.

`e2e/client_e2e.py` loads the page in headless Chrome instead (phone
emulation and a desktop window). `WEBTERM_URL` points it at a deployed
instance, `WEBTERM_BASIC_AUTH=user:password` logs it in. It types into
the shell (`cat`, `less`), so the prompt should be idle.

## Roadmap

Ideas, not promises: a session picker in the web page, copying text by
touch in the browser, and OIDC instead of basic auth. See [CHANGELOG.md](CHANGELOG.md) for what changed.

## License

MIT, see [LICENSE](LICENSE). webterm bundles ttyd (MIT) and Fedora
packages under their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
