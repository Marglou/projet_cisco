#!/usr/bin/env bash
# S1 — Segmentation (scénario commun 1). Prouve le cloisonnement WAN / DMZ / LAN :
# depuis Kali et depuis la DMZ, les flux interdits sont coupés et tracés.
# Rejoue les sondes de segmentation puis vérifie les traces de blocage dans Loki.
#
# Usage : ./tests/scenarios/s1-segmentation.sh
# Sortie : evidence/scenarios/s1/<horodatage>/{report.md,results.tsv,raw.log}
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib.sh"
require_cmd vagrant ssh curl jq
require_secrets

RUN_ID=$(date +%Y%m%d-%H%M%S)
OUT="$LAB_ROOT/evidence/scenarios/s1/$RUN_ID"
mkdir -p "$OUT" "$STATE_DIR"
RAW="$OUT/raw.log"; RESULTS="$OUT/results.tsv"; REPORT="$OUT/report.md"
NONCE="s1-$RUN_ID-$RANDOM"
: > "$RESULTS"
record() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}" >> "$RESULTS"; }

ssh_config_refresh
START=$(date +%s)

# --- Actions : les sondes de segmentation (Kali côté WAN, puis la DMZ) ------------------------------
# On ne garde que les tests de cloisonnement : accès WAN (01/02), DMZ (03) et sortie conteneur (08).
run_segment() { # HÔTE SONDE
  local host=$1 probe=$2
  if ! vm_available "$host"; then record "PROBE-$host" "-" FAIL "Sonde $(basename "$probe")" "VM indisponible"; return; fi
  log "S1 — sonde $(basename "$probe") sur $host"
  # shellcheck disable=SC2094
  run_probe "$host" "$probe" "$NONCE" 2>>"$RAW" | tee -a "$RAW" \
    | grep -E '^RESULT\|TEST-0[1238]' | cut -d'|' -f2- | tr '|' '\t' >> "$RESULTS" || true
}
run_segment kali   "$LAB_ROOT/tests/probes/from-wan.sh"
run_segment vm-dmz "$LAB_ROOT/tests/probes/from-dmz.sh"

# --- Traces : les tentatives interdites laissent une preuve exploitable -----------------------------
log "S1 — vérification des traces de blocage dans Loki (jusqu'à 90 s)"
re() { printf '%s' "${1//./\\.}"; }
declare -A Q=(
  [S1-T1]="{app=\"filterlog\", ingest=\"syslog\"} |= \",block,\" |~ \`,$(re "$VM_DMZ_IP"),$(re "$VM_LAN_IP"),[0-9]+,2222,\`"
  [S1-T2]='{app="host-firewall", ingest="dmz-push"} |= "LAB-EGRESS-DROP"'
)
declare -A D=(
  [S1-T1]="OBS-01|pfSense a tracé le rebond DMZ -> LAN:2222 (filterlog)"
  [S1-T2]="OBS-01|L'hôte vm-dmz a tracé les sorties de conteneur rejetées (LAB-EGRESS-DROP)"
)
declare -A FOUND=()
deadline=$(( $(date +%s) + 90 ))
while :; do
  for id in "${!Q[@]}"; do
    [ -n "${FOUND[$id]:-}" ] && continue
    n=$(loki_count "${Q[$id]}" 900); [ "${n:-0}" -gt 0 ] && FOUND[$id]=$n
  done
  [ "${#FOUND[@]}" -eq "${#Q[@]}" ] && break
  [ "$(date +%s)" -ge "$deadline" ] && break
  sleep 10
done
for id in $(printf '%s\n' "${!Q[@]}" | sort); do
  IFS='|' read -r req desc <<<"${D[$id]}"
  if [ -n "${FOUND[$id]:-}" ]; then record "$id" "$req" PASS "$desc" "${FOUND[$id]} ligne(s)"
  else record "$id" "$req" FAIL "$desc" "aucune ligne : ${Q[$id]}"; fi
done

# --- Rapport ----------------------------------------------------------------------------------------
pass=$(awk -F'\t' '$3=="PASS"' "$RESULTS" | wc -l)
fail=$(awk -F'\t' '$3=="FAIL"' "$RESULTS" | wc -l)
{
  echo "# Scénario S1 — Segmentation ($RUN_ID)"
  echo
  echo "- Version du dépôt : \`$(git_rev)\` — durée : $(( $(date +%s) - START )) s — nonce : \`$NONCE\`"
  echo "- Bilan : **$pass PASS / $fail FAIL**"
  echo
  echo "## Récit"
  echo "- **Depuis Kali (WAN)** : seuls 80/443 de l'IP WAN répondent ; LAN, poste admin et interface"
  echo "  d'administration de pfSense sont injoignables (SEC-01, SEC-02)."
  echo "- **Depuis la DMZ** : MariaDB et le relais de journaux sont autorisés, tout rebond vers le LAN"
  echo "  ou l'administration est coupé (SEC-03) ; un conteneur ne sort que vers sa liste blanche (SEC-06)."
  echo "- **Deux couches** : pfSense arrête le trafic inter-zones (filterlog) ; l'hôte arrête les sorties"
  echo "  de conteneur (LAB-EGRESS-DROP). Certaines tentatives n'apparaissent pas dans filterlog car"
  echo "  coupées en amont par l'hôte (SDR-005) — à commenter dans l'analyse."
  echo
  echo "| Test | Exigence | Statut | Vérification | Détail |"
  echo "|---|---|---|---|---|"
  sort -t$'\t' -k1,1V "$RESULTS" | awk -F'\t' '{gsub(/\|/,"\\|"); printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5}'
} > "$REPORT"
echo "$OUT" > "$STATE_DIR/last-s1"

echo
awk -F'\t' '$3!="INFO"{printf "  %-5s %-10s %-8s %s\n", $3, $1, $2, $4}' "$RESULTS" | sort -k2,2V \
  | sed -e 's/^  PASS/  \x1b[32mPASS\x1b[0m/' -e 's/^  FAIL/  \x1b[31mFAIL\x1b[0m/'
echo
log "S1 : $pass PASS / $fail FAIL — rapport : ${REPORT#"$LAB_ROOT"/}"
[ "$fail" -eq 0 ]
