#!/usr/bin/env bash
# Fonctions partagées par les scripts du lab (à sourcer).
# shellcheck disable=SC2034  # variables utilisées par les scripts qui sourcent ce fichier

LAB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lab.conf
source "$LAB_ROOT/lab.conf"
SECRETS_DIR="$LAB_ROOT/.secrets"
STATE_DIR="$LAB_ROOT/.lab"
SSH_CFG="$STATE_DIR/vagrant-ssh-config"

log()  { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
warn() { printf '\033[1;33m[%s] ATTENTION\033[0m %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die()  { printf '\033[1;31m[%s] ERREUR\033[0m %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }

require_cmd() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null || die "commande requise introuvable : $c"; done
}

require_secrets() {
  local f
  for f in lan.env dmz.env admin_ed25519 admin_ed25519.pub ssh_config; do
    [ -f "$SECRETS_DIR/$f" ] || die "secret manquant : .secrets/$f (lancer ./scripts/init-secrets.sh)"
  done
}

# Valeur d'une variable dans un fichier KEY=VALUE, sans le sourcer
env_get() { sed -n "s/^$2=//p" "$1" | tail -n1; }

# Configuration SSH des VM Vagrant (plus rapide et plus fiable que `vagrant ssh -c`)
ssh_config_refresh() {
  local vm out
  mkdir -p "$STATE_DIR"
  : > "$SSH_CFG"
  for vm in vm-lan vm-dmz kali; do
    if out=$(cd "$LAB_ROOT" && vagrant ssh-config "$vm" 2>/dev/null); then
      printf '%s\n' "$out" >> "$SSH_CFG"
    else
      warn "$vm : VM non démarrée (vagrant up $vm)"
    fi
  done
}

vm_available() { grep -q "^Host $1\$" "$SSH_CFG" 2>/dev/null; }

vssh() {
  local host=$1
  shift
  ssh -F "$SSH_CFG" -o LogLevel=ERROR -o ConnectTimeout=10 "$host" "$@"
}

# Dépose un fichier local sur une VM (propriétaire root, mode donné)
push_file() {
  local host=$1 src=$2 dst=$3 mode=$4
  vssh "$host" "sudo install -d -m 755 '$(dirname "$dst")' && sudo sh -c 'umask 077; cat > \"$dst\"' && sudo chmod $mode '$dst'" < "$src"
}

# Exécute un script local sur une VM (root), précédé des variables de lab.conf et d'un préambule optionnel
# Usage : run_remote HOST SCRIPT [FICHIER_PREAMBULE...]
run_remote() {
  local host=$1 script=$2
  shift 2
  {
    printf 'set -a\n'
    cat "$LAB_ROOT/lab.conf"
    printf '\nset +a\n'
    [ "$#" -gt 0 ] && cat "$@"
    cat "$script"
  } | vssh "$host" 'sudo bash -s'
}

# Exécute une sonde de tests/probes/ ; écrit ses lignes RESULT| sur la sortie standard.
# Usage : run_probe HÔTE|local SONDE [NONCE]
run_probe() {
  local host=$1 probe=$2 nonce=${3:-manuel} tmp rc=0
  tmp=$(mktemp)
  { printf 'NONCE=%s\n' "$nonce"; cat "$LAB_ROOT/tests/probes/common.sh"; } > "$tmp"
  if [ "$host" = local ]; then
    { printf 'set -a\n'; cat "$LAB_ROOT/lab.conf"; printf '\nLAB_ROOT=%q\nset +a\n' "$LAB_ROOT"; cat "$tmp" "$probe"; } \
      | bash -s || rc=$?
  else
    run_remote "$host" "$probe" "$tmp" || rc=$?
  fi
  rm -f "$tmp"
  return "$rc"
}

# Requête LogQL via l'API de Grafana (Loki n'est pas publié). Sortie : JSON brut.
# Usage : loki_query_range 'LOGQL' [fenêtre_en_secondes]
loki_query_range() {
  local q=$1 since=${2:-900} end start pw
  pw=$(env_get "$SECRETS_DIR/lan.env" GRAFANA_ADMIN_PASSWORD)
  end=$(date +%s)
  start=$((end - since))
  curl -sS --max-time 20 -K - -G \
    "http://$VM_LAN_IP:3000/api/datasources/proxy/uid/loki/loki/api/v1/query_range" \
    --data-urlencode "query=$q" \
    --data-urlencode "start=${start}000000000" \
    --data-urlencode "end=${end}000000000" \
    --data-urlencode "limit=500" <<<"user = \"admin:$pw\""
}

# Nombre de lignes de journal correspondant à une requête LogQL
loki_count() { loki_query_range "$1" "${2:-900}" | jq '[.data.result[]?.values | length] | add // 0' 2>/dev/null || echo 0; }

git_rev() { git -C "$LAB_ROOT" describe --always --dirty --tags 2>/dev/null || echo "hors-git"; }
