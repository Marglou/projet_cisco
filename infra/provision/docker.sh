#!/usr/bin/env bash
# Installation de Docker Engine + plugin Compose depuis le dépôt officiel. Idempotent.
# DOCKER_VERSION (optionnel) : version apt exacte à épingler, ex. "5:28.3.3-1~debian.12~bookworm".
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if ! command -v docker >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl >/dev/null
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  # shellcheck source=/dev/null
  . /etc/os-release
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq
  if [ -n "${DOCKER_VERSION:-}" ]; then
    apt-get install -y -qq "docker-ce=${DOCKER_VERSION}" "docker-ce-cli=${DOCKER_VERSION}" containerd.io docker-compose-plugin >/dev/null
  else
    apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
  fi
fi

# Configuration du démon :
#  - userland-proxy=false : les ports publiés passent par iptables, l'IP source réelle est conservée
#    (indispensable pour le compte MariaDB lié à l'IP de vm-dmz et pour les journaux Nginx)
#  - rotation des journaux des conteneurs
DESIRED='{
  "userland-proxy": false,
  "live-restore": true,
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}'
install -d /etc/docker
if [ "$(cat /etc/docker/daemon.json 2>/dev/null)" != "$DESIRED" ]; then
  printf '%s\n' "$DESIRED" > /etc/docker/daemon.json
  systemctl restart docker
fi
systemctl enable --now docker >/dev/null
usermod -aG docker vagrant

docker --version
docker compose version
