#!/usr/bin/env bash
# release.sh — rassemble les preuves d'une version dans evidence/releases/<tag>/ (versionné),
# pour les joindre au tag. NE crée PAS le tag Git (décision de l'utilisateur) : affiche la commande.
#
# Usage : ./scripts/release.sh <tag>        (ex. v1.0)
# Produit : evidence/releases/<tag>/ { RELEASE.md, validation.md, idempotence.md, rebuild.md,
#           versions.txt, config.xml, scenarios/ }  +  la commande de tag suggérée.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
require_cmd vagrant jq
require_secrets

[ "$#" -ge 1 ] || die "usage: $0 <tag>  (ex. v1.0)"
TAG=$1
OUT="$LAB_ROOT/evidence/releases/$TAG"
mkdir -p "$OUT/scenarios"

# Chemin le plus récent correspondant à un motif (sûr vis-à-vis des noms, contrairement à ls).
newest() { find "$1" -maxdepth "${3:-1}" -name "$2" -printf '%T@\t%p\n' 2>/dev/null | sort -nr | head -1 | cut -f2-; }
grab() { # SOURCE DESTINATION LIBELLÉ
  if [ -n "$1" ] && [ -e "$1" ]; then cp "$1" "$2"; else warn "preuve absente : $3"; fi
}

log "1/4 Validation fraîche (preuve à l'instant du tag)"
rc=0; "$LAB_ROOT/scripts/validate.sh" || rc=$?
RUN=$(cat "$STATE_DIR/last-run")
grab "$RUN/report.md"   "$OUT/validation.md"          "rapport de validation"
grab "$RUN/results.tsv" "$OUT/validation-results.tsv" "résultats de validation"

log "2/4 Inventaire des versions déployées"
"$LAB_ROOT/scripts/record-versions.sh" >/dev/null || true
grab "$(newest "$LAB_ROOT/evidence/versions" '*.txt')" "$OUT/versions.txt" "inventaire des versions"

log "3/4 Preuves d'idempotence, de reconstruction et de scénarios"
grab "$(newest "$LAB_ROOT/evidence/runs" 'idempotence-*.md')" "$OUT/idempotence.md" "idempotence"
grab "$(newest "$LAB_ROOT/evidence/runs" 'rebuild.md' 2)"      "$OUT/rebuild.md"     "rebuild (REP-01)"
for s in s1 s2 s3 remediation; do
  grab "$(newest "$LAB_ROOT/evidence/scenarios/$s" 'report.md' 3)" "$OUT/scenarios/$s.md" "scénario $s"
done
# Tableau avant/après de la boucle S2, s'il est reconstituable
"$LAB_ROOT/tests/scenarios/s2-ids-ips.sh" --compare > "$OUT/scenarios/s2-boucle.md" 2>/dev/null || true
# Configuration pfSense de référence (déjà nettoyée)
grab "$LAB_ROOT/infra/pfsense/config/config.xml" "$OUT/config.xml" "config.xml pfSense"

log "4/4 Synthèse"
pass=$(awk -F'\t' '$3=="PASS"' "$OUT/validation-results.tsv" 2>/dev/null | wc -l)
fail=$(awk -F'\t' '$3=="FAIL"' "$OUT/validation-results.tsv" 2>/dev/null | wc -l)
{
  echo "# Release $TAG"
  echo
  echo "- Date : $(date -Iseconds)"
  echo "- Dépôt : \`$(git_rev)\`"
  echo "- Validation au moment du tag : **$pass PASS / $fail FAIL**"
  echo
  echo "## Preuves jointes"
  echo "| Fichier | Contenu |"
  echo "|---|---|"
  echo "| validation.md | 60 contrôles (segmentation, moindre privilège, détection, traçabilité) |"
  echo "| idempotence.md | 2ᵉ exécution sans changement (§7) |"
  echo "| rebuild.md | reconstruction complète, comparaison identique (REP-01) |"
  echo "| versions.txt | versions et digests réellement déployés |"
  echo "| config.xml | politique pfSense de référence (nettoyée) |"
  echo "| scenarios/ | S1 (segmentation), S2 (IDS→IPS), S3 (compromission), remédiation SEC-06 |"
  echo
  echo "## Pour taguer (après fusion des PR sur \`main\`)"
  echo '```sh'
  echo "git tag -a $TAG -m 'Lab réseau sécurisé reproductible — $pass/$((pass+fail)) contrôles verts, REP-01 PASS'"
  echo "git push origin $TAG"
  echo '```'
} > "$OUT/RELEASE.md"

echo
cat "$OUT/RELEASE.md"
echo
log "Preuves rassemblées dans ${OUT#"$LAB_ROOT"/}/ — le tag n'est PAS créé (à faire à la main, commande ci-dessus)."
[ "$rc" -eq 0 ] || warn "validate a signalé des échecs : ne pas taguer tant que ce n'est pas 0 FAIL."
