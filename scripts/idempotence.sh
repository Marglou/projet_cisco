#!/usr/bin/env bash
# idempotence.sh — la seconde exécution des scripts ne doit rien changer (critère §7 du sujet).
#   1. deploy.sh rejoué  : mêmes conteneurs (mêmes ID), base DVWA non réinitialisée
#   2. provisioning rejoué : règles nftables / iptables identiques
# Sortie : evidence/runs/idempotence-<horodatage>.md
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
ssh_config_refresh
OUT="$LAB_ROOT/evidence/runs/idempotence-$(date +%Y%m%d-%H%M%S).md"
mkdir -p "$(dirname "$OUT")"

containers() {
  local vm
  for vm in vm-lan vm-dmz; do
    vssh "$vm" "sudo docker ps --format '$vm {{.Names}} {{.ID}}'"
  done | sort
}
firewall() {
  local vm
  for vm in vm-lan vm-dmz; do
    vssh "$vm" "sudo nft list table inet lab_mgmt; sudo iptables -S LAB-EGRESS; sudo iptables -S LAB-EGRESS-IN" | sed "s/^/$vm /"
  done | grep -v 'counter packets' | sed -E 's/counter packets [0-9]+ bytes [0-9]+//'
}

c1=$(containers)
log "Deploy n°2"
deploy_log=$("$LAB_ROOT/scripts/deploy.sh" 2>&1)
c2=$(containers)
f1=$(firewall)
log "Provisioning n°2 (vagrant provision)"
(cd "$LAB_ROOT" && vagrant provision vm-lan vm-dmz >/dev/null)
f2=$(firewall)

status() { if [ "$1" = "$2" ]; then echo PASS; else echo FAIL; fi; }
s_cont=$(status "$c1" "$c2")
s_db=$(grep -q "déjà initialisée" <<<"$deploy_log" && echo PASS || echo FAIL)
s_fw=$(status "$f1" "$f2")
{
  echo "# Analyse d'idempotence — $(date -Iseconds) — dépôt \`$(git_rev)\`"
  echo
  echo "| Vérification | Statut |"
  echo "|---|---|"
  echo "| deploy.sh rejoué : aucun conteneur recréé (ID identiques) | $s_cont |"
  echo "| deploy.sh rejoué : base DVWA conservée (pas de réinitialisation) | $s_db |"
  echo "| provisioning rejoué : règles nftables / iptables identiques | $s_fw |"
  echo
  echo "## Limites identifiées"
  echo "- \`vagrant provision\` réexécute apt et redémarre des services : idempotent dans le résultat, pas dans les actions."
  echo "- Le certificat TLS n'est régénéré que s'il est absent : son empreinte change après un \`rebuild\`."
  if [ "$s_cont" = FAIL ]; then
    echo
    echo "## Conteneurs avant / après"
    echo '```'
    diff <(echo "$c1") <(echo "$c2") || true
    echo '```'
  fi
} | tee "$OUT"
