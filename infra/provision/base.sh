#!/usr/bin/env bash
# Provisioning commun des VM Debian du lab. Idempotent : peut être rejoué (`vagrant provision`).
#   1. Route par défaut, DNS et NTP via pfSense : tout trafic inter-zones est filtré et inspecté.
#   2. Verrouillage de la NIC NAT de Vagrant (SDR-004) : elle ne sert qu'à `vagrant ssh`.
#   3. Durcissement de sshd.
#   4. Compte « admin » (vm-dmz uniquement), joignable seulement depuis le bastion.
#   5. Journal persistant (collecté par Alloy sur vm-dmz).
# Variables : LAB_GW, LAB_IF_ADDR, SSH_ALLOW, [ADMIN_PUBKEY_FILE]
set -euo pipefail
: "${LAB_GW:?}" "${LAB_IF_ADDR:?}" "${SSH_ALLOW:?}"

ZONE_IF=$(ip -o -4 addr show | awk -v a="${LAB_IF_ADDR}/" 'index($4, a) == 1 {print $2; exit}')
MGMT_IF=$(ip -o -4 addr show | awk 'index($4, "10.0.2.") == 1 {print $2; exit}')
if [ -z "$ZONE_IF" ] || [ -z "$MGMT_IF" ]; then
  echo "Interfaces introuvables (zone=$ZONE_IF, gestion=$MGMT_IF)" >&2
  exit 1
fi

install -d -m 755 /etc/lab
cat > /etc/lab/net.env <<EOF
LAB_GW=$LAB_GW
ZONE_IF=$ZONE_IF
MGMT_IF=$MGMT_IF
EOF

# --- 1. Routage via pfSense -------------------------------------------------
# Le DHCP de la NIC de gestion ne doit fournir ni route par défaut ni DNS.
install -d /etc/dhcp/dhclient-enter-hooks.d
cat > /etc/dhcp/dhclient-enter-hooks.d/lab-mgmt <<EOF
# NIC de gestion Vagrant : ni route par défaut ni DNS (SDR-004)
if [ "\$interface" = "$MGMT_IF" ]; then
  unset new_routers new_domain_name_servers new_domain_search new_domain_name
fi
EOF

cat > /usr/local/sbin/lab-routing <<'EOF'
#!/bin/sh
# Route par défaut et DNS via pfSense (rejoué à chaque démarrage)
. /etc/lab/net.env
while ip route del default dev "$MGMT_IF" 2>/dev/null; do :; done
ip route replace default via "$LAB_GW" dev "$ZONE_IF"
printf 'nameserver %s\n' "$LAB_GW" > /etc/resolv.conf
EOF
chmod 755 /usr/local/sbin/lab-routing

cat > /etc/systemd/system/lab-routing.service <<'EOF'
[Unit]
Description=Lab - route par defaut et DNS via pfSense
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lab-routing
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable lab-routing.service >/dev/null
systemctl restart lab-routing.service

# Horloge commune (corrélation des journaux) : NTP de pfSense
# La box debian/bookworm64 utilise chrony (pool Debian par défaut) ; d'autres images, timesyncd.
if [ -f /etc/chrony/chrony.conf ]; then
  sed -i -E 's/^(pool|server) /#lab# \1 /' /etc/chrony/chrony.conf   # plus de serveurs publics
  install -d /etc/chrony/sources.d
  printf 'server %s iburst\n' "$LAB_GW" > /etc/chrony/sources.d/lab.sources
  systemctl restart chrony 2>/dev/null || true
else
  install -d /etc/systemd/timesyncd.conf.d
  printf '[Time]\nNTP=%s\nFallbackNTP=\n' "$LAB_GW" > /etc/systemd/timesyncd.conf.d/lab.conf
  systemctl restart systemd-timesyncd 2>/dev/null || true
fi

# --- Paquets (sortie via pfSense : échoue si pfSense n'est pas prête) --------
export DEBIAN_FRONTEND=noninteractive
if ! command -v nft >/dev/null || ! command -v curl >/dev/null || ! command -v jq >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq nftables curl jq ca-certificates >/dev/null
fi

# --- 2. Verrouillage de la NIC de gestion (SDR-004) --------------------------
# Autorisé : SSH entrant depuis la passerelle NAT VirtualBox (vagrant ssh), DHCP. Rien d'autre.
# « add + delete + table » rend le chargement atomique et idempotent.
cat > /etc/lab/mgmt-lockdown.nft <<EOF
add table inet lab_mgmt
delete table inet lab_mgmt
table inet lab_mgmt {
  chain input {
    type filter hook input priority filter - 10; policy accept;
    iifname "$MGMT_IF" ct state established,related accept
    iifname "$MGMT_IF" ip saddr 10.0.2.2 tcp dport 22 accept
    iifname "$MGMT_IF" udp sport 67 udp dport 68 accept
    iifname "$MGMT_IF" counter drop
  }
  chain output {
    type filter hook output priority filter - 10; policy accept;
    oifname "$MGMT_IF" ct state established,related accept
    oifname "$MGMT_IF" udp sport 68 udp dport 67 accept
    oifname "$MGMT_IF" counter drop
  }
  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    iifname "$MGMT_IF" counter drop
    oifname "$MGMT_IF" counter drop
  }
}
EOF

cat > /etc/systemd/system/lab-mgmt-lockdown.service <<'EOF'
[Unit]
Description=Lab - verrouillage de la NIC de gestion Vagrant
After=network-pre.target
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/nft -f /etc/lab/mgmt-lockdown.nft
ExecStop=/usr/sbin/nft delete table inet lab_mgmt
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable lab-mgmt-lockdown.service >/dev/null
systemctl restart lab-mgmt-lockdown.service

# --- 3. Durcissement sshd ------------------------------------------------------
# 00- : lu avant toute autre directive (sshd retient la première valeur rencontrée)
cat > /etc/ssh/sshd_config.d/00-lab.conf <<EOF
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
MaxAuthTries 3
LoginGraceTime 30
AllowUsers $SSH_ALLOW
EOF
sshd -t
systemctl reload ssh

# --- 4. Compte d'administration (vm-dmz) --------------------------------------
if [ -n "${ADMIN_PUBKEY_FILE:-}" ]; then
  id admin >/dev/null 2>&1 || useradd -m -s /bin/bash admin
  install -d -m 700 -o admin -g admin /home/admin/.ssh
  install -m 600 -o admin -g admin "$ADMIN_PUBKEY_FILE" /home/admin/.ssh/authorized_keys
  echo 'admin ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/lab-admin
  chmod 440 /etc/sudoers.d/lab-admin
fi

# --- 5. Journal persistant ------------------------------------------------------
if [ ! -d /var/log/journal ]; then
  install -d /var/log/journal
  systemd-tmpfiles --create --prefix /var/log/journal
  systemctl restart systemd-journald
fi

echo "base.sh : OK (zone=$ZONE_IF via $LAB_GW, gestion=$MGMT_IF verrouillée)"
