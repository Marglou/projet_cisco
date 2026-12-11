# Security Decision Records

Format court : contexte, décision, alternatives écartées, conséquences. Une SDR se modifie par PR.

## SDR-001 — MariaDB dans le LAN, pas en DMZ
- **Contexte** : DVWA a besoin d'une base ; DVWA sera compromise (c'est son rôle).
- **Décision** : MariaDB dans le LAN, joignable en 3306 depuis la seule IP de vm-dmz, compte applicatif sans privilège global et lié à cette IP.
- **Écarté** : MariaDB en DMZ (aucun flux DMZ → LAN, mais les données vivraient dans la zone la plus exposée) ; zone « données » dédiée (une interface pfSense de plus, gain faible pour le lab).
- **Conséquences** : un flux DMZ → LAN existe et doit être surveillé ; un attaquant ayant pris DVWA lit la base `dvwa`, et rien d'autre (TEST-07).

## SDR-002 — Journaux : relais en écriture seule, Loki non publié
- **Contexte** : Loki fonctionne en push ; la DMZ doit envoyer ses journaux au LAN. Publier Loki (3100) donnerait aussi à la DMZ la lecture de **tous** les journaux, et la possibilité d'en injecter de faux.
- **Décision** : Alloy sur vm-lan expose uniquement l'API de push (3500), réétiquette tout ce qui en vient (`ingest="dmz-push"`) ; Loki n'a pas de port publié ; les tableaux de bord pfSense filtrent sur `ingest="syslog"`.
- **Écarté** : Loki publié (lecture + falsification possibles) ; collecte en pull depuis le LAN (ouvre un flux LAN → DMZ et un service dans la DMZ).
- **Conséquences** : la DMZ peut encore inonder ou falsifier **ses propres** journaux (Nginx) ; elle ne peut plus se faire passer pour pfSense (TEST-11).

## SDR-003 — Inspection en clair sur le port 80
- **Contexte** : Nginx termine TLS sur vm-dmz ; Suricata, sur pfSense, ne voit que du chiffré en 443.
- **Décision** : publier 80 et 443 ; les démonstrations IDS/IPS se font sur 80 ; la vue applicative (journal Nginx) couvre les deux.
- **Écarté** : redirection 80 → 443 (Suricata aveugle) ; déchiffrement sur pfSense (lourd, hors périmètre).
- **Conséquences** : limite assumée et documentée ; en production, capteur après la terminaison TLS ou WAF sur le reverse proxy.

## SDR-004 — La NIC NAT de Vagrant est verrouillée
- **Contexte** : Vagrant impose une NIC NAT sur chaque VM. Elle offre une route vers Internet **et** vers l'hôte (10.0.2.2), qui est le poste admin du LAN : un contournement complet de pfSense.
- **Décision** : sur chaque VM, pas de route par défaut ni de DNS sur cette NIC ; nftables n'y laisse passer que SSH entrant depuis 10.0.2.2 et le DHCP.
- **Écarté** : abandonner Vagrant (perte de la reconstruction en une commande).
- **Conséquences** : `vagrant ssh` reste disponible (plan de gestion hors bande, limité à l'hôte) ; TEST-09 le vérifie à chaque validation.

## SDR-005 — Filtrage de sortie par conteneur sur les VM
- **Contexte** : tous les conteneurs d'une VM sortent avec l'IP de la VM : pfSense ne peut pas distinguer DVWA de Nginx.
- **Décision** : chaîne `LAB-EGRESS` dans `DOCKER-USER` (liste blanche par IP de conteneur) et `LAB-EGRESS-IN` (aucun conteneur ne joint sa propre VM), journalisées.
- **Conséquence notable** : une tentative de rebond depuis DVWA est arrêtée **avant** pfSense et n'apparaît donc pas dans filterlog ; d'où la collecte du journal noyau de vm-dmz (`app="host-firewall"`).

## SDR-006 — IPS en mode inline plutôt que « legacy »
- **Contexte** : le mode legacy bloque l'**hôte** source après une alerte ; le mode inline coupe le **flux** fautif.
- **Décision** : viser le mode inline (cartes Intel 82540EM émulées, pilote `em`, compatible netmap). Le mode legacy reste la solution de repli, documentée.
- **Conséquences** : en legacy, un client légitime derrière la même IP que l'attaquant est bloqué aussi (TEST-12.b en FAIL) : c'est un résultat à commenter, pas à masquer.
