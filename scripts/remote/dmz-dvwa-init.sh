# shellcheck shell=bash disable=SC2154
# Exécuté sur vm-dmz (root). Automatise « Create / Reset Database » de DVWA (setup.php, jeton CSRF).
# On s'adresse directement au conteneur (172.30.10.10) : setup.php est interdit hors LAN par Nginx.
set -euo pipefail
BASE=http://172.30.10.10
jar=$(mktemp)
trap 'rm -f "$jar"' EXIT

for _ in $(seq 1 30); do
  curl -sf -o /dev/null "$BASE/setup.php" && break
  sleep 2
done
token=$(curl -s -c "$jar" -b "$jar" "$BASE/setup.php" | sed -n "s/.*name='user_token' value='\([a-f0-9]*\)'.*/\1/p" | head -n1)
[ -n "$token" ] || { echo "DVWA : jeton CSRF introuvable sur setup.php" >&2; exit 1; }

# DVWA répond par 302 -> setup.php : le message de résultat est sur la page suivante (-L)
out=$(curl -s -L -c "$jar" -b "$jar" \
  --data-urlencode "create_db=Create / Reset Database" \
  --data-urlencode "user_token=$token" \
  "$BASE/setup.php")
if grep -Eqi "setup successful|database has been created" <<<"$out"; then
  echo "DVWA : base initialisée"
else
  echo "DVWA : échec de l'initialisation" >&2
  # shellcheck disable=SC2001
  sed -e 's/<[^>]*>//g' <<<"$out" | grep -Ei "error|denied|could not" | head -n 5 >&2
  exit 1
fi
