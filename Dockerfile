FROM lscr.io/linuxserver/wireguard:1.0.20260223-r0-ls134@sha256:8788ed1dbd7987b8bd2bf099bc0b5fe575d6ed3182001ffd9f8bd04b99911f0b
ENV USE_COREDNS=false
COPY root/ /
COPY NOTICE.md LICENSE /usr/share/doc/lemonfiber-wireguard/
HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=3 CMD ["/usr/local/bin/lemonfiber-tunnel-healthy"]
