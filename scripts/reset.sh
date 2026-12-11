#!/usr/bin/env bash
# reset.sh — retour à un état connu, sans reconstruire les VM.
#   défaut : conteneurs recréés, base DVWA réinitialisée (volume MariaDB détruit puis recréé)
#   --full : en plus, journaux et Grafana remis à zéro (volumes Loki, Grafana, Alloy, Nginx)
#   --replay sN : rejoue ensuite le scénario N (s1, s2, s3) pour comparer au run précédent
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

FULL=0
REPLAY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1 ;;
    --replay) REPLAY=${2:?scénario attendu} ; shift ;;
    *) die "option inconnue : $1" ;;
  esac
  shift
done

ssh_config_refresh
if ! { vm_available vm-lan && vm_available vm-dmz; }; then die "vm-lan et vm-dmz doivent être démarrées"; fi

if [ "$FULL" -eq 1 ]; then
  log "Reset complet : suppression de tous les conteneurs et volumes (journaux compris)"
  vssh vm-dmz 'cd /opt/lab/dmz && sudo docker compose down -v --remove-orphans'
  vssh vm-lan 'cd /opt/lab/lan && sudo docker compose down -v --remove-orphans'
else
  log "Reset applicatif : conteneurs DMZ recréés, base MariaDB réinitialisée, journaux conservés"
  vssh vm-dmz 'cd /opt/lab/dmz && sudo docker compose down --remove-orphans'
  # Le volume d'audit est conservé : il est monté par Alloy (et sert de trace du reset lui-même)
  vssh vm-lan 'cd /opt/lab/lan && sudo docker compose rm -sf mariadb && sudo docker volume rm lab-lan_mariadb-data'
fi

"$LAB_ROOT/scripts/deploy.sh"

warn "Si Suricata tourne en mode legacy (blocage d'hôtes) : vider Services > Suricata > Blocks (voir RUNBOOK)"

if [ -n "$REPLAY" ]; then
  matches=("$LAB_ROOT"/tests/scenarios/"$REPLAY"-*.sh)
  script=${matches[0]}
  [ -f "$script" ] || die "scénario introuvable : $REPLAY"
  log "Replay : $(basename "$script")"
  "$script"
fi
