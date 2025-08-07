#!/bin/sh
set -e

XRAY_CONF=${XRAY_CONF:-/etc/xray/config.json}
XRAY_BIN=${XRAY_BIN:-/usr/local/bin/xray}
PROXY_PORT=${PROXY_PORT:-10085}

# start xray-core in background
$XRAY_BIN run -config "$XRAY_CONF" &
XRAY_PID=$!

# wait for xray to initialize
sleep 2

# route all container traffic through xray using tproxy
ip rule add fwmark 1 table 100
ip route add local 0.0.0.0/0 dev lo table 100

iptables -t mangle -N XRAY 2>/dev/null || true
iptables -t mangle -F XRAY
iptables -t mangle -A XRAY -d 127.0.0.0/8 -j RETURN
iptables -t mangle -A XRAY -d 10.0.0.0/8 -j RETURN
iptables -t mangle -A XRAY -d 172.16.0.0/12 -j RETURN
iptables -t mangle -A XRAY -d 192.168.0.0/16 -j RETURN
# allow bypass for remote server or other destinations
if [ -n "$XRAY_BYPASS" ]; then
  for ip in $XRAY_BYPASS; do
    iptables -t mangle -A XRAY -d "$ip" -j RETURN
  done
fi
iptables -t mangle -A XRAY -p tcp -j TPROXY --on-port $PROXY_PORT --tproxy-mark 1
iptables -t mangle -A XRAY -p udp -j TPROXY --on-port $PROXY_PORT --tproxy-mark 1
iptables -t mangle -A OUTPUT -p tcp -j XRAY
iptables -t mangle -A OUTPUT -p udp -j XRAY
iptables -t mangle -A PREROUTING -p tcp -j XRAY
iptables -t mangle -A PREROUTING -p udp -j XRAY

# run cloudflared directly, traffic captured by tproxy rules
cloudflared tunnel --protocol quic $CLOUDFLARED_OPTS &
CLOUDFLARED_PID=$!

wait $XRAY_PID $CLOUDFLARED_PID
