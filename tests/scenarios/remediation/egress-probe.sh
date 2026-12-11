# shellcheck shell=bash disable=SC2154
# Exécuté sur vm-dmz (root). Mesure, DU POINT DE VUE DU CONTENEUR DVWA, ce que le filtrage de
# sortie de l'hôte autorise. Émet INTERNET / LANSSH / MARIADB = OPEN|CLOSED. Concaténé derrière lab.conf.
dvwa_tcp() { # HÔTE PORT
  if docker exec lab-dvwa timeout 3 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; then echo OPEN; else echo CLOSED; fi
}
printf 'INTERNET=%s\n' "$(dvwa_tcp 1.1.1.1 443)"        # doit être CLOSED (aucune sortie Internet)
printf 'LANSSH=%s\n'   "$(dvwa_tcp "$VM_LAN_IP" 22)"    # doit être CLOSED (pas de rebond SSH)
printf 'MARIADB=%s\n'  "$(dvwa_tcp "$VM_LAN_IP" 3306)"  # doit rester OPEN (seul flux autorisé)
