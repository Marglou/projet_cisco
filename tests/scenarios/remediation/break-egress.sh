# shellcheck shell=bash
# RÉGRESSION volontaire (SEC-06), sur vm-dmz (root) — lab isolé uniquement.
# Simule un incident réaliste : la liste blanche de sortie est effacée (flush iptables manuel, ou
# Docker redémarré sans que le service de filtrage ne se rejoue). Les chaînes restent branchées
# mais vides -> plus aucune restriction, les conteneurs sortent librement.
# Réversible : `fix-egress.sh` rejoue le service versionné. Ne modifie aucun fichier du dépôt.
set -eu
iptables -F LAB-EGRESS    2>/dev/null || true
iptables -F LAB-EGRESS-IN 2>/dev/null || true
printf 'BREAK=done regles_LAB-EGRESS=%s\n' "$(iptables -S LAB-EGRESS 2>/dev/null | grep -c -- '-A ' || echo 0)"
