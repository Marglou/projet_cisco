#!/usr/bin/env bash
# Provisioning de Kali (attaquant côté WAN). Idempotent.
#  - eth1 dans le WAN du lab (IP fixe), sortie Internet par la passerelle du NAT Network
#  - routes vers les réseaux internes VIA pfSense : sans elles, VirtualBox ferait transiter
#    le trafic par la pile réseau de l'hôte et contournerait pfSense (limite L-01)
#  - NIC de gestion Vagrant : ni route par défaut ni DNS, verrouillée
# Variables : KALI_IP, WAN_GW, PF_WAN_IP, LAN_NET, DMZ_NET
set -euo pipefail
: "${KALI_IP:?}" "${WAN_GW:?}" "${PF_WAN_IP:?}" "${LAN_NET:?}" "${DMZ_NET:?}"

MGMT_IF=$(ip -o -4 addr show | awk 'index($4, "10.0.2.") == 1 {print $2; exit}')
WAN_IF=$(ip -o link show | awk -F': ' -v m="$MGMT_IF" '$2 != "lo" && $2 != m {print $2; exit}')
[ -n "$MGMT_IF" ] && [ -n "$WAN_IF" ] || { echo "Interfaces introuvables" >&2; exit 1; }

CON=lab-wan
grep -qx "$CON" <<<"$(nmcli -t -f NAME con show)" || nmcli con add type ethernet ifname "$WAN_IF" con-name "$CON" >/dev/null
nmcli con mod "$CON" \
  ipv4.method manual ipv4.addresses "$KALI_IP/24" ipv4.gateway "$WAN_GW" \
  ipv4.dns "1.1.1.1 9.9.9.9" \
  ipv4.routes "$LAN_NET $PF_WAN_IP, $DMZ_NET $PF_WAN_IP" \
  ipv6.method disabled
nmcli con up "$CON" >/dev/null

# NIC de gestion : pour les démarrages futurs, sans route par défaut ni DNS ;
# pour la session courante, suppression de la route (sans couper `vagrant ssh`).
MGMT_CON=$(nmcli -g GENERAL.CONNECTION device show "$MGMT_IF")
nmcli con mod "$MGMT_CON" ipv4.never-default yes ipv4.ignore-auto-dns yes
while ip route del default dev "$MGMT_IF" 2>/dev/null; do :; done

install -d -m 755 /etc/lab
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
}
EOF
cat > /etc/systemd/system/lab-mgmt-lockdown.service <<'EOF'
[Unit]
Description=Lab - verrouillage de la NIC de gestion Vagrant
After=network-pre.target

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

# Outils utilisés par les sondes et les scénarios
missing=()
for t in nmap curl jq; do command -v "$t" >/dev/null || missing+=("$t"); done
if [ "${#missing[@]}" -gt 0 ]; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq && apt-get install -y -qq "${missing[@]}" >/dev/null
fi

ip route get "$(echo "$LAN_NET" | cut -d/ -f1 | sed 's/\.0$/.10/')" | head -1
echo "kali.sh : OK ($WAN_IF=$KALI_IP, réseaux internes via $PF_WAN_IP)"
