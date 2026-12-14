# Webterm for Android

A native terminal for a [webterm](../README.md) server (or any ttyd 1.7
server): Flutter, with [xterm.dart](https://pub.dev/packages/xterm) as
the terminal emulator.

## What it does

- **Same login as the web page.** The app sends the user name and
  password as HTTP basic auth on the token request and on the websocket,
  which is what a reverse proxy in front of ttyd (or ttyd's own `-c`)
  checks. There are no app accounts. Passwords are kept in Android
  keystore-backed storage.
- **Sessions that survive.** On a webterm 0.4+ server the app lists,
  starts and ends tmux sessions through the
  [session API](../README.md#sessions) and attaches to them by name. When
  the link drops (locked phone, network change, app in the background) it
  reattaches by itself, at once when the app returns to the foreground,
  and tmux redraws the screen. A session can be open in a browser at the
  same time. Without the API (older server, plain ttyd) only a plain
  shell is offered, and the app says why.
- **A terminal you can use on glass.** Key bar (Esc, Tab, one-shot Ctrl
  and Alt, arrows with hold-to-repeat, Home, End, PgUp, PgDn, symbols),
  several terminals as tabs, swipe to scroll (tmux mouse mode, so it
  scrolls the session's history), pinch for the font size, seven colour
  schemes, copy by long-press, paste, snippets, hardware keyboards,
  keep-screen-on, vibrate on bell.

It deliberately has no background service: the session lives on the
server, so the app can let Android close its socket and reattach later,
which costs no battery.

## Layout

| Path | What |
|------|------|
| `lib/net/` | ttyd's wire protocol, the websocket connection, the session API client. |
| `lib/terminal/` | One open terminal (buffer, reconnecting, sticky modifiers), the key bar's keys, colour schemes. |
| `lib/state/`, `lib/storage/` | Riverpod state; preferences and the keystore. |
| `lib/ui/` | Servers, server form, sessions, terminal, key bar, snippets, settings. |
| `test/` | Unit and widget tests on a scripted fake server (`test/fakes.dart`). |
| `test_e2e/` | The connection code over real sockets against a running server. |
| `integration_test/` | The whole app on a device or emulator against a running server. |
| `tool/make_icon.py` | Draws the launcher icon in every size. |
| `fastlane/` | Store listing for F-Droid. |

## Build and test

Flutter is pinned in `.flutter-version`. From the repository root:

```sh
just android-test                 # analyze, unit and widget tests
just run && just android-e2e      # real sockets against the local container
just android-device-e2e emulator-5554   # the app in an emulator, same container
cd webterm-android && flutter build apk --debug
```

Against a server with a login, run the integration test with
`--dart-define-from-file=<file>` holding `WEBTERM_URL`, `WEBTERM_USER`
and `WEBTERM_PASSWORD` as JSON, so the password is not on a command line.

## Release

Tags are `android-vX.Y.Z`; `vX.Y.Z` belongs to the image and chart.

1. Bump `version:` in `pubspec.yaml` (the name and the `+N` build
   number, which must grow) and rewrite
   `fastlane/metadata/android/en-US/changelogs/default.txt`.
2. Commit and push to `main`.
3. Start the release workflow with the new tag; it creates the tag,
   builds the per-ABI APKs with the release key and attaches them to the
   GitHub release as `webterm-android-vX.Y.Z-<abi>.apk`:
   `gh workflow run android-release.yml --ref main -f tag=android-vX.Y.Z`

The workflow needs the secrets `ANDROID_KEYSTORE` (base64 of the
keystore), `ANDROID_KEY_ALIAS`, `ANDROID_KEYSTORE_PASSWORD` and
`ANDROID_KEY_PASSWORD`. A build without `android/key.properties` is signed
with the debug key and cannot update a released install. Never commit a
keystore or `key.properties`.

The workflow files are kept in `ci/workflows/` until they are moved to
`.github/workflows/` (see the comment at the top of each).
