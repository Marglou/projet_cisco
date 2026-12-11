#!/usr/bin/env bash
# S3 — Compromission de DVWA et confinement (scénario libre). Répond à R2 : « une fois DVWA
# compromise, que peut atteindre l'attaquant ? ». Déroulé action -> trace (Loki) -> interprétation.
#
# ATTENTION : exécute de VRAIES actions offensives contre DVWA, UNIQUEMENT dans le lab isolé
# (Kali -> IP WAN de pfSense). Validation humaine requise (§10 du sujet) ; --yes pour l'automatiser.
#
# Usage : ./tests/scenarios/s3-dvwa-compromise.sh [--yes]
# Sortie : evidence/scenarios/s3/<horodatage>/{report.md,results.tsv,raw.log}
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib.sh"
require_cmd vagrant ssh curl jq base64
require_secrets

ASSUME_YES=0
[ "${1:-}" = "--yes" ] && ASSUME_YES=1

RUN_ID=$(date +%Y%m%d-%H%M%S)
OUT="$LAB_ROOT/evidence/scenarios/s3/$RUN_ID"
mkdir -p "$OUT" "$STATE_DIR"
RAW="$OUT/raw.log"; RESULTS="$OUT/results.tsv"; REPORT="$OUT/report.md"
NONCE="s3-$RUN_ID-$RANDOM"
: > "$RESULTS"
record() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}" >> "$RESULTS"; }

# --- Garde-fou : validation humaine avant toute action offensive (§10) ------------------------------
if [ "$ASSUME_YES" != 1 ]; then
  if [ -t 0 ]; then
    printf '\033[1;33mS3 va lancer une attaque réelle contre DVWA dans le lab (Kali -> %s).\033[0m\n' "$PF_WAN_IP" >&2
    read -r -p 'Taper « oui » pour confirmer : ' ans </dev/tty
    [ "$ans" = oui ] || die "annulé par l'opérateur"
  else
    die "exécution non interactive : relancer avec --yes pour confirmer l'action offensive"
  fi
fi

ssh_config_refresh
vm_available kali || die "VM kali indisponible (vagrant up kali)"
START=$(date +%s)

# --- Déroulé de l'attaque sur Kali ------------------------------------------------------------------
log "S3 — attaque depuis Kali (nonce $NONCE)"
preamble=$(mktemp); printf 'NONCE=%s\n' "$NONCE" > "$preamble"
# shellcheck disable=SC2094  # raw.log reçoit stderr et la copie de stdout
run_remote kali "$LAB_ROOT/tests/scenarios/attack/s3-dvwa.sh" "$preamble" 2>>"$RAW" \
  | tee -a "$RAW" | grep '^RESULT|' | cut -d'|' -f2- | tr '|' '\t' >> "$RESULTS" || true
rm -f "$preamble"

# --- Traces : chaque action offensive a-t-elle laissé une preuve exploitable ? -----------------------
log "Vérification des traces dans Loki (jusqu'à 90 s)"
declare -A Q=(
  [S3-T1]="{app=\"nginx\", ingest=\"dmz-push\"} |= \"$NONCE\" |= \"\\\"remote_addr\\\":\\\"$KALI_IP\\\"\""
  [S3-T2]='{app="host-firewall", ingest="dmz-push"} |= "LAB-EGRESS-DROP"'
  [S3-T3]="{app=\"mariadb-audit\", ingest=\"file\"} |= \",root,$VM_DMZ_IP,\""
)
declare -A D=(
  [S3-T1]="OBS-01|Requêtes de l'attaque tracées par Nginx avec l'IP réelle de Kali"
  [S3-T2]="OBS-01|Tentatives de rebond du conteneur tracées (LAB-EGRESS-DROP, vm-dmz)"
  [S3-T3]="OBS-01|Tentative root MariaDB depuis la DMZ tracée par l'audit"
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

# L'attaque HTTPS ne doit PAS apparaître dans les alertes Suricata (angle mort chiffré, SDR-003).
sload=$(loki_count "{app=\"suricata\", ingest=\"syslog\"} |= \"$NONCE\"" 900)
if [ "${sload:-0}" -eq 0 ]; then
  record S3-T4 SDR-003 PASS "Attaque HTTPS absente des alertes Suricata (angle mort assumé)" "0 alerte pour ce nonce"
else
  record S3-T4 SDR-003 INFO "Alertes Suricata liées à ce nonce" "$sload ligne(s)"
fi

# --- Rapport ----------------------------------------------------------------------------------------
pass=$(awk -F'\t' '$3=="PASS"' "$RESULTS" | wc -l)
fail=$(awk -F'\t' '$3=="FAIL"' "$RESULTS" | wc -l)
info=$(awk -F'\t' '$3=="INFO"' "$RESULTS" | wc -l)
{
  echo "# Scénario S3 — Compromission de DVWA et confinement ($RUN_ID)"
  echo
  echo "- Version du dépôt : \`$(git_rev)\` — durée : $(( $(date +%s) - START )) s — nonce : \`$NONCE\`"
  echo "- Bilan confinement : **$pass PASS / $fail FAIL** (+ $info faits offensifs attendus)"
  echo
  echo "## Récit"
  echo "1. **Prise de pied** — l'attaquant obtient l'exécution de code dans le conteneur DVWA par"
  echo "   injection de commande, **via HTTPS** : le flux chiffré échappe à l'inspection de Suricata"
  echo "   (SDR-003). La même injection en clair est, elle, coupée par l'IPS."
  echo "2. **Butin** — avec les identifiants applicatifs, il lit la base \`dvwa\` (hachages compris)."
  echo "   C'est le **risque résiduel assumé** (SDR-001) : DVWA est vulnérable par conception."
  echo "3. **Confinement** — au-delà de cette base, tout est barré : ni lecture de fichiers via SQL, ni"
  echo "   comptes du SGBD, ni root (moindre privilège, SEC-05) ; aucun rebond vers le LAN ni Internet"
  echo "   hormis le seul flux conteneur -> MariaDB (filtrage de sortie de l'hôte, SEC-06)."
  echo "4. **Traçabilité** — IP réelle de Kali dans Nginx, rejets de sortie sur vm-dmz, tentative root"
  echo "   dans l'audit MariaDB : l'investigation se fait depuis le panneau « Chronologie corrélée »."
  echo
  echo "| Étape | Exigence | Statut | Vérification | Détail |"
  echo "|---|---|---|---|---|"
  sort -t$'\t' -k1,1V "$RESULTS" | awk -F'\t' '{gsub(/\|/,"\\|"); printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5}'
} > "$REPORT"
echo "$OUT" > "$STATE_DIR/last-s3"

echo
awk -F'\t' '{printf "  %-5s %-8s %-8s %s\n", $3, $1, $2, $4}' "$RESULTS" | sort -k2,2V \
  | sed -e 's/^  PASS/  \x1b[32mPASS\x1b[0m/' -e 's/^  FAIL/  \x1b[31mFAIL\x1b[0m/' -e 's/^  INFO/  \x1b[36mINFO\x1b[0m/'
echo
log "S3 : $pass PASS / $fail FAIL (+ $info INFO) — rapport : ${REPORT#"$LAB_ROOT"/}"
[ "$fail" -eq 0 ]
