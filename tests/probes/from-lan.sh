# shellcheck shell=bash disable=SC2154
# Sonde exécutée sur VM-LAN (root).

# ---------------------------------------------------------------- TEST-13 — SEC-07 (flux LAN, pfSense)
expect_open   TEST-13.a SEC-07 "$VM_DMZ_IP" 80 "LAN -> site DMZ (LAN-03)"
expect_open   TEST-13.b SEC-07 "$VM_DMZ_IP" 22 "vm-lan (bastion) -> sshd de vm-dmz (LAN-04)"
expect_closed TEST-13.c SEC-07 "$PF_LAN_IP" 443 "vm-lan -> admin pfSense bloqué (réservé au poste admin, LAN-01)"
expect_closed TEST-13.d SEC-07 1.1.1.1 22 "LAN -> Internet hors 80/443 bloqué"

# ---------------------------------------------------------------- TEST-07 — SEC-05 (côté serveur)
db=$(docker exec -i lab-mariadb sh -c 'exec mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -N -B' <<'SQL' 2>&1
SELECT CONCAT('ROOT_DISTANT=', COUNT(*)) FROM mysql.user WHERE user = 'root' AND host NOT IN ('localhost', '127.0.0.1', '::1');
SELECT CONCAT('DVWA_HOTES=', IFNULL(GROUP_CONCAT(host), '')) FROM mysql.user WHERE user = 'dvwa';
SQL
)
if grep -qx 'ROOT_DISTANT=0' <<<"$db"; then
  result TEST-07.c SEC-05 PASS "root MariaDB limité à localhost" "aucun compte root distant"
else
  result TEST-07.c SEC-05 FAIL "root MariaDB limité à localhost" "$(tr '\n' ' ' <<<"$db")"
fi
if grep -qx "DVWA_HOTES=$VM_DMZ_IP" <<<"$db"; then
  result TEST-07.d SEC-05 PASS "Compte dvwa lié à l'IP de vm-dmz uniquement" "dvwa@$VM_DMZ_IP"
else
  result TEST-07.d SEC-05 FAIL "Compte dvwa lié à l'IP de vm-dmz uniquement" "$(grep DVWA_HOTES <<<"$db")"
fi

# ---------------------------------------------------------------- TEST-14 — OBS-02 / SEC-08
if ss -ltn | grep -qE '[:.]3100[[:space:]]'; then
  result TEST-14.a OBS-02 FAIL "Loki non publié (seulement réseau Compose interne)" "port 3100 en écoute sur l'hôte"
else
  result TEST-14.a OBS-02 PASS "Loki non publié (seulement réseau Compose interne)" "3100 absent de l'hôte"
fi
expect_http TEST-14.b SEC-08 "http://$VM_LAN_IP:3000/api/search" 401 "Grafana : aucun accès anonyme"

# ---------------------------------------------------------------- TEST-08 — SEC-06 (hôte LAN)
banner=$(docker exec lab-bastion sh -c "timeout 3 nc $VM_DMZ_IP 22 </dev/null | head -c 3" 2>/dev/null || true)
if [ "$banner" = "SSH" ]; then
  result TEST-08.c SEC-06 PASS "Conteneur bastion -> sshd vm-dmz autorisé" "bannière SSH reçue"
else
  result TEST-08.c SEC-06 FAIL "Conteneur bastion -> sshd vm-dmz autorisé" "pas de bannière"
fi
if docker exec lab-grafana wget -q -T 3 -O /dev/null http://1.1.1.1/ 2>/dev/null; then
  result TEST-08.d SEC-06 FAIL "Conteneur Grafana -> Internet bloqué par l'hôte" "joignable"
else
  result TEST-08.d SEC-06 PASS "Conteneur Grafana -> Internet bloqué par l'hôte" "injoignable"
fi
