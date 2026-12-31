# lemonfiber-wireguard

The image of the egress guard in a [lemonfiber](https://github.com/lemonfiber/lemonfiber)
stack standing in for Gluetun: linuxserver.io's WireGuard image, writing its tunnel's
configuration and a kill switch as it starts. linuxserver.io's image brings its tunnels up
once, as it starts, from the files it finds then, and has no health check. This one writes
the file from what it is handed before linuxserver.io's image looks for it, refuses
everything that would leave other than through the tunnel, and reports healthy once both
are in place.

This repository builds `ghcr.io/lemonfiber/wireguard`. You do not run it yourself:
[`lemonfiber-plugins/wireguard`](https://github.com/lemonfiber-plugins/wireguard) runs it as
the upstream its adapter speaks lemonfiber's `network.egress-guard` contract for, from inside
its network namespace, and pins it by digest.

## What is here

| Path | What it is |
| --- | --- |
| `Dockerfile` | The image, from linuxserver.io's WireGuard image pinned by tag and digest, with the start script, the health check and this repository's notice added |
| `root/etc/s6-overlay/s6-rc.d/init-lemonfiber-tunnel/` | The start script, a step linuxserver.io's init runs after it makes the configuration directory and before it brings any tunnel up |
| `root/usr/local/bin/lemonfiber-tunnel-healthy` | The health check |
| `tests/tunnel.sh` | Starts the image beside a WireGuard peer and holds it to everything below |
| `status.toml` | What this repository holds of each requirement, and the test that shows it |
| `NOTICE.md` | What the image adds to linuxserver.io's, copied into the image with `LICENSE` |

## What it is handed

| Variable | What it is |
| --- | --- |
| `WG_PRIVATE_KEY` | This end's private key |
| `WG_ADDRESS` | This end's addresses inside the tunnel, comma-separated, each with its prefix length |
| `WG_PEER_PUBLIC_KEY` | The peer's public key |
| `WG_PRESHARED_KEY` | The key shared with the peer, where it asks for one |
| `WG_ENDPOINT` | The peer's address and port: `203.0.113.7:51820`, or `[2001:db8::7]:51820` |
| `WG_DNS` | The resolvers to ask, through the tunnel |
| `WG_ALLOWED_IPS` | What goes through the tunnel; everything, `0.0.0.0/0, ::/0`, unless it says otherwise |

The endpoint is an address, never a host name: looking a name up would leave outside the
tunnel. Where the provider gives a name, look it up yourself and enter the address it answers
with; the image refuses a name and says so as it starts.

## What it does as it starts

1. It refuses, over IPv4 and IPv6, everything leaving its network namespace but through the
   loopback interface, through the tunnel's interface, the answers to connections made to
   it, and WireGuard's own packets to the peer's address and port. The engine's resolver,
   which answers on the loopback interface and asks outside the tunnel, is refused too, by
   the last rules below where it is handed any. The rules are written afresh at every start,
   so a restart leaves one set of them.
2. It runs each `iptables` and `ip6tables` command of `/etc/lemonfiber/last-rules`, where
   that file is there, one to a line and in order. lemonfiber hands it the rules that open a
   network that was closed from its first moment. The last of them refuses the engine's
   resolver, so whoever finds it refused knows that all of them ran. At the first line that
   is another command or fails it says which, writes no configuration and is never healthy,
   and so it is where that path is there and is no readable file holding a rule. The kill
   switch stands before any of this, whatever is wrong with them. Only the engine's resolver
   is not refused then, since finding it refused would say that the last rules ran.
3. It writes `/config/wg_confs/wg0.conf`, readable by root alone, with a persistent keepalive
   of 25 seconds for the peer and the resolvers it was handed, routing everything through the
   tunnel but WireGuard's own packets to the peer. Where something it needs is missing or not
   in the shape expected, it writes nothing, says which, and the kill switch stays.
4. linuxserver.io's image brings the tunnel up from that file. Where it fails, or the
   tunnel's interface goes away later, the kill switch stays and nothing leaves.

It logs no key, and its health check prints nothing. It is healthy once the kill switch reads
back over IPv4 and IPv6 and the configuration is written, or said why it is not, so a service
routed through it may start while the tunnel is down, and reaches nothing until it is up.
Without `CAP_NET_ADMIN` it cannot put the kill switch in place, writes nothing and is never
healthy.

## Why it starts as root

It starts as root, with no `USER` in the Dockerfile. Bringing the tunnel up and writing the
kill switch need `CAP_NET_ADMIN`, and the engine gives a container's process that capability
only where it runs as uid 0: run as any other user it holds no effective capability, and every
service lemonfiber runs has `no-new-privileges`, which drops what a file would grant. Sonar's
`S6471` raises this on the Dockerfile, and the finding is accepted for that reason, that
finding on this repository alone; the specification records it in
[`30-repos/lemonfiber-wireguard.md`](https://github.com/lemonfiber/spec/blob/main/30-repos/lemonfiber-wireguard.md).

## How it is published

Every commit on `main` that changes what the image is built from builds `linux/amd64`
and `linux/arm64` under one index, tagged `main-<commit>`, and moves
`lemonfiber-plugins/wireguard`'s pin to it on a pull request there. The release train never
tags this repository: `lemonfiber-plugins/wireguard`'s release pins the image its `main` holds.

## Contributing and security

Read the [contributing guide](https://github.com/lemonfiber/spec/blob/main/50-governance/contributing.md)
before opening a pull request. Report a vulnerability as the
[security policy](https://github.com/lemonfiber/.github/blob/main/SECURITY.md)
describes, not in a public issue.

## Licence

The Dockerfile, the scripts and the tests are under the
[GNU General Public License, version 2 only](LICENSE), and a contribution here ships under
that licence. linuxserver.io's WireGuard image, which the image is built on, is under the GNU
General Public License, version 3 only, and is carried unmodified.
