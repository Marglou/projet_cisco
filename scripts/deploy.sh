#!/usr/bin/env bash
# deploy.sh — déploie ou redéploie les services du lab (vm-lan puis vm-dmz). Idempotent.
# Prérequis : pfSense configurée, `vagrant up` effectué, secrets générés.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
require_cmd vagrant ssh rsync
require_secrets
ssh_config_refresh
if ! { vm_available vm-lan && vm_available vm-dmz; }; then die "vm-lan et vm-dmz doivent être démarrées (vagrant up)"; fi
START=$(date +%s)

log "1/7 Synchronisation des configurations versionnées (chaque VM ne reçoit que sa zone)"
(cd "$LAB_ROOT" && vagrant rsync vm-lan vm-dmz >/dev/null)

log "2/7 Distribution des secrets (moindre connaissance : la DMZ n'a aucun secret du LAN)"
push_file vm-lan "$SECRETS_DIR/lan.env" /opt/lab/lan/.env 600
push_file vm-lan "$SECRETS_DIR/admin_ed25519.pub" /opt/lab/lan/secrets/admin_ed25519.pub 644
push_file vm-dmz "$SECRETS_DIR/dmz.env" /opt/lab/dmz/.env 600

log "3/7 Certificat TLS de Nginx (généré sur vm-dmz : la clé privée ne quitte jamais la VM)"
run_remote vm-dmz "$LAB_ROOT/scripts/remote/dmz-tls.sh"

log "4/7 Pile LAN (MariaDB, bastion, Loki, Alloy, Grafana)"
vssh vm-lan 'cd /opt/lab/lan && sudo docker compose up -d --build --wait --remove-orphans' 2>&1 | tail -n 15

log "5/7 Pile DMZ (DVWA, Nginx, Alloy)"
vssh vm-dmz 'cd /opt/lab/dmz && sudo docker compose up -d --wait --remove-orphans' 2>&1 | tail -n 10

log "6/7 Base DVWA"
tables=$(run_remote vm-lan "$LAB_ROOT/scripts/remote/lan-dvwa-db-state.sh" | tr -dc '0-9')
if [ "${tables:-0}" -gt 0 ]; then
  log "    déjà initialisée ($tables table(s)) : rien à faire"
else
  run_remote vm-dmz "$LAB_ROOT/scripts/remote/dmz-dvwa-init.sh"
fi

log "7/7 Inventaire des versions déployées"
"$LAB_ROOT/scripts/record-versions.sh" >/dev/null

log "Déploiement terminé en $(( $(date +%s) - START )) s — prochaine étape : ./scripts/validate.sh"
