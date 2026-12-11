#!/usr/bin/env bash
# Brings up the IPsec tunnel to Zscaler and a tiny "partner" app + DNS
# inside the Codespace. Safe to re-run.
set -euo pipefail

: "${EXTRANET_IP:=10.250.0.1}"
: "${EXTRANET_SUBNET:=10.250.0.0/24}"
: "${EXTRANET_DOMAIN:=extranet.lab}"
export EXTRANET_IP EXTRANET_SUBNET EXTRANET_DOMAIN

missing=()
for v in ZS_PSK ZS_LOCAL_ID ZS_PEER_PRIMARY ZS_REMOTE_TS; do
  [[ -n "${!v:-}" ]] || missing+=("$v")
done
if (( ${#missing[@]} )); then
  echo "!! Missing Codespaces secrets: ${missing[*]} - tunnel not started." >&2
  exit 0   # don't fail the whole Codespace start
fi

# Guard rail: a 0.0.0.0/0 remote selector would route the Codespace's own
# control traffic into the tunnel and cut off your session.
if [[ "$ZS_REMOTE_TS" == *"0.0.0.0/0"* ]]; then
  echo "!! ZS_REMOTE_TS must not be 0.0.0.0/0 in a Codespace. Use the specific Zscaler-side range(s)." >&2
  exit 1
fi

echo "==> Extranet address ${EXTRANET_IP} on lo"
ip addr show dev lo | grep -q " ${EXTRANET_IP}/" || ip addr add "${EXTRANET_IP}/32" dev lo

echo "==> Rendering swanctl config"
install -d -m 700 /etc/swanctl/conf.d
envsubst < /etc/swanctl/zscaler.conf.tmpl > /etc/swanctl/conf.d/zscaler.conf
chmod 600 /etc/swanctl/conf.d/zscaler.conf

echo "==> Starting charon"
if ! pgrep -x charon >/dev/null; then
  nohup /usr/lib/ipsec/charon > /var/log/charon.log 2>&1 &
  for _ in $(seq 1 30); do [[ -S /var/run/charon.vici ]] && break; sleep 0.5; done
fi
swanctl --load-all

# Clamp MSS for traffic going through the userspace tunnel (avoids PMTU stalls)
iptables -t mangle -C POSTROUTING -o ipsec0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 2>/dev/null \
  || iptables -t mangle -A POSTROUTING -o ipsec0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 || true

echo "==> Initiating tunnel"
swanctl --initiate --child extranet --timeout 30 || echo "!! initiate failed - see /var/log/charon.log"

echo "==> DNS for ${EXTRANET_DOMAIN} on ${EXTRANET_IP}:53"
pkill -f "dnsmasq.*extranet" 2>/dev/null || true
dnsmasq --conf-file=/dev/null --pid-file=/run/dnsmasq-extranet.pid \
  --listen-address="${EXTRANET_IP}" --bind-interfaces --no-resolv --no-hosts \
  --local="/${EXTRANET_DOMAIN}/" \
  --host-record="app.${EXTRANET_DOMAIN},${EXTRANET_IP}" \
  --log-facility=/var/log/dnsmasq-extranet.log

echo "==> Demo app on http://${EXTRANET_IP}:8080"
pkill -f "http.server 8080" 2>/dev/null || true
mkdir -p /srv/extranet && echo "<h1>Hello from the Codespace extranet</h1>" > /srv/extranet/index.html
nohup python3 -m http.server 8080 --bind "${EXTRANET_IP}" --directory /srv/extranet \
  > /var/log/extranet-app.log 2>&1 &

echo
swanctl --list-sas || true
echo "Logs: /var/log/charon.log  /var/log/dnsmasq-extranet.log"
bash "$(dirname "$0")/zpa-access.sh"
