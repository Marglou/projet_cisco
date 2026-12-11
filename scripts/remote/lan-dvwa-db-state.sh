# shellcheck shell=bash disable=SC2154
# Exécuté sur vm-lan (root). Affiche le nombre de tables de la base dvwa (0 = à initialiser).
set -euo pipefail
docker exec -i lab-mariadb sh -c 'exec mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -N -B' <<'SQL'
SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'dvwa';
SQL
