#!/usr/bin/env bash
# Starts the image beside a WireGuard peer and holds it to what it promises: the kill switch
# in place over IPv4 and IPv6 before the tunnel and after it fails or goes away, the
# configuration readable by root alone with a keepalive of 25 seconds, the resolver asked
# through the tunnel alone, no key in a log or a health check's output, and a service sharing
# its namespace reaching nothing while no peer answers; and the last rules it is handed in a
# file run in order, or the first that is wrong named and nothing after it.
# Usage: tests/tunnel.sh <image>
set -euo pipefail

image=$1
run=lfwg-$$
net=$run-net
net6=$run-net6
peer=$run-peer
guard=$run-guard
outside=$run-outside
beside=$run-beside
tools=alpine:3.22
failed=0

cleanup() {
    docker rm -fv "$peer" "$guard" "$outside" "$beside" >/dev/null 2>&1 || true
    docker network rm "$net" "$net6" >/dev/null 2>&1 || true
}
trap cleanup EXIT

pass() { echo "ok: $*"; }
fail() { echo "FAILED: $*"; failed=1; }
check() {
    local what=$1
    shift
    if "$@"; then pass "$what"; else fail "$what"; fi
}

in_guard() { docker exec "$guard" "$@"; }

healthy() {
    local name=$1
    for _ in $(seq 1 60); do
        [[ "$(docker inspect -f '{{.State.Health.Status}}' "$name")" == healthy ]] && return 0
        sleep 2
    done
    return 1
}

never_healthy() {
    local name=$1
    for _ in $(seq 1 25); do
        [[ "$(docker inspect -f '{{.State.Health.Status}}' "$name")" == healthy ]] && return 1
        sleep 2
    done
    return 0
}

guarded() {
    docker run -d --name "$guard" --network "$net" \
        --cap-drop ALL --cap-add NET_ADMIN --cap-add CHOWN --cap-add DAC_OVERRIDE \
        --cap-add FOWNER --cap-add SETGID --cap-add SETUID --cap-add KILL \
        --device /dev/net/tun --security-opt no-new-privileges:true \
        "$@" "$image" >/dev/null
}

reaches_nothing() {
    local from=$1 address
    address=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$outside")
    ! docker exec "$from" nc -z -w 3 "$address" 8080 2>/dev/null \
        && ! docker exec "$from" nc -z -w 3 2606:4700:4700::1111 443 2>/dev/null \
        && ! docker exec "$from" nslookup -timeout=3 example.com 2>/dev/null >/dev/null \
        && ! docker exec "$from" nslookup -timeout=3 example.com 127.0.0.11 2>/dev/null >/dev/null \
        && ! docker exec "$from" nslookup -timeout=3 example.com "$address" 2>/dev/null >/dev/null
}

refuses_a_packet_out() {
    local address
    address=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$outside")
    docker exec "$guard" true || return 1
    ! docker exec "$guard" nc -z -w 3 "$address" 8080 2>/dev/null
}

kill_switch() {
    local rules
    for tables in iptables ip6tables; do
        rules=$(in_guard "$tables" -S OUTPUT)
        grep -qx -- '-P OUTPUT DROP' <<<"$rules" || return 1
    done
}

docker network create "$net" >/dev/null
docker run -d --name "$outside" --network "$net" "$tools" sh -c 'nc -lk -p 8080 -e true' >/dev/null
docker run -d --name "$peer" --network "$net" --cap-add NET_ADMIN "$tools" sleep 3600 >/dev/null
docker exec "$peer" sh -c 'apk add -q wireguard-tools iproute2 >/dev/null && umask 077 && wg genkey > /k && wg pubkey < /k > /p'
peer_key=$(docker exec "$peer" cat /p)
peer_address=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$peer")
private=$(docker run --rm "$tools" sh -c 'apk add -q wireguard-tools >/dev/null && wg genkey')
public=$(docker run --rm -e KEY="$private" "$tools" sh -c 'apk add -q wireguard-tools >/dev/null && printf %s "$KEY" | wg pubkey')

echo "-- unconfigured: the kill switch alone"
guarded
check "healthy with no tunnel configured" healthy "$guard"
check "the kill switch is in place over IPv4 and IPv6" kill_switch
check "nothing leaves while no tunnel is configured" reaches_nothing "$guard"
docker rm -fv "$guard" >/dev/null

echo "-- no NET_ADMIN: never healthy"
docker run -d --name "$guard" --network "$net" --cap-drop ALL --security-opt no-new-privileges:true "$image" >/dev/null
check "never healthy without NET_ADMIN" never_healthy "$guard"
check "no configuration without the kill switch" bash -c "! docker exec $guard test -e /config/wg_confs/wg0.conf"
docker rm -fv "$guard" >/dev/null

