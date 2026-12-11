#!/bin/bash
# Compte applicatif DVWA — moindre privilège (SEC-05). Exécuté une seule fois, à l'initialisation du volume.
#  - privilèges limités à la base dvwa : aucun privilège global (ni FILE, ni PROCESS, ni SUPER)
#    => une injection SQL ne peut ni lire de fichiers (LOAD_FILE) ni écrire sur disque (INTO OUTFILE)
#  - compte lié à l'IP source de vm-dmz : des identifiants volés sont inutilisables ailleurs
# Les privilèges CREATE/DROP sont nécessaires à la page d'initialisation de DVWA (setup.php).
set -euo pipefail
: "${DVWA_DB_PASSWORD:?}" "${DVWA_DB_ALLOWED_HOST:?}"

mariadb --protocol=socket -uroot -p"${MARIADB_ROOT_PASSWORD}" <<SQL
CREATE DATABASE IF NOT EXISTS dvwa CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'dvwa'@'${DVWA_DB_ALLOWED_HOST}' IDENTIFIED BY '${DVWA_DB_PASSWORD}';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, INDEX ON dvwa.* TO 'dvwa'@'${DVWA_DB_ALLOWED_HOST}';
SQL
echo "10-dvwa.sh : compte dvwa@${DVWA_DB_ALLOWED_HOST} créé"
