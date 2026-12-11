#!/usr/bin/env bash
# rebuild.sh — reconstruction complète des VM Linux depuis les boxes, redéploiement, revalidation,
# puis comparaison avec la validation précédente (REP-01 / TEST-05).
# pfSense n'est pas détruite (installation manuelle MI-01) : sa configuration est vérifiée par
# `tools/pfsense_config.py check` et éprouvée par les sondes de validate.sh.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
require_cmd vagrant

PREV=$(cat "$STATE_DIR/last-run" 2>/dev/null || true)
[ -n "$PREV" ] && [ -f "$PREV/results.tsv" ] || warn "Pas de validation précédente : la comparaison sera impossible"
T0=$(date +%s)

log "1/4 Destruction des VM Linux"
(cd "$LAB_ROOT" && vagrant destroy -f vm-dmz vm-lan kali)
log "2/4 Recréation et provisioning"
(cd "$LAB_ROOT" && vagrant up vm-lan vm-dmz kali)
T1=$(date +%s)
log "3/4 Déploiement"
"$LAB_ROOT/scripts/deploy.sh"
T2=$(date +%s)
log "4/4 Validation"
"$LAB_ROOT/scripts/validate.sh" || true
T3=$(date +%s)
NEW=$(cat "$STATE_DIR/last-run")

{
  echo "# Reconstruction — $(basename "$NEW")"
  echo
  echo "| Étape | Durée |"
  echo "|---|---|"
  echo "| destroy + up (provisioning) | $((T1 - T0)) s |"
  echo "| deploy | $((T2 - T1)) s |"
  echo "| validate | $((T3 - T2)) s |"
  echo "| **total** | **$((T3 - T0)) s** |"
  echo
  if [ -n "$PREV" ] && [ -f "$PREV/results.tsv" ]; then
    echo "## Comparaison avec $(basename "$PREV")"
    echo
    # clé = ID + description (un ID peut regrouper plusieurs vérifications)
    diff_out=$(join -t$'\t' -a1 -a2 -e ABSENT -o 0,1.2,2.2 \
      <(awk -F'\t' '$3!="INFO" {print $1" "$4"\t"$3}' "$PREV/results.tsv" | sort) \
      <(awk -F'\t' '$3!="INFO" {print $1" "$4"\t"$3}' "$NEW/results.tsv" | sort) \
      | awk -F'\t' '$2 != $3 {printf "| %s | %s | %s |\n", $1, $2, $3}')
    if [ -z "$diff_out" ]; then
      echo "**Résultats identiques** : les contrôles reviennent à l'identique après reconstruction (REP-01 : PASS)."
    else
      echo "Écarts (REP-01 : FAIL tant qu'ils ne sont pas expliqués) :"
      echo
      echo "| Vérification | Avant | Après |"
      echo "|---|---|---|"
      echo "$diff_out"
    fi
  fi
} | tee "$NEW/rebuild.md"
