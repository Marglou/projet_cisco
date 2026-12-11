#!/usr/bin/env bash
# validate.sh — preuve objective de l'état du PoC : chaque exigence -> tests réels -> PASS/FAIL.
# Sondes : poste admin, vm-dmz, vm-lan, Kali ; puis vérification des traces dans Loki (action -> trace).
# Sortie : evidence/runs/<horodatage>/{report.md,results.tsv,raw.log}. Code retour 1 si un FAIL.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
require_cmd vagrant ssh curl jq
require_secrets

RUN_ID=$(date +%Y%m%d-%H%M%S)
OUT="$LAB_ROOT/evidence/runs/$RUN_ID"
mkdir -p "$OUT" "$STATE_DIR"
RAW="$OUT/raw.log"
RESULTS="$OUT/results.tsv"
NONCE="lab-$RUN_ID-$RANDOM"
: > "$RESULTS"

record() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}" >> "$RESULTS"; }

collect() { # transforme les lignes RESULT| en TSV
  grep '^RESULT|' | cut -d'|' -f2- | tr '|' '\t' >> "$RESULTS" || true
}

probe() { # HÔTE SONDE
  local host=$1 probe=$2
  log "Sonde $(basename "$probe") sur $host"
  if [ "$host" = "local" ] || vm_available "$host"; then
    # shellcheck disable=SC2094  # raw.log reçoit volontairement stderr et la copie de stdout
    run_probe "$host" "$probe" "$NONCE" 2>>"$RAW" | tee -a "$RAW" | collect
  else
    record "PROBE-$host" "-" FAIL "Sonde $(basename "$probe")" "VM $host indisponible"
  fi
}

ssh_config_refresh
START=$(date +%s)

# Ordre : le poste admin et les zones internes d'abord, Kali en dernier (l'IPS peut bloquer Kali)
probe local  "$LAB_ROOT/tests/probes/from-host.sh"
probe vm-dmz "$LAB_ROOT/tests/probes/from-dmz.sh"
probe vm-lan "$LAB_ROOT/tests/probes/from-lan.sh"
probe kali   "$LAB_ROOT/tests/probes/from-wan.sh"

# ---------------------------------------------------------------- Traces dans Loki (OBS-01, DET-01, OBS-02)
log "Vérification des traces dans Loki (jusqu'à 90 s d'attente pour l'acheminement)"
re() { printf '%s' "${1//./\\.}"; }   # échappe les points ; regex entre backticks ("\." est refusé par LogQL)
declare -A Q=(
  [TEST-04.a]='{app="suricata", ingest="syslog"} |= "9000001"'
  [TEST-10.a]="{app=\"filterlog\", ingest=\"syslog\"} |= \",block,\" |~ \`,$(re "$VM_DMZ_IP"),$(re "$VM_LAN_IP"),[0-9]+,2222,\`"
  [TEST-10.b]="{app=\"nginx\", ingest=\"dmz-push\"} |= \"$NONCE\" |= \"\\\"remote_addr\\\":\\\"$KALI_IP\\\"\""
  [TEST-10.c]='{app="sshd", ingest="file"} |= "Accepted publickey for jump"'
  [TEST-10.d]="{app=\"mariadb-audit\", ingest=\"file\"} |= \",FAILED_CONNECT,\" |= \",root,$VM_DMZ_IP,\""
  [TEST-10.e]='{app="host-firewall", ingest="dmz-push"} |= "LAB-EGRESS-DROP"'
)
declare -A D=(
  [TEST-04.a]="DET-01|Alerte Suricata SID 9000001 (SQLi) reçue dans Loki"
  [TEST-10.a]="OBS-01|Rejet pfSense DMZ -> LAN:2222 journalisé (filterlog)"
  [TEST-10.b]="OBS-01|Requête légitime de Kali tracée par Nginx avec l'IP source réelle"
  [TEST-10.c]="OBS-01|Connexion au bastion tracée (empreinte de clé)"
  [TEST-10.d]="OBS-01|Tentative root depuis la DMZ tracée par l'audit MariaDB"
  [TEST-10.e]="OBS-01|Sortie de conteneur rejetée tracée (journal noyau vm-dmz)"
)
declare -A FOUND=()
deadline=$(( $(date +%s) + 90 ))
while :; do
  for id in "${!Q[@]}"; do
    [ -n "${FOUND[$id]:-}" ] && continue
    n=$(loki_count "${Q[$id]}" 900)
    [ "${n:-0}" -gt 0 ] && FOUND[$id]=$n
  done
  [ "${#FOUND[@]}" -eq "${#Q[@]}" ] && break
  [ "$(date +%s)" -ge "$deadline" ] && break
  sleep 10
done
for id in $(printf '%s\n' "${!Q[@]}" | sort); do
  IFS='|' read -r req desc <<<"${D[$id]}"
  if [ -n "${FOUND[$id]:-}" ]; then
    record "$id" "$req" PASS "$desc" "${FOUND[$id]} ligne(s)"
  else
    record "$id" "$req" FAIL "$desc" "aucune ligne en 15 min : ${Q[$id]}"
  fi
done

# Falsification depuis la DMZ : la ligne doit exister mais étiquetée ingest="dmz-push", jamais "syslog"
forged=$(loki_query_range "{forge=\"TEST-11\"} |= \"$NONCE\"" 900 | jq -r '[.data.result[]?.stream.ingest] | unique | join(",")' 2>/dev/null || true)
if [ "$forged" = "dmz-push" ]; then
  record TEST-11.b OBS-02 PASS "Journal forgé par la DMZ ré-étiqueté (non attribuable à pfSense)" "ingest=$forged"
else
  record TEST-11.b OBS-02 FAIL "Journal forgé par la DMZ ré-étiqueté (non attribuable à pfSense)" "ingest=${forged:-introuvable}"
fi

# ---------------------------------------------------------------- Rapport
pass=$(awk -F'\t' '$3=="PASS"' "$RESULTS" | wc -l)
fail=$(awk -F'\t' '$3=="FAIL"' "$RESULTS" | wc -l)
skip=$(awk -F'\t' '$3=="SKIP"' "$RESULTS" | wc -l)
{
  echo "# Rapport de validation — $RUN_ID"
  echo
  echo "- Version du dépôt : \`$(git_rev)\`"
  echo "- Durée : $(( $(date +%s) - START )) s — nonce : \`$NONCE\`"
  echo "- Bilan : **$pass PASS / $fail FAIL / $skip SKIP**"
  echo
  echo "| Test | Exigence | Statut | Vérification | Détail |"
  echo "|---|---|---|---|---|"
  sort -t$'\t' -k1,1V "$RESULTS" | awk -F'\t' '{gsub(/\|/,"\\|"); printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5}'
} > "$OUT/report.md"
echo "$OUT" > "$STATE_DIR/last-run"

echo
awk -F'\t' '$3!="INFO" {printf "  %-5s %-10s %-8s %s\n", $3, $1, $2, $4}' "$RESULTS" | sort -k2,2V \
  | sed -e 's/^  PASS/  \x1b[32mPASS\x1b[0m/' -e 's/^  FAIL/  \x1b[31mFAIL\x1b[0m/'
echo
log "Bilan : $pass PASS / $fail FAIL / $skip SKIP — rapport : ${OUT#"$LAB_ROOT"/}/report.md"
[ "$fail" -eq 0 ]
