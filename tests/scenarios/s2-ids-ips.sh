#!/usr/bin/env bash
# S2 — Suricata IDS puis IPS (scénario commun 2) : la boucle de remédiation DET-01 -> DET-02.
#
# La bascule IDS <-> IPS est une action manuelle dans pfSense (MI-03) ; ce script ne la fait pas.
# Il CAPTURE l'état courant (injection SQL + réaction observée), l'étiquette « ids » ou « ips »
# d'après le comportement réel, et range la preuve. Lancé une fois avant et une fois après la
# bascule, « --compare » reconstitue la boucle avant/après.
#
# Usage :
#   ./tests/scenarios/s2-ids-ips.sh            # capture l'état courant
#   ./tests/scenarios/s2-ids-ips.sh --compare  # tableau avant (IDS) / après (IPS)
set -euo pipefail
source "$(dirname "$0")/../../scripts/lib.sh"
require_cmd vagrant ssh curl jq
require_secrets

S2DIR="$LAB_ROOT/evidence/scenarios/s2"
mkdir -p "$S2DIR"

latest() { # MOTIF : dernier dossier (ordre lexical = horodatage) contenant un state.env
  local d last=""
  shopt -s nullglob
  for d in "$S2DIR"/$1; do [ -f "$d/state.env" ] && last=$d; done
  shopt -u nullglob
  printf '%s' "$last"
}
compare() {
  local ids ips
  ids=$(latest '*-ids'); ips=$(latest '*-ips')
  [ -n "$ids" ] && [ -n "$ips" ] || die "il faut une capture -ids ET une capture -ips (lancer le script dans chaque mode)"
  val() { sed -n "s/^$2=//p" "$1/state.env"; }
  printf '\n# S2 — Boucle de remédiation IDS -> IPS\n\n'
  printf '| Observation | Avant (IDS) | Après (IPS) |\n|---|---|---|\n'
  printf '| Réponse à l_injection (HTTP) | %s | %s |\n'      "$(val "$ids" CODE_MAL)"   "$(val "$ips" CODE_MAL)"
  printf '| Action Suricata (SID 9000001) | %s | %s |\n'     "$(val "$ids" SURI_ACTION)" "$(val "$ips" SURI_ACTION)"
  printf '| Trafic legitime (HTTP) | %s | %s |\n'            "$(val "$ids" CODE_LEGIT)" "$(val "$ips" CODE_LEGIT)"
  printf '| DET-02 (TEST-12.a) | %s | %s |\n'                "$(val "$ids" VERDICT)"    "$(val "$ips" VERDICT)"
  printf '\nPreuves : %s | %s\n' "${ids#"$LAB_ROOT"/}" "${ips#"$LAB_ROOT"/}"
}

if [ "${1:-}" = "--compare" ]; then compare; exit 0; fi

ssh_config_refresh
vm_available kali || die "VM kali indisponible (vagrant up kali)"
RUN_ID=$(date +%Y%m%d-%H%M%S)
NONCE="s2-$RUN_ID-$RANDOM"

# --- Action : l'injection SQL depuis Kali -----------------------------------------------------------
log "S2 — injection SQL depuis Kali (nonce $NONCE)"
preamble=$(mktemp); printf 'NONCE=%s\n' "$NONCE" > "$preamble"
out=$(run_remote kali "$LAB_ROOT/tests/scenarios/attack/s2-sqli.sh" "$preamble" 2>/dev/null || true)
rm -f "$preamble"
code_mal=$(sed -n 's/^CODE_MAL=//p' <<<"$out"); code_legit=$(sed -n 's/^CODE_LEGIT=//p' <<<"$out")

# --- Trace : l'alerte Suricata et son action (allowed = IDS, blocked = IPS) -------------------------
# L'EVE est allégé (pas de métadonnées HTTP, pour ne pas tronquer le syslog) : l'alerte ne porte plus
# l'URL ni le nonce. On identifie donc l'alerte par SID 9000001 + IP source de Kali, sur une fenêtre courte.
log "S2 — lecture de l'alerte dans Loki (jusqu'à 60 s)"
suri_q="{app=\"suricata\", ingest=\"syslog\"} |= \"9000001\" |= \"\\\"src_ip\\\":\\\"$KALI_IP\\\"\""
action=""; deadline=$(( $(date +%s) + 60 ))
while :; do
  action=$(loki_query_range "$suri_q" 180 \
    | jq -r '[.data.result[]?.values[]?[1] | fromjson? | select(.alert.signature_id==9000001) | .alert.action] | last // ""' 2>/dev/null || true)
  [ -n "$action" ] && break
  [ "$(date +%s)" -ge "$deadline" ] && break
  sleep 10
done

# --- Verdict et étiquetage du mode ------------------------------------------------------------------
if [ "$code_mal" = "000" ]; then mode=ips; verdict="PASS (bloquee)"; else mode=ids; verdict="FAIL (servie)"; fi
OUT="$S2DIR/$RUN_ID-$mode"; mkdir -p "$OUT"
{
  echo "RUN_ID=$RUN_ID"; echo "NONCE=$NONCE"; echo "MODE=$mode"
  echo "CODE_MAL=${code_mal:-000}"; echo "CODE_LEGIT=${code_legit:-000}"
  echo "SURI_ACTION=${action:-introuvable}"; echo "VERDICT=$verdict"
} > "$OUT/state.env"
{
  echo "# S2 — capture en mode ${mode^^} ($RUN_ID)"
  echo
  echo "- Version : \`$(git_rev)\` — nonce : \`$NONCE\`"
  echo "- Injection SQL : réponse HTTP **${code_mal:-000}** (\`000\` = flux coupé en ligne)"
  echo "- Action Suricata (SID 9000001) : **${action:-introuvable}**"
  echo "- Trafic légitime témoin : HTTP **${code_legit:-000}**"
  echo "- DET-02 (TEST-12.a) : **$verdict**"
} > "$OUT/report.md"
echo "$OUT" > "$STATE_DIR/last-s2"

log "S2 : mode détecté ${mode^^} — réponse=${code_mal:-000} action=${action:-?} légitime=${code_legit:-000} — ${OUT#"$LAB_ROOT"/}"
if [ -n "$(latest '*-ids')" ] && [ -n "$(latest '*-ips')" ]; then compare; fi
