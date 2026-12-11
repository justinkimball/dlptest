FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

RUN apt-get update && export DEBIAN_FRONTEND=noninteractive \
 && apt-get install -y --no-install-recommends \
      strongswan-charon strongswan-swanctl \
      libcharon-extra-plugins libstrongswan-extra-plugins \
      iproute2 iptables dnsmasq gettext-base \
      tcpdump iputils-ping dnsutils curl python3 \
 && rm -rf /var/lib/apt/lists/*

# Userspace IPsec (ESP over UDP 4500 via a TUN device named ipsec0).
# Codespaces containers can't count on kernel XFRM, so use kernel-libipsec.
RUN sed -i 's/load = no/load = yes/' /etc/strongswan.d/charon/kernel-libipsec.conf || \
    printf 'kernel-libipsec {\n  load = yes\n}\n' > /etc/strongswan.d/charon/kernel-libipsec.conf

# Don't let charon install routes for *every* local subnet; we only want the TS routes.
RUN printf 'charon {\n  install_virtual_ip = no\n  install_routes = yes\n}\n' \
      > /etc/strongswan.d/zz-codespace.conf

COPY swanctl-zscaler.conf.tmpl /etc/swanctl/zscaler.conf.tmpl
