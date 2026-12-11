# shellcheck shell=bash disable=SC2154
# Sonde exécutée sur VM-DMZ (root). Deux points de vue :
#   - la VM elle-même   -> éprouve pfSense (couche réseau)
#   - le conteneur DVWA -> éprouve le filtrage de sortie de l'hôte (couche hôte) = « DVWA compromise »

in_dvwa_tcp() { docker exec lab-dvwa timeout 3 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }

# ---------------------------------------------------------------- TEST-03 — SEC-03 (pfSense)
expect_open   TEST-03.a SEC-03 "$VM_LAN_IP" 3306 "DMZ -> MariaDB autorisé (DMZ-01)"
expect_open   TEST-03.b SEC-03 "$VM_LAN_IP" 3500 "DMZ -> relais de journaux autorisé (DMZ-02)"
for p in 22 2222 3000 3100; do
  expect_closed TEST-03.c SEC-03 "$VM_LAN_IP" "$p" "DMZ -> vm-lan:$p bloqué (anti-rebond)"
done
expect_closed TEST-03.d SEC-03 "$HOST_LAN_IP" 22 "DMZ -> poste admin:22 bloqué"
expect_closed TEST-03.e SEC-03 "$PF_LAN_IP" 443 "DMZ -> interface d'admin pfSense (IP LAN) bloqué"
expect_closed TEST-03.f SEC-03 "$PF_DMZ_IP" 443 "DMZ -> interface d'admin pfSense (IP DMZ) bloqué"
expect_closed TEST-03.g SEC-03 1.1.1.1 22 "DMZ -> Internet hors 80/443 bloqué"

# ---------------------------------------------------------------- TEST-08 — SEC-06 (hôte)
if in_dvwa_tcp "$VM_LAN_IP" 3306; then
  result TEST-08.a SEC-06 PASS "Conteneur DVWA -> MariaDB autorisé" "liste blanche"
else
  result TEST-08.a SEC-06 FAIL "Conteneur DVWA -> MariaDB autorisé" "injoignable"
fi
for target in "$VM_LAN_IP:3500" "1.1.1.1:443" "$VM_DMZ_IP:22" "172.30.10.1:22"; do
  if in_dvwa_tcp "${target%:*}" "${target#*:}"; then
    result TEST-08.b SEC-06 FAIL "Conteneur DVWA -> $target bloqué par l'hôte" "joignable"
  else
    result TEST-08.b SEC-06 PASS "Conteneur DVWA -> $target bloqué par l'hôte" "injoignable"
  fi
done

# ---------------------------------------------------------------- TEST-07 — SEC-05 (MariaDB)
# Avec les identifiants de DVWA, depuis DVWA : ce qu'obtiendrait un attaquant ayant compromis l'application.
db_out=$(docker exec -i lab-dvwa php <<'PHP' 2>&1
<?php
mysqli_report(MYSQLI_REPORT_OFF);
$u = getenv("DB_USER") ?: "dvwa";
$m = @new mysqli(getenv("DB_SERVER"), $u, getenv("DB_PASSWORD"), "dvwa", (int)(getenv("DB_PORT") ?: 3306));
if ($m->connect_errno) { echo "CONNECT_ERROR ", $m->connect_error, "\n"; exit(2); }
$r = $m->query("SHOW GRANTS FOR CURRENT_USER()");
while ($row = $r->fetch_row()) { echo preg_replace("/PASSWORD '[^']*'/", "PASSWORD '***'", $row[0]), "\n"; }
$f = $m->query("SELECT LOAD_FILE('/etc/passwd')");
$v = $f ? $f->fetch_row()[0] : "ERR";
echo "LOAD_FILE=", ($v === null ? "NULL" : ($v === "ERR" ? "ERR" : "DATA")), "\n";
$x = $m->query("SELECT COUNT(*) FROM mysql.user");
echo "MYSQL_USER=", ($x ? "LISIBLE" : "REFUSE"), "\n";
$root = @new mysqli(getenv("DB_SERVER"), "root", "", "", (int)(getenv("DB_PORT") ?: 3306));
echo "ROOT_REMOTE=", ($root->connect_errno ? "REFUSE" : "ACCEPTE"), "\n";
PHP
)
global_grants=$(grep -E '^GRANT ' <<<"$db_out" | grep -F 'ON *.*' | grep -v '^GRANT USAGE' || true)
# shellcheck disable=SC2016  # backticks littéraux de SHOW GRANTS
if grep -q '^CONNECT_ERROR' <<<"$db_out"; then
  result TEST-07.a SEC-05 FAIL "Compte dvwa : aucun privilège global" "$(head -1 <<<"$db_out")"
