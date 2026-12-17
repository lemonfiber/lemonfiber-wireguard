# What this image adds to linuxserver.io's WireGuard image

This image is `lscr.io/linuxserver/wireguard:1.0.20260223-r0-ls134` as linuxserver.io ships
it, under the GNU General Public License, version 3 only, with a start step, what orders it
and a health check added, and nothing of linuxserver.io's changed:

- `/etc/s6-overlay/s6-rc.d/init-lemonfiber-tunnel/`, a step its init runs before it brings
  any tunnel up, writing a kill switch and the tunnel's configuration from the environment;
- the empty files that order that step, in `init-config-end/dependencies.d/` and
  `user/contents.d/` beside it;
- `/usr/local/bin/lemonfiber-tunnel-healthy`, the health check.

It sets `USE_COREDNS=false`, so linuxserver.io's resolver for a server's peers stays off.

These files are under the GNU General Public License, version 2 only: see `LICENSE` beside
this file. Their source and the Dockerfile are at
<https://github.com/lemonfiber/lemonfiber-wireguard>; linuxserver.io's is at
<https://github.com/linuxserver/docker-wireguard>.
