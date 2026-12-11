#!/usr/bin/env bash
# Codespace -> ZPA apps over the extranet tunnel.
# Split DNS: only ZPA_DOMAINS go to Zscaler's DNS forwarder (through the tunnel);
# everything else keeps using the Codespace's normal resolver.
set -euo pipefail
: "${EXTRANET_IP:=10.250.0.1}"

if [[ -z "${ZS_DNS_FORWARDER:-}" || -z "${ZPA_DOMAINS:-}" ]]; then
  echo "ZS_DNS_FORWARDER / ZPA_DOMAINS not set - skipping ZPA access setup."
  exit 0
fi

# Remember the Codespace's original resolvers (once)
[[ -f /etc/resolv.conf.codespace ]] || cp /etc/resolv.conf /etc/resolv.conf.codespace
mapfile -t UPSTREAMS < <(awk '/^nameserver/ && $2 != "127.0.0.1" {print $2}' /etc/resolv.conf.codespace)
if (( ${#UPSTREAMS[@]} == 0 )); then
  echo "!! No original nameserver found in /etc/resolv.conf.codespace" >&2; exit 1
fi

# Make sure tunnel routes use the extranet address as source, so replies come back via IPsec
if ip link show ipsec0 >/dev/null 2>&1; then
  for ts in ${ZS_REMOTE_TS//,/ }; do
    ip route replace "$ts" dev ipsec0 src "$EXTRANET_IP" table 220
  done
fi

# Split-DNS resolver on 127.0.0.1
args=()
for d in ${ZPA_DOMAINS//,/ }; do
  args+=("--server=/${d}/${ZS_DNS_FORWARDER}@${EXTRANET_IP}")   # query sourced from 10.250.0.1 -> goes through tunnel
done
for u in "${UPSTREAMS[@]}"; do args+=("--server=${u}"); done

[[ -f /run/dnsmasq-split.pid ]] && kill "$(cat /run/dnsmasq-split.pid)" 2>/dev/null || true
dnsmasq --conf-file=/dev/null --pid-file=/run/dnsmasq-split.pid \
  --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts \
  --cache-size=500 --log-queries --log-facility=/var/log/dnsmasq-split.log \
  "${args[@]}"

# Point the Codespace at it (keep search/options lines)
{ echo "nameserver 127.0.0.1"; grep -E '^(search|options)' /etc/resolv.conf.codespace || true; } > /etc/resolv.conf

# Sanity check: is the forwarder reachable through the tunnel?
route_info="$(ip route get "$ZS_DNS_FORWARDER" 2>/dev/null || true)"
if grep -q "dev ipsec0" <<<"$route_info"; then
  echo "==> DNS forwarder ${ZS_DNS_FORWARDER} routes via ipsec0: OK"
else
  echo "!! ${ZS_DNS_FORWARDER} does NOT route via ipsec0. Is the tunnel up, and is it inside ZS_REMOTE_TS (${ZS_REMOTE_TS:-unset})?" >&2
fi
echo "==> Split DNS active for: ${ZPA_DOMAINS}   (log: /var/log/dnsmasq-split.log)"
echo "    Undo: sudo cp /etc/resolv.conf.codespace /etc/resolv.conf"