echo "-- a peer that never answers"
guarded -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e WG_ENDPOINT=192.0.2.1:51820 -e WG_DNS=10.99.0.1
check "healthy while the tunnel is down" healthy "$guard"
docker run -d --name "$beside" --network "container:$guard" "$tools" sleep 3600 >/dev/null
check "a service beside it reaches nothing by name or address over either IP version" reaches_nothing "$beside"
check "the configuration is root's alone" bash -c "[[ \$(docker exec $guard stat -c '%a %u' /config/wg_confs/wg0.conf) == '600 0' ]]"
check "the keepalive is 25 seconds" bash -c "docker exec $guard wg show wg0 persistent-keepalive | grep -q '[[:space:]]25$'"
docker rm -fv "$beside" "$guard" >/dev/null

echo "-- a peer that answers"
docker exec "$peer" sh -c "ip link add wg0 type wireguard && wg set wg0 listen-port 51820 private-key /k peer $public allowed-ips 10.99.0.2/32 && ip addr add 10.99.0.1/24 dev wg0 && ip link set wg0 up"
docker exec -d "$peer" nc -lk -s 10.99.0.1 -p 9000 -e true
guarded -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e WG_ENDPOINT="$peer_address:51820" -e WG_DNS=10.99.0.1
check "healthy with the tunnel up" healthy "$guard"
check "the peer is reached through the tunnel" bash -c "for _ in \$(seq 1 20); do docker exec $guard nc -z -w 1 10.99.0.1 9000 && exit 0; sleep 1; done; exit 1"
check "a handshake was made" bash -c "docker exec $guard wg show wg0 latest-handshakes | awk '{ exit !(\$2 > 0) }'"
check "the resolver is the one through the tunnel" bash -c "docker exec $guard grep -qx 'nameserver 10.99.0.1' /etc/resolv.conf"
check "nothing else leaves outside the tunnel" reaches_nothing "$guard"
in_guard ip link del wg0
check "the kill switch stays once the interface goes away" kill_switch
check "nothing leaves once the interface goes away" reaches_nothing "$guard"
logs=$(docker logs "$guard" 2>&1; docker inspect -f '{{json .State.Health}}' "$guard")
check "no key in a log or the health check's output" bash -c "! grep -qF -e '$private' <<<\"\$0\"" "$logs"
docker rm -fv "$guard" >/dev/null

echo "-- a restart writes one set of rules"
guarded -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e WG_ENDPOINT="$peer_address:51820"
healthy "$guard" || true
docker restart -t 2 "$guard" >/dev/null
check "healthy after a restart" healthy "$guard"
check "one set of rules after a restart" bash -c "[[ \$(docker exec $guard iptables -S OUTPUT | grep -c -- '-o lo -j ACCEPT') == 1 && \$(docker exec $guard ip6tables -S OUTPUT | grep -c -- '-o lo -j ACCEPT') == 1 ]]"
docker rm -fv "$guard" >/dev/null

echo "-- a network closed from its first moment, opened by the last rules it is handed"
rules=$(mktemp -d)
chmod 755 "$rules"
one_hop=(--sysctl net.ipv4.ip_default_ttl=1 -v "$rules/last:/etc/lemonfiber/last-rules:ro")
answering() {
    guarded "${one_hop[@]}" -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 \
        -e WG_PEER_PUBLIC_KEY="$peer_key" -e WG_ENDPOINT="$peer_address:51820"
}
printf '%s\n' 'iptables -t mangle -A POSTROUTING -j TTL --ttl-set 64' \
    'iptables -I OUTPUT 1 -d 127.0.0.11 -j DROP' > "$rules/last"
answering
check "healthy with the last rules in place" healthy "$guard"
check "the last rules are run in order" bash -c "docker exec $guard iptables -t mangle -S POSTROUTING | grep -q -- '-j TTL --ttl-set 64' && docker exec $guard iptables -S OUTPUT | sed -n 2p | grep -q -- '-d 127.0.0.11/32 -j DROP'"
check "the peer is reached through the opened network" bash -c "for _ in \$(seq 1 20); do docker exec $guard nc -z -w 1 10.99.0.1 9000 && exit 0; sleep 1; done; exit 1"
docker rm -fv "$guard" >/dev/null
for wrong in 'touch /tmp/ran' 'iptables -t mangle -A NOWHERE -j TTL --ttl-set 64'; do
    printf '%s\n' "$wrong" 'iptables -I OUTPUT 1 -d 127.0.0.11 -j DROP' > "$rules/last"
    answering
    check "never healthy after a last rule that is wrong: $wrong" never_healthy "$guard"
    check "the kill switch stands over IPv4 and IPv6 after it" kill_switch
    check "a packet out is refused after it" refuses_a_packet_out
    check "nothing after it is run" bash -c "! docker exec $guard test -e /tmp/ran && ! docker exec $guard test -e /config/wg_confs/wg0.conf"
    check "the rule is named" bash -c "docker logs $guard 2>&1 | grep -qF -- \"\$0\"" "$wrong"
    docker rm -fv "$guard" >/dev/null
