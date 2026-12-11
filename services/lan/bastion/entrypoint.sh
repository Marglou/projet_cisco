#!/bin/sh
# Démarrage du bastion : clé d'hôte persistante (volume), clé admin depuis le secret Compose.
set -eu

KEY=/etc/ssh/keys/ssh_host_ed25519_key
[ -f "$KEY" ] || ssh-keygen -q -t ed25519 -N '' -f "$KEY"

if [ ! -s /run/secrets/admin_pubkey ]; then
  echo "bastion : clé publique admin absente (/run/secrets/admin_pubkey)" >&2
  exit 1
fi
install -m 644 -o root -g root /run/secrets/admin_pubkey /etc/ssh/authorized_keys/jump

/usr/sbin/sshd -t -f /etc/ssh/sshd_config
exec /usr/sbin/sshd -D -E /var/log/sshd/sshd.log -f /etc/ssh/sshd_config
