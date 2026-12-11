#!/usr/bin/env bash
# Boucle de remédiation rejouable sur le filtrage de sortie des conteneurs (SEC-06) :
# TEST (état sain) -> ÉCART (régression injectée) -> PREUVE -> CORRECTION -> RETEST -> NON-RÉGRESSION.
# Tout se passe sur vm-dmz, dans le lab isolé. Le filtrage est TOUJOURS rétabli en sortie (trap).
#
# Usage : ./tests/scenarios/remediation-egress.sh
# Sortie : evidence/scenarios/remediation/<horodatage>/{report.md,results.tsv,raw.log}
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib.sh"
require_cmd vagrant ssh jq
require_secrets

RUN_ID=$(date +%Y%m%d-%H%M%S)
OUT="$LAB_ROOT/evidence/scenarios/remediation/$RUN_ID"
mkdir -p "$OUT" "$STATE_DIR"
RAW="$OUT/raw.log"; RESULTS="$OUT/results.tsv"; REPORT="$OUT/report.md"
: > "$RESULTS"
record() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}" >> "$RESULTS"; }

ssh_config_refresh
vm_available vm-dmz || die "VM vm-dmz indisponible (vagrant up vm-dmz)"
RDIR="$LAB_ROOT/tests/scenarios/remediation"

step() { # SCRIPT -> exécute sur vm-dmz, journalise, renvoie la sortie
  local out; out=$(run_remote vm-dmz "$RDIR/$1" 2>>"$RAW"); printf '%s\n' "$out" | tee -a "$RAW"
}
egress_state() { step egress-probe.sh | sed -n "s/^$1=//p" | tail -1; }

# Garde-fou : quoi qu'il arrive, on relance le dispositif versionné avant de rendre la main.
restore() { log "Rétablissement du filtrage (garde-fou)"; run_remote vm-dmz "$RDIR/fix-egress.sh" >/dev/null 2>&1 || true; }
trap restore EXIT

# --- TEST — état sain ------------------------------------------------------------------------------
log "1/4 TEST — état sain (le conteneur ne doit joindre que MariaDB)"
inet0=$(egress_state INTERNET); mdb0=$(egress_state MARIADB)
if [ "$inet0" = CLOSED ] && [ "$mdb0" = OPEN ]; then
  record RL-1 SEC-06 PASS "État initial sain : sortie Internet fermée, MariaDB ouverte" "INTERNET=$inet0 MARIADB=$mdb0"
else
  record RL-1 SEC-06 FAIL "État initial sain" "INTERNET=$inet0 MARIADB=$mdb0 (lab déjà dégradé ?)"
fi

# --- ÉCART — régression injectée + PREUVE ----------------------------------------------------------
log "2/4 ÉCART — effacement de la liste blanche de sortie"
step break-egress.sh >/dev/null
inet1=$(egress_state INTERNET); lan1=$(egress_state LANSSH)
if [ "$inet1" = OPEN ]; then
  record RL-2 SEC-06 INFO "ÉCART prouvé : le conteneur sort vers Internet" "INTERNET=$inet1 LANSSH=$lan1"
else
  record RL-2 SEC-06 FAIL "ÉCART attendu non reproduit" "INTERNET=$inet1 (la régression n'a pas pris)"
fi

# --- CORRECTION — par le dispositif versionné ------------------------------------------------------
log "3/4 CORRECTION — relance du service lab-docker-egress (dépôt)"
step fix-egress.sh >/dev/null

# --- RETEST — le contrôle est rétabli --------------------------------------------------------------
log "4/4 RETEST — vérification après correction"
inet2=$(egress_state INTERNET); lan2=$(egress_state LANSSH); mdb2=$(egress_state MARIADB)
if [ "$inet2" = CLOSED ] && [ "$lan2" = CLOSED ]; then
  record RL-3 SEC-06 PASS "Correction effective : sorties non autorisées de nouveau coupées" "INTERNET=$inet2 LANSSH=$lan2"
else
  record RL-3 SEC-06 FAIL "Correction inefficace" "INTERNET=$inet2 LANSSH=$lan2"
fi
if [ "$mdb2" = OPEN ]; then
  record RL-4 SEC-06 PASS "Non-régression : le flux légitime conteneur -> MariaDB fonctionne toujours" "MARIADB=$mdb2"
else
  record RL-4 SEC-06 FAIL "Non-régression : flux légitime cassé" "MARIADB=$mdb2"
fi

# Trace : après correction, une tentative interdite est de nouveau journalisée (LAB-EGRESS-DROP).
log "Vérification de la trace de blocage dans Loki (jusqu'à 60 s)"
found=""; deadline=$(( $(date +%s) + 60 ))
while :; do
  n=$(loki_count '{app="host-firewall", ingest="dmz-push"} |= "LAB-EGRESS-DROP"' 300)
  [ "${n:-0}" -gt 0 ] && { found=$n; break; }
  [ "$(date +%s)" -ge "$deadline" ] && break
  sleep 10
done
if [ -n "$found" ]; then record RL-5 OBS-01 PASS "Les rejets de sortie sont de nouveau tracés" "$found ligne(s)"
else record RL-5 OBS-01 FAIL "Rejets de sortie tracés" "aucune ligne LAB-EGRESS-DROP en 5 min"; fi

# --- Rapport ---------------------------------------------------------------------------------------
pass=$(awk -F'\t' '$3=="PASS"' "$RESULTS" | wc -l)
fail=$(awk -F'\t' '$3=="FAIL"' "$RESULTS" | wc -l)
{
  echo "# Boucle de remédiation — filtrage de sortie des conteneurs (SEC-06) — $RUN_ID"
  echo
  echo "- Version du dépôt : \`$(git_rev)\`"
  echo "- Bilan : **$pass PASS / $fail FAIL** (+ 1 écart injecté, attendu)"
  echo
  echo "## Déroulé"
  echo "1. **TEST** — conteneur DVWA : Internet fermé, MariaDB ouvert (état sain)."
  echo "2. **ÉCART** — \`break-egress.sh\` vide la liste blanche (incident type : flush iptables)."
  echo "3. **PREUVE** — le conteneur atteint désormais Internet : le contrôle SEC-06 est tombé."
  echo "4. **CORRECTION** — \`fix-egress.sh\` relance le service versionné \`lab-docker-egress\`."
  echo "5. **RETEST** — sorties non autorisées de nouveau coupées, rejets tracés dans Loki."
  echo "6. **NON-RÉGRESSION** — le flux légitime conteneur -> MariaDB fonctionne toujours."
  echo "   Lancer \`make validate\` pour la non-régression complète (60 tests)."
  echo
  echo "| Étape | Exigence | Statut | Vérification | Détail |"
  echo "|---|---|---|---|---|"
  sort -t$'\t' -k1,1V "$RESULTS" | awk -F'\t' '{gsub(/\|/,"\\|"); printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5}'
} > "$REPORT"

echo
awk -F'\t' '{printf "  %-5s %-6s %-8s %s\n", $3, $1, $2, $4}' "$RESULTS" | sort -k2,2V \
  | sed -e 's/^  PASS/  \x1b[32mPASS\x1b[0m/' -e 's/^  FAIL/  \x1b[31mFAIL\x1b[0m/' -e 's/^  INFO/  \x1b[36mINFO\x1b[0m/'
echo
log "Remédiation SEC-06 : $pass PASS / $fail FAIL — rapport : ${REPORT#"$LAB_ROOT"/}"
[ "$fail" -eq 0 ]