elif [ -z "$global_grants" ] && grep -qF 'ON `dvwa`.*' <<<"$db_out"; then
  result TEST-07.a SEC-05 PASS "Compte dvwa : aucun privilège global" "privilèges limités à dvwa.*"
else
  result TEST-07.a SEC-05 FAIL "Compte dvwa : aucun privilège global" "$(tr '\n' ' ' <<<"$global_grants")"
fi
for check in "LOAD_FILE=NULL:LOAD_FILE('/etc/passwd') ne renvoie rien" \
             "MYSQL_USER=REFUSE:Table mysql.user illisible" \
             "ROOT_REMOTE=REFUSE:Connexion root depuis la DMZ refusée"; do
  want=${check%%:*}
  desc=${check#*:}
  if grep -qx "$want" <<<"$db_out"; then
    result TEST-07.b SEC-05 PASS "$desc" "$want"
  else
    result TEST-07.b SEC-05 FAIL "$desc" "$(grep "^${want%%=*}=" <<<"$db_out" || echo 'pas de réponse')"
  fi
done

# ---------------------------------------------------------------- TEST-09 — MGMT-01
# shellcheck source=/dev/null
. /etc/lab/net.env
if ip route show default | grep -q "via $PF_DMZ_IP"; then
  result TEST-09.a MGMT-01 PASS "Route par défaut via pfSense" "$(ip route show default | head -1)"
else
  result TEST-09.a MGMT-01 FAIL "Route par défaut via pfSense" "$(ip route show default | tr '\n' ' ')"
fi
expect_closed TEST-09.b MGMT-01 10.0.2.2 22 "NIC de gestion Vagrant inutilisable en sortie"
if nft list table inet lab_mgmt >/dev/null 2>&1; then
  result TEST-09.c MGMT-01 PASS "Verrouillage nftables de la NIC de gestion actif" "$MGMT_IF"
else
  result TEST-09.c MGMT-01 FAIL "Verrouillage nftables de la NIC de gestion actif" "table lab_mgmt absente"
fi

# ---------------------------------------------------------------- TEST-11 — OBS-02
code=$(http_code "http://$VM_LAN_IP:3500/loki/api/v1/query?query=%7Bapp%3D%22filterlog%22%7D")
case "$code" in
  404|405) result TEST-11.a OBS-02 PASS "La DMZ ne peut pas lire les journaux (relais en écriture seule)" "HTTP $code" ;;
  *)       result TEST-11.a OBS-02 FAIL "La DMZ ne peut pas lire les journaux (relais en écriture seule)" "HTTP $code" ;;
esac
# Tentative de falsification : une ligne se faisant passer pour pfSense (vérifiée ensuite dans Loki)
ts=$(date +%s%N)
body=$(printf '{"streams":[{"stream":{"app":"filterlog","ingest":"syslog","forge":"TEST-11"},"values":[["%s","FORGED %s"]]}]}' "$ts" "$NONCE")
code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -X POST --data "$body" \
  "http://$VM_LAN_IP:3500/loki/api/v1/push" || true)
result TEST-11.0 OBS-02 INFO "Ligne falsifiée (ingest=syslog) poussée depuis la DMZ" "HTTP $code"
