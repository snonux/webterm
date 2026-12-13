# webterm

<img src="assets/logo.svg" alt="webterm logo" width="150" />

A real shell on a backend server, in your browser. webterm packages
[ttyd](https://github.com/tsl0922/ttyd) into a small, reproducible container
image with an entrypoint that can clone your dotfiles and run a setup step
on every start, a Helm chart to put it behind an ingress with basic auth,
and an end-to-end checker that logs in and runs a command the way the
browser does.

<img src="assets/screenshot.png" alt="A fish shell running in webterm in the browser" />

The screenshot is a fresh `just run` container: fish as user `term`,
passwordless sudo, ttyd's xterm.js client. It is regenerated with
`just screenshot`, which types those commands through headless Chrome.

> **A web shell is remote code execution by design.** Never expose it
> without authentication and TLS in front. The chart refuses to enable the
> Traefik basic-auth middleware without its Secret; it does not add auth
> for other ingress controllers, so configure that yourself.

## What is in here

| Path | What |
|------|------|
| `image/Dockerfile` | Base image: Fedora (pinned by digest), ttyd (pinned release, sha256-checked), bash, fish, git, OpenSSH client, tmux, sudo, one unprivileged user. |
| `image/webterm-entrypoint` | Optional dotfiles clone and setup command, then `exec ttyd`. Configured by environment variables. |
| `image/install-ttyd` | Downloads and verifies the pinned ttyd binary (x86_64, aarch64). |
| `deploy/helm/webterm` | Helm chart: Deployment, Service, optional Ingress and Traefik basic auth. |
| `e2e/webterm_e2e.py` | Standard-library-only end-to-end check: TLS, 401 without credentials, ttyd token, websocket session, prompt, command output. |
| `tools/screenshot.py` | Regenerates `assets/screenshot.png`. |

## Quick start

```sh
just build        # podman build -f image/Dockerfile -t localhost/webterm:dev .
just run          # http://127.0.0.1:17681/ (no auth: loopback only)
just e2e-local    # log in through the websocket and run a command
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
| `WEBTERM_DOTFILES_URL` | unset | Git URL cloned fresh on every start. |
| `WEBTERM_DOTFILES_DIR` | `$HOME/dotfiles` | Clone target. |
| `WEBTERM_GIT_KEY` | unset | SSH key for the clone (copied to a private 0600 file first). |
| `WEBTERM_GIT_KNOWN_HOSTS` | unset | Required with a key; host keys are checked strictly. |
| `WEBTERM_SETUP` | unset | Shell command run after the clone, before ttyd. |

A failing clone or setup exits before ttyd starts, so a broken start is
visible as a restarting pod rather than a half-configured shell.

### Build your own on top

Add your tools in a derived image and keep the entrypoint:

```dockerfile
FROM localhost/webterm:dev
USER root
RUN dnf install -y golang helix && dnf clean all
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

## Roadmap

Ideas, not promises: a native Android client speaking ttyd's websocket
protocol, session persistence (tmux attach by default), and OIDC instead
of basic auth.

## License

MIT, see [LICENSE](LICENSE). webterm bundles ttyd (MIT) and Fedora
packages under their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
