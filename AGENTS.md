# AGENTS.md — webterm

Public repository (MIT). Keep it generic: no host names, registries,
user names, keys or other site-specific values. A deployment that needs
those (sidecars, private registries, its own tools) lives in a derived
image and its own chart values elsewhere.

- Never commit secrets: no keys, htpasswd files, tokens or kubeconfigs.
- A new third-party component (binary, package set, vendored code)
  gets a row in `THIRD_PARTY_NOTICES.md`, and its license text under
  `third_party/<name>/` when the image ships it outside a distro package.
- Pinned versions (base digest, ttyd release and sums) change together
  with their comments.
- `just test` must pass (shellcheck, unit tests, chart render tests,
  helm lint). `just run` + `just e2e-local` is the end-to-end check, and
  `just e2e-client` the browser check (headless Chrome) for anything
  under `image/client/`; `just screenshot` regenerates the README
  screenshot.
- Functions stay short (about 30 lines; refactor past 50). Comments say
  why, and are updated with the code.
- `webterm-android/` is the Android app; its own rules are in
  `webterm-android/AGENTS.md`. `just android-test` must pass for changes
  there, and a change to `image/webterm-session` runs `just android-e2e`
  too: the app is its client.
