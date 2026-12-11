#!/usr/bin/env bash
# shellcheck disable=SC2016  # commandes distantes volontairement entre apostrophes
# Inventaire des versions réellement déployées (outils hôte, boxes, Docker, digests d'images).
# Sortie : evidence/versions/<horodatage>.txt (+ chemin affiché). Utilisé par deploy.sh.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
[ -s "$SSH_CFG" ] || ssh_config_refresh

OUT="$LAB_ROOT/evidence/versions/$(date +%Y%m%d-%H%M%S).txt"
mkdir -p "$(dirname "$OUT")"
{
  echo "# Inventaire des versions — $(date -Iseconds) — dépôt $(git_rev)"
  echo "## Hôte"
  echo "VirtualBox : $(VBoxManage --version 2>/dev/null || echo '?')"
  echo "Vagrant    : $(vagrant --version 2>/dev/null || echo '?')"
  echo "## Boxes Vagrant"
  vagrant box list 2>/dev/null || true
  for vm in vm-lan vm-dmz; do
    vm_available "$vm" || continue
    echo "## $vm"
    vssh "$vm" 'sudo docker version --format "Docker {{.Server.Version}}"; sudo docker compose version --short | sed "s/^/Compose /"; . /etc/os-release; echo "OS $PRETTY_NAME"'
    vssh "$vm" 'sudo docker ps --format "{{.Image}}" | sort -u | while read -r i; do printf "%s  %s\n" "$i" "$(sudo docker image inspect --format "{{index .RepoDigests 0}}" "$i" 2>/dev/null || echo "(image locale)")"; done'
  done
  echo "## pfSense"
  echo "Version : à relever dans l'interface (Dashboard) et reporter dans docs/reproductibilite.md"
} > "$OUT"
echo "$OUT"
