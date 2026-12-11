# shellcheck shell=bash disable=SC2154
# Exécuté sur vm-dmz (root) par deploy.sh. Génère le certificat autosigné de Nginx s'il est absent.
set -euo pipefail
TLS=/opt/lab/dmz/nginx/tls
install -d -m 755 "$TLS"
if [ ! -s "$TLS/lab.crt" ] || [ ! -s "$TLS/lab.key" ]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 365 \
    -subj "/CN=dvwa.lab.local" \
    -addext "subjectAltName=DNS:dvwa.lab.local,IP:${PF_WAN_IP},IP:${VM_DMZ_IP}" \
    -keyout "$TLS/lab.key" -out "$TLS/lab.crt" 2>/dev/null
  echo "certificat généré"
fi
chown root:root "$TLS/lab.key" "$TLS/lab.crt"
chmod 600 "$TLS/lab.key"
chmod 644 "$TLS/lab.crt"
