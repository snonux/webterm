# webterm base image: a shell in the browser, served by ttyd.
#
# Build from the repository root (the context needs third_party/ and
# LICENSE): podman build -f image/Dockerfile -t webterm .
#
# The base is Fedora 45, pinned by digest. The default digest is the
# linux/amd64 manifest; pass --build-arg BASE=... for another arch or a
# newer release. A derived image (your own tools, your own user) uses
# FROM webterm and keeps this entrypoint. See README.md.
ARG BASE=registry.fedoraproject.org/fedora@sha256:ca742fa57dc370e20ea71d18b362d94fef383e25defe303612d5ce40ecb58160
FROM ${BASE}

# The account the shell runs as. uid 1000 is what a pod's runAsUser and
# volume ownership usually expect. WEBTERM_SUDO=true grants passwordless
# sudo: the container stays unprivileged, sudo works because its binary is
# setuid, so a pod must leave allowPrivilegeEscalation unset for it.
ARG WEBTERM_USER=term
ARG WEBTERM_UID=1000
ARG WEBTERM_LOGIN_SHELL=/usr/bin/fish
ARG WEBTERM_SUDO=true

LABEL org.opencontainers.image.title="webterm" \
      org.opencontainers.image.description="A shell in the browser: ttyd on Fedora" \
      org.opencontainers.image.source="https://github.com/snonux/webterm" \
      org.opencontainers.image.licenses="MIT"

COPY image/install-ttyd /usr/local/libexec/webterm/install-ttyd
COPY image/webterm-entrypoint /usr/local/bin/webterm-entrypoint
COPY image/webterm-freeze-home /usr/local/bin/webterm-freeze-home
# What ttyd runs per connection: the shell, or a named tmux session.
COPY image/webterm-session /usr/local/bin/webterm-session
# The additions to ttyd's page (viewport, touch key bar, keyboard-aware
# sizing) and the script that builds the served page from them.
COPY image/webterm-build-index /usr/local/bin/webterm-build-index
COPY image/client/ /usr/local/share/webterm/client/
# Third-party license texts ship next to the binaries they cover. Fedora
# packages carry their own under /usr/share/licenses already.
COPY LICENSE /usr/share/licenses/webterm/LICENSE
COPY third_party/ttyd/LICENSE /usr/share/licenses/ttyd/LICENSE
COPY THIRD_PARTY_NOTICES.md /usr/share/licenses/webterm/THIRD_PARTY_NOTICES.md

RUN <<'EOS'
set -eu
# tini: the init webterm-entrypoint runs ttyd under.
dnf install -y bash fish git openssh-clients sudo tmux curl less ncurses procps-ng hostname util-linux tini
/usr/local/libexec/webterm/install-ttyd
# ttyd's own page plus client/: /usr/local/share/webterm/index.html, which
# the entrypoint serves with ttyd -I.
webterm-build-index
useradd --create-home --uid "$WEBTERM_UID" --shell "$WEBTERM_LOGIN_SHELL" "$WEBTERM_USER"
if [ "$WEBTERM_SUDO" = true ]; then
    # 0440 root:root, checked by visudo: sudo ignores a drop-in that is
    # group- or world-writable, and a password prompt would hang a session.
    printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$WEBTERM_USER" > "/etc/sudoers.d/$WEBTERM_USER"
    chmod 0440 "/etc/sudoers.d/$WEBTERM_USER"
    visudo -cf "/etc/sudoers.d/$WEBTERM_USER"
    test "$(runuser -u "$WEBTERM_USER" -- sudo -n id -u)" = 0
fi
dnf clean all
rm -rf /var/cache/dnf /var/cache/libdnf5
# The home starts empty; its files live in the skeleton the entrypoint
# copies in. A derived image that adds files under the home runs
# webterm-freeze-home again (as root) at its end.
webterm-freeze-home "$WEBTERM_USER"
EOS

USER ${WEBTERM_USER}
ENV HOME=/home/${WEBTERM_USER}
WORKDIR /home/${WEBTERM_USER}
EXPOSE 7681
ENTRYPOINT ["/usr/local/bin/webterm-entrypoint"]
