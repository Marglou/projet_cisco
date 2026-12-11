# shellcheck shell=bash
# REMÉDIATION (SEC-06), sur vm-dmz (root). Rejoue le dispositif VERSIONNÉ : le service systemd
# lab-docker-egress reconstruit les chaînes LAB-EGRESS / LAB-EGRESS-IN depuis /etc/lab/egress.allow.
# C'est la correction « par le dépôt » (idempotente), pas un bricolage iptables à la main.
set -eu
systemctl restart lab-docker-egress.service
printf 'FIX=done regles_LAB-EGRESS=%s\n' "$(iptables -S LAB-EGRESS 2>/dev/null | grep -c -- '-A ' || echo 0)"
