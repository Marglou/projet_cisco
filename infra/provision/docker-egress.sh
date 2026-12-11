#!/usr/bin/env bash
# Filtrage de sortie des conteneurs (défense en profondeur, couche hôte) — SEC-06.
# pfSense ne distingue pas les conteneurs d'une même VM (ils sortent tous avec l'IP de la VM) :
# c'est l'hôte qui restreint chaque conteneur à ses seuls flux justifiés.
# Liste blanche : /etc/lab/egress.allow (copiée depuis infra/provision/egress/<vm>.allow).
# Idempotent ; réappliqué à chaque (re)démarrage de Docker.
set -euo pipefail

install -d -m 755 /etc/lab
if [ -f /tmp/lab-egress.allow ]; then
  install -m 644 /tmp/lab-egress.allow /etc/lab/egress.allow
fi
[ -f /etc/lab/egress.allow ] || { echo "/etc/lab/egress.allow absent" >&2; exit 1; }

cat > /usr/local/sbin/lab-docker-egress <<'EOF'
#!/bin/sh
# Construit les chaînes LAB-EGRESS (FORWARD, via DOCKER-USER) et LAB-EGRESS-IN (INPUT).
set -eu
ALLOW=/etc/lab/egress.allow
NETS=172.30.0.0/16   # sous-réseaux Compose du lab (figés dans les fichiers compose)

# Conteneurs -> extérieur : liste blanche stricte
iptables -N LAB-EGRESS 2>/dev/null || iptables -F LAB-EGRESS
iptables -C DOCKER-USER -j LAB-EGRESS 2>/dev/null || iptables -I DOCKER-USER 1 -j LAB-EGRESS
iptables -A LAB-EGRESS -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A LAB-EGRESS ! -s "$NETS" -j RETURN     # trafic entrant vers les ports publiés
iptables -A LAB-EGRESS -d "$NETS" -j RETURN       # trafic interne aux réseaux Compose
grep -Ev '^[[:space:]]*(#|$)' "$ALLOW" | while read -r src dst proto port _; do
  iptables -A LAB-EGRESS -s "$src" -d "$dst" -p "$proto" --dport "$port" -j RETURN
done
iptables -A LAB-EGRESS -m limit --limit 20/min -j LOG --log-prefix "LAB-EGRESS-DROP "
iptables -A LAB-EGRESS -j DROP

# Conteneurs -> l'hôte lui-même (sshd, etc.) : interdit
iptables -N LAB-EGRESS-IN 2>/dev/null || iptables -F LAB-EGRESS-IN
iptables -C INPUT -j LAB-EGRESS-IN 2>/dev/null || iptables -I INPUT 1 -j LAB-EGRESS-IN
iptables -A LAB-EGRESS-IN -s "$NETS" -m conntrack --ctstate NEW -m limit --limit 20/min -j LOG --log-prefix "LAB-EGRESS-DROP "
iptables -A LAB-EGRESS-IN -s "$NETS" -m conntrack --ctstate NEW -j DROP
EOF
chmod 755 /usr/local/sbin/lab-docker-egress

cat > /etc/systemd/system/lab-docker-egress.service <<'EOF'
[Unit]
Description=Lab - filtrage de sortie des conteneurs
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lab-docker-egress
RemainAfterExit=yes

[Install]
WantedBy=docker.service multi-user.target
EOF
systemctl daemon-reload
systemctl enable lab-docker-egress.service >/dev/null
systemctl restart lab-docker-egress.service
iptables -S LAB-EGRESS
