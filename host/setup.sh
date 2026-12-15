#!/usr/bin/env bash
# Idempotent host bootstrap for the homeserver (Ubuntu LTS). Run: sudo ./host/setup.sh
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
USER_NAME=${SUDO_USER:-balssh}
export DEBIAN_FRONTEND=noninteractive
. /etc/os-release

echo "==> base packages"
apt-get update -q
apt-get install -y -q ca-certificates curl gnupg unattended-upgrades git

echo "==> unattended security upgrades"
cat >/etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

echo "==> docker engine (official repo)"
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
rm -f /etc/apt/sources.list.d/docker.list*
cat >/etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${VERSION_CODENAME}
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
apt-get update -q
apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
usermod -aG docker "$USER_NAME"
systemctl enable --now docker

echo "==> tailscale"
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
systemctl enable --now tailscaled
# Allow advertising the LAN as a subnet route to the tailnet.
cat >/etc/sysctl.d/99-tailscale.conf <<'EOF'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
sysctl -q --system

echo "==> DNS: free port 53 for AdGuard, resolve the host itself via public DNS"
# The host must not depend on its own AdGuard (chicken-and-egg when containers are down).
mkdir -p /etc/systemd/resolved.conf.d
cat >/etc/systemd/resolved.conf.d/homeserver.conf <<'EOF'
[Resolve]
DNSStubListener=no
DNS=1.1.1.1 9.9.9.9
Domains=~.
EOF
ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
systemctl restart systemd-resolved

echo "==> ssh: keys only"
cat >/etc/ssh/sshd_config.d/10-homeserver.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sshd -t
systemctl reload ssh

echo "==> data directories"
# Pre-create dirs for containers that run as the user (not root) so Docker doesn't create them root-owned.
install -d -o "$USER_NAME" -g "$USER_NAME" /srv/appdata /srv/appdata/jellyfin/{config,cache} /srv/appdata/maintainerr /srv/appdata/seerr \
  /srv/data/torrents/{movies,tv} /srv/data/media/{movies,tv}

echo "==> done. render GID for .env: $(getent group render | cut -d: -f3)"
echo "    next: sudo tailscale up --ssh --advertise-routes=192.168.0.0/24 --accept-dns=false"