done
for unreadable in empty directory; do
    rm -rf "$rules/last"
    if [[ "$unreadable" == empty ]]; then printf '\n  \n' > "$rules/last"; else mkdir "$rules/last"; fi
    answering
    check "never healthy where the last rules are: $unreadable" never_healthy "$guard"
    check "the kill switch stands over IPv4 and IPv6 where the last rules are: $unreadable" kill_switch
    check "a packet out is refused where the last rules are: $unreadable" refuses_a_packet_out
    check "the path is named where the last rules are: $unreadable" bash -c "docker logs $guard 2>&1 | grep -qF 'the last rules cannot be read: /etc/lemonfiber/last-rules'"
    docker rm -fv "$guard" >/dev/null
done
rm -rf "$rules/last"
printf '%s\n' 'iptables -t mangle -A POSTROUTING -j TTL --ttl-set 64' > "$rules/last"
answering
check "healthy with last rules that leave the engine's resolver alone" healthy "$guard"
check "the engine's resolver is refused by the last rules alone" bash -c "rules=\$(docker exec $guard iptables -S OUTPUT) && [[ \$rules == *'-P OUTPUT DROP'* && \$rules != *127.0.0.11* ]]"
docker rm -fv "$guard" >/dev/null
rm -rf "$rules"

echo "-- an endpoint by name is refused, with the cure"
guarded -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e WG_ENDPOINT=vpn.example.com:51820
check "healthy with the kill switch" healthy "$guard"
check "no configuration for a name" bash -c "! docker exec $guard test -e /config/wg_confs/wg0.conf"
check "the refusal names the cure" bash -c "docker logs $guard 2>&1 | grep -q 'look the name your provider gives up yourself and enter the address it answers with'"
check "nothing leaves for a name" reaches_nothing "$guard"
docker rm -fv "$guard" >/dev/null

echo "-- an IPv6 endpoint"
docker network create --ipv6 --subnet fd00:1f:ca6c::/64 "$net6" >/dev/null
docker network connect "$net6" "$outside"
docker run -d --name "$guard" --network "$net6" \
    --cap-drop ALL --cap-add NET_ADMIN --cap-add CHOWN --cap-add DAC_OVERRIDE \
    --cap-add FOWNER --cap-add SETGID --cap-add SETUID --cap-add KILL \
    --device /dev/net/tun --security-opt no-new-privileges:true \
    -e WG_PRIVATE_KEY="$private" -e WG_ADDRESS=10.99.0.2/32 -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e "WG_ENDPOINT=[fd00:1f:ca6c::99]:51820" "$image" >/dev/null
check "healthy with an IPv6 endpoint" healthy "$guard"
check "the IPv6 endpoint is written" bash -c "docker exec $guard grep -qx 'Endpoint = \[fd00:1f:ca6c::99\]:51820' /config/wg_confs/wg0.conf"
check "only WireGuard's own packets reach the IPv6 endpoint" bash -c "docker exec $guard ip6tables -S OUTPUT | grep -q -- '-d fd00:1f:ca6c::99/128 -p udp -m udp --dport 51820 -m mark --mark 0xca6c -j ACCEPT'"
check "nothing else leaves over IPv6" bash -c "! docker exec $guard nc -z -w 3 \$(docker inspect -f '{{(index .NetworkSettings.Networks \"$net6\").GlobalIPv6Address}}' $outside) 8080"
docker rm -fv "$guard" >/dev/null

echo "-- the tunnel fails to come up"
guarded -e WG_PRIVATE_KEY="$private" -e "WG_ADDRESS=10.99.0.2/32, 10.99.0.2/32" -e WG_PEER_PUBLIC_KEY="$peer_key" \
    -e WG_ENDPOINT="$peer_address:51820"
check "healthy with the kill switch while the tunnel failed" healthy "$guard"
check "no tunnel came up" bash -c "! docker exec $guard ip link show wg0 >/dev/null 2>&1"
check "nothing leaves once the tunnel failed" reaches_nothing "$guard"

exit "$failed"
