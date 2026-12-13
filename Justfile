# webterm tasks. `just` lists them.

IMAGE := "localhost/webterm:dev"
PORT := "17681"

default:
    @just --list

# Build the base image (context: the repository root).
build:
    podman build --format docker -f image/Dockerfile -t {{IMAGE}} .

# Run it locally without auth on 127.0.0.1:PORT. Never publish this port.
run: build
    -podman rm -f webterm-dev
    podman run -d --name webterm-dev --hostname webterm \
        -e WEBTERM_TTYD_ARGS="-t fontSize=17 -t titleFixed=webterm" \
        -p 127.0.0.1:{{PORT}}:7681 {{IMAGE}}
    @echo "open http://127.0.0.1:{{PORT}}/"

stop:
    -podman rm -f webterm-dev

# Unit tests, the chart render tests, and shellcheck.
test:
    shellcheck image/install-ttyd image/webterm-entrypoint image/webterm-freeze-home image/webterm-build-index
    cd e2e && python3 -m unittest -q test_webterm_e2e
    python3 -m unittest -q tests/chart_test.py tests/build_index_test.py tests/entrypoint_test.py
    helm lint deploy/helm/webterm

# End-to-end check against the local container (`just run` first).
e2e-local:
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} \
        --run 'id -un; sudo -n id -u' --expect term --expect 0

# Browser check of the page against the local container (`just run`
# first): phone emulation and a desktop window in headless Chrome.
e2e-client:
    python3 e2e/client_e2e.py

# Regenerate assets/screenshot.png from the local container. The address
# bar shows a placeholder name, not where any real instance runs.
screenshot:
    python3 tools/screenshot.py http://127.0.0.1:{{PORT}}/ assets/screenshot.png term.f3s.foo.zone
