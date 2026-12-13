# Changelog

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
