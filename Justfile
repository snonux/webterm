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
    shellcheck image/install-ttyd image/webterm-entrypoint image/webterm-freeze-home image/webterm-build-index image/webterm-session
    cd e2e && python3 -m unittest -q test_webterm_e2e
    python3 -m unittest -q tests/chart_test.py tests/build_index_test.py tests/entrypoint_test.py tests/session_test.py
    helm lint deploy/helm/webterm

# End-to-end check against the local container (`just run` first): a
# plain shell, then the session API (info, a tmux session that outlives
# its connection, list, kill). tmux redraws the screen, so the session is
# checked through the API, not by matching the terminal output.
e2e-local:
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} \
        --run 'id -un; sudo -n id -u' --expect term --expect 0
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} --api info --expect '"api": 1'
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} --arg attach --arg e2e --run true
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} --api list --expect '"name": "e2e"'
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} --api kill e2e
    python3 e2e/webterm_e2e.py http://127.0.0.1:{{PORT}} --api list --expect '"sessions": \[\]'

# Browser check of the page against the local container (`just run`
# first): phone emulation and a desktop window in headless Chrome.
e2e-client:
    python3 e2e/client_e2e.py

# Regenerate assets/screenshot.png from the local container. The address
# bar shows a placeholder name, not where any real instance runs.
screenshot:
    python3 tools/screenshot.py http://127.0.0.1:{{PORT}}/ assets/screenshot.png term.f3s.foo.zone

# Android app: static analysis, then unit and widget tests on a fake
# server (no device, no network).
android-test:
    cd webterm-android && flutter analyze && flutter test

# Android app: its connection code over real sockets against the local
# container (`just run` first).
android-e2e:
    cd webterm-android && WEBTERM_URL=http://127.0.0.1:{{PORT}} flutter test test_e2e

# Android app: the whole app on a running emulator or phone against the
# local container (`just run` first). 10.0.2.2 is the emulator's name for
# this machine; pass the device id from `flutter devices`.
android-device-e2e device:
    cd webterm-android && flutter test integration_test -d {{device}} \
        --dart-define=WEBTERM_URL=http://10.0.2.2:{{PORT}}

# Android app: retake the store listing's screenshots in an emulator
# against the local container (`just run` first).
android-screenshots device:
    cd webterm-android && flutter drive --driver=test_driver/integration_test.dart \
        --target=integration_test/screenshots_test.dart -d {{device}} \
        --dart-define=WEBTERM_URL=http://10.0.2.2:{{PORT}}
