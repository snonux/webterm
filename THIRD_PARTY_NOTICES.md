# Third-party notices

webterm's own code is MIT licensed (see `LICENSE`). The repository and the
images built from it use the following third-party components.

## Bundled in the container image

| Component | Version | License | Source |
|-----------|---------|---------|--------|
| [ttyd](https://github.com/tsl0922/ttyd) | 1.7.7 | MIT | Copyright (c) 2016-2022 Shuanglei Tao. Downloaded as the upstream release binary and checked by sha256 (`image/install-ttyd`). Full text: `third_party/ttyd/LICENSE`, installed in the image at `/usr/share/licenses/ttyd/LICENSE`. |
| [Fedora](https://fedoraproject.org/) base image and packages (bash, fish, git, OpenSSH, sudo, tmux, curl, less, ncurses, procps-ng, hostname, util-linux) | Fedora 45 | Various (GPL, MIT, BSD and others) | Installed from the Fedora repositories; each package's license text is in the image under `/usr/share/licenses/<package>/`. `rpm -qa --qf '%{NAME} %{LICENSE}\n'` lists them. |

ttyd itself statically links libwebsockets (MIT), libuv (MIT), json-c
(MIT), OpenSSL (Apache-2.0) and zlib (zlib); see the ttyd project for
details. Its web client uses xterm.js (MIT).

## Not bundled

- The Helm chart (`deploy/helm/webterm`) uses only Kubernetes and, when
  `traefik.basicAuth.enabled` or `traefik.compress.enabled` is set, the
  Traefik `Middleware` CRD. It contains no third-party code.
- `image/client/` is webterm's own code. It is inserted into ttyd's page
  (ttyd's bundled client, including xterm.js, MIT) at image build time;
  nothing of that page is copied into this repository.
- The scripts under `e2e/` use only the Python standard library.
  `e2e/client_e2e.py` and `tools/screenshot.py` drive a Chrome you have
  installed; none is shipped.

## Attributions

- ttyd by Shuanglei Tao does the actual terminal sharing; webterm wraps it
  in an image, an entrypoint, a chart and an end-to-end check.
- The README screenshot shows the fish shell (GPL-2.0) running in ttyd's
  xterm.js client.
