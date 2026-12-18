# AGENTS.md — lemonfiber-wireguard

> **Start at the roadmap and board on [lemonfiber.app](https://lemonfiber.app),
> rendered from the report of where every unreleased version stands. Then the
> rules** every repository shares:
> [working in the repositories](https://github.com/lemonfiber/spec/blob/main/50-governance/working-in-the-repositories.md)
> and [the rules for agents](https://github.com/lemonfiber/spec/blob/main/50-governance/ai-contributors.md).
> This file holds only what is true of this repository.

## What this repo is

The image of the egress guard standing in for Gluetun: `ghcr.io/lemonfiber/wireguard`, which
`lemonfiber-plugins/wireguard` runs as its upstream (`OPS-R93`). See the spec:
[`30-repos/lemonfiber-wireguard.md`](https://github.com/lemonfiber/spec/blob/main/30-repos/lemonfiber-wireguard.md).

## The rules you cannot break

- **The kill switch comes first and never goes.** The start script sets `OUTPUT` to `DROP`
  over IPv4 and IPv6 before it writes anything, and nothing removes the rules: not a missing
  setting, not a tunnel that fails, not an interface that goes away. A change that opens a
  path out other than through the tunnel needs the user.
- **Nothing is looked up outside the tunnel.** The endpoint is an address, never a name, and
  the engine's resolver on `127.0.0.11` is refused.
- **No key in a log, the health check's output or a layer.** Keys arrive in the environment
  and are written into `wg0.conf` alone, under `umask 077`. Never `set -x` the start script.
- **Every value is checked before it is written.** A value lands in a file `wg-quick` reads
  as root, where a line break would be a command: each is held to the shape of a key, an
  address or a list of them.
- **A pipe never feeds `grep -q` under `pipefail`.** The producer is killed when `grep`
  stops reading, and the step fails at random; capture the output, then test it.
- **It starts as root.** The tunnel needs `CAP_NET_ADMIN`, which the engine gives uid 0
  alone. Sonar's `S6471` on the Dockerfile is accepted for that reason; anything else Sonar
  raises is fixed.
- **Every base image is pinned by tag and digest** (ADR-0025). The `FROM` is linuxserver.io's,
  and its tag is the `built_on.release` `lemonfiber-plugins/wireguard`'s manifest declares.
- **`tests/tunnel.sh` holds every promise above.** A change to the start script or the health
  check changes or adds a check there; run it with `bash tests/tunnel.sh <image>` after
  `docker build`.
- **The manifest is `lemonfiber-plugins/wireguard`'s.** Its posture, its recordings and its
  adapter live there, and a change here is proved against that manifest's `main`.
