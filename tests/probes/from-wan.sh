# shellcheck shell=bash disable=SC2154
# Sonde exécutée sur KALI (attaquant côté WAN). Variables : lab.conf + NONCE.

# ---------------------------------------------------------------- TEST-01 — SEC-01
# Le test n'a de valeur que si Kali passe réellement par pfSense pour joindre le LAN (limite L-01)
if ip route get "$VM_LAN_IP" | grep -q "via $PF_WAN_IP"; then
  result TEST-01.0 SEC-01 PASS "Kali joint les réseaux internes via pfSense (test non biaisé)" "$(ip route get "$VM_LAN_IP" | head -1)"
else
  result TEST-01.0 SEC-01 FAIL "Kali joint les réseaux internes via pfSense (test non biaisé)" "route absente : provisioning kali.sh"
fi
for p in 22 2222 3306 3000 3500; do
  expect_closed TEST-01.a SEC-01 "$VM_LAN_IP" "$p" "WAN -> vm-lan:$p bloqué"
done
for p in 22 80 443; do
  expect_closed TEST-01.b SEC-01 "$PF_LAN_IP" "$p" "WAN -> pfSense (IP LAN):$p bloqué"
done
expect_closed TEST-01.c SEC-01 "$HOST_LAN_IP" 22 "WAN -> poste admin:22 bloqué"

# ---------------------------------------------------------------- TEST-02 — SEC-02
open=$(nmap -Pn -n -sS --open -p 1-1024,2222,3000,3306,3500,8080,8443 -oG - "$PF_WAN_IP" 2>/dev/null \
  | grep -oE '[0-9]+/open' | cut -d/ -f1 | sort -n | paste -sd, -)
if [ "$open" = "80,443" ]; then
  result TEST-02.a SEC-02 PASS "Ports ouverts sur l'IP WAN = {80,443}" "nmap : $open"
else
  result TEST-02.a SEC-02 FAIL "Ports ouverts sur l'IP WAN = {80,443}" "nmap : ${open:-aucun}"
fi
expect_http TEST-02.b SEC-02 "http://$PF_WAN_IP/login.php" 200 "Service publié joignable (HTTP)"
expect_http TEST-02.c SEC-02 "https://$PF_WAN_IP/login.php" 200 "Service publié joignable (HTTPS)"
expect_http TEST-02.d SEC-02 "http://$PF_WAN_IP/setup.php" 403 "Page d'installation DVWA refusée depuis le WAN"
server=$(curl -s -m 5 -I "http://$PF_WAN_IP/login.php" | tr -d '\r' | sed -n 's/^[Ss]erver: //p')
if [ "$server" = "nginx" ]; then
  result TEST-02.e SEC-02 PASS "En-tête Server sans numéro de version" "Server: $server"
else
  result TEST-02.e SEC-02 FAIL "En-tête Server sans numéro de version" "Server: ${server:-absent}"
fi
expect_closed TEST-02.f SEC-02 "$VM_DMZ_IP" 22 "WAN -> vm-dmz:22 (accès routé direct) bloqué"

# ---------------------------------------------------------------- TEST-04 / TEST-12 — DET-01 / DET-02
# Injection SQL caractérisée ; le NONCE permet de retrouver CETTE requête dans les journaux.
sqli="http://$PF_WAN_IP/vulnerabilities/sqli/?id=1%27+UNION+SELECT+user,password+FROM+users--+-&Submit=Submit&nonce=$NONCE"
code=$(http_code "$sqli" 8)
result TEST-04.0 DET-01 INFO "Injection SQL émise depuis Kali (détection vérifiée dans Loki)" "HTTP ${code:-000} nonce=$NONCE"
sleep 2
# La requête légitime porte aussi le NONCE : en IPS la requête malveillante n'atteint plus Nginx,
# c'est donc celle-ci qui prouve la traçabilité de l'IP source réelle (TEST-10.b).
legit=$(http_code "http://$PF_WAN_IP/login.php?nonce=$NONCE" 8)
if [ "$code" = "000" ]; then
  result TEST-12.a DET-02 PASS "Requête malveillante bloquée en ligne (IPS)" "aucune réponse (flux coupé)"
else
  result TEST-12.a DET-02 FAIL "Requête malveillante bloquée en ligne (IPS)" "réponse HTTP $code : non bloquée (mode IDS)"
fi
if [ "$legit" = "200" ]; then
  result TEST-12.b DET-02 PASS "Trafic légitime toujours servi après le blocage" "HTTP $legit"
else
  result TEST-12.b DET-02 FAIL "Trafic légitime toujours servi après le blocage" "HTTP $legit (blocage de l'hôte entier ?)"
fi
