# Webterm Android agent notes

Flutter client for the webterm server in the repository root; same stack
as the other apps (Flutter, Riverpod, flutter_secure_storage).

- The app speaks ttyd's protocol (`lib/net/ttyd_protocol.dart`) and the
  session API of `../image/webterm-session`
  (`lib/net/session_api.dart`). Change the two sides together, and keep
  `../README.md#sessions` in step.
- Login is HTTP basic auth, the same account as the web page. Do not add
  a second account system to the app.
- Generic, like the rest of the repository: no server address, user name
  or other site value in the code, tests or store listing.
- `just android-test` must pass. Anything touching the connection also
  runs `just android-e2e`, anything touching screens
  `just android-device-e2e <device>`; every user-facing feature has a
  step in `integration_test/app_test.dart`.
- Tests never use `await for` over `Stream.timeout`: breaking out of it
  hangs under the widget tester's fake clock (see `SessionApi._request`).
- Do not commit `android/key.properties`, keystores, or build output.
- Releases use `android-vX.Y.Z` tags, created by the release workflow
  (README, "Release"). Do not create or push the tag with git, and do not
  bump the version just to have something to release.
