#!/usr/bin/env bash
# Génère les secrets locaux du lab dans .secrets/ (ignoré par git). Idempotent : ne régénère rien d'existant.
#   lan.env / dmz.env   : mots de passe des services, découpés par zone (la DMZ ne reçoit que les siens)
#   pfsense.env         : mot de passe admin pfSense + son empreinte bcrypt (pour `render`)
#   admin_ed25519       : clé SSH d'administration (bastion -> vm-dmz, pfSense)
#   ssh_config          : configuration SSH prête à l'emploi (ssh -F .secrets/ssh_config lab-dmz-admin)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
require_cmd openssl ssh-keygen

umask 077
mkdir -p "$SECRETS_DIR"
cd "$SECRETS_DIR"
gen() { openssl rand -hex 16; }

if [ ! -f admin_ed25519 ]; then
  ssh-keygen -q -t ed25519 -N '' -C "lab-admin" -f admin_ed25519
  log "Clé SSH admin générée"
fi
chmod 644 admin_ed25519.pub

if [ -f lan.env ] && [ -f dmz.env ]; then
  log "lan.env / dmz.env : déjà présents"
elif [ -f lan.env ] || [ -f dmz.env ]; then
  die "lan.env et dmz.env doivent exister ensemble (supprimer l'un pour tout régénérer)"
else
  dvwa_pw=$(gen)
  cat > lan.env <<EOF
MARIADB_ROOT_PASSWORD=$(gen)
DVWA_DB_PASSWORD=$dvwa_pw
DVWA_DB_ALLOWED_HOST=$VM_DMZ_IP
GRAFANA_ADMIN_PASSWORD=$(gen)
EOF
  cat > dmz.env <<EOF
DVWA_DB_PASSWORD=$dvwa_pw
DVWA_DB_SERVER=$VM_LAN_IP
LOKI_RELAY_URL=http://$VM_LAN_IP:3500/loki/api/v1/push
EOF
  log "lan.env et dmz.env générés"
fi

if [ ! -f pfsense.env ]; then
  pf_pw=$(gen)
  hash=""
  if command -v htpasswd >/dev/null; then
    hash=$(htpasswd -nbBC 10 admin "$pf_pw" | cut -d: -f2)
  elif python3 -c 'import bcrypt' 2>/dev/null; then
    hash=$(PW="$pf_pw" python3 -c 'import bcrypt,os; print(bcrypt.hashpw(os.environ["PW"].encode(), bcrypt.gensalt(10)).decode())')
  elif command -v docker >/dev/null; then
    hash=$(docker run --rm httpd:2.4-alpine htpasswd -nbBC 10 admin "$pf_pw" | cut -d: -f2 | tr -d '\r\n')
  fi
  [ -n "$hash" ] || warn "Empreinte bcrypt non calculée (htpasswd, python bcrypt ou docker requis) : compléter PFSENSE_ADMIN_BCRYPT"
  cat > pfsense.env <<EOF
PFSENSE_ADMIN_PASSWORD=$pf_pw
PFSENSE_ADMIN_BCRYPT='$hash'
EOF
  log "pfsense.env généré (mot de passe admin pfSense)"
fi

# Configuration SSH d'administration (chemins absolus, entre guillemets)
cat > ssh_config <<EOF
# Généré par scripts/init-secrets.sh — usage : ssh -F .secrets/ssh_config <hôte>
Host *
  IdentityFile "$SECRETS_DIR/admin_ed25519"
  IdentitiesOnly yes
  # VM du lab éphémères (rebuild) : on n'épingle pas leur clé d'hôte, sinon un rebuild la change
  # et SSH refuserait (« Host key verification failed »). L'ancre de confiance reste la clé admin
  # + PermitOpen côté bastion ; le réseau du lab est isolé. Voir docs/limites-backlog.md (L-10).
  UserKnownHostsFile /dev/null
  StrictHostKeyChecking accept-new
  LogLevel ERROR
  ConnectTimeout 8

Host lab-bastion
  HostName $VM_LAN_IP
  Port 2222
  User jump

Host lab-dmz-admin
  HostName $VM_DMZ_IP
  User admin
  ProxyJump lab-bastion

Host lab-pfsense
  HostName $PF_LAN_IP
  User admin
EOF

log "Secrets prêts dans .secrets/ (jamais versionnés)"
