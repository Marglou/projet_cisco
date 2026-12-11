# Analyse de risque légère et exigences

> Règle : **Risque → Exigence → Contrôle → Test → Preuve → Statut**. Cinq risques au plus, ceux qui justifient les contrôles mis en œuvre.

## 1. Actifs

| Actif | Zone | Pourquoi il compte |
|---|---|---|
| Données applicatives (MariaDB) | LAN | Confidentialité et intégrité des comptes |
| Capacité d'administration (bastion, pfSense, VM) | LAN | Qui la détient contrôle tout le SI |
| Journaux (Loki) | LAN | Seule base d'enquête après incident |
| Service exposé (Nginx / DVWA) | DMZ | Disponibilité du service public |
| Configuration versionnée + secrets | Dépôt / poste admin | Capacité de reconstruction et de confiance |

## 2. Risques

Échelle : 1 (faible) à 4 (critique). Gravité × vraisemblance, dans le contexte du lab.

| ID | Événement redouté | Impact | G | V | Exigences |
|---|---|---|---|---|---|
| R1 | Un attaquant d'Internet atteint directement un service interne | Compromission du LAN | 4 | 3 | SEC-01, SEC-02 |
| R2 | L'application exposée est compromise et sert de tremplin vers le LAN | Fuite de données, prise de l'administration | 4 | 4 | SEC-03, SEC-05, SEC-06 |
| R3 | L'administration est usurpée (mot de passe deviné, accès direct) | Contrôle total | 4 | 2 | SEC-04, SEC-07, SEC-08, MGMT-01 |
| R4 | Une attaque passe inaperçue, ou les traces sont lues ou falsifiées | Pas de réaction, pas d'enquête | 3 | 3 | DET-01, DET-02, OBS-01, OBS-02 |
| R5 | Le PoC ne peut pas être reconstruit à l'identique, ou un secret fuit dans le dépôt | Contrôles perdus en silence | 3 | 3 | REP-01, REP-02 |

## 3. Exigences, contrôles, tests

Statut : renseigné à partir du dernier `evidence/runs/*/report.md` (« À prouver » tant que le lab n'a pas tourné).

| ID | Exigence | Risque | Contrôle | Test | Preuve | Statut |
|---|---|---|---|---|---|---|
| SEC-01 | Le WAN n'initie aucune connexion vers le LAN | R1 | pfSense (blocage implicite WAN) | TEST-01 | sonde Kali + filterlog | À prouver |
| SEC-02 | Seuls 80/443 sont accessibles depuis le WAN, sans pages sensibles | R1 | NAT-01/02, Nginx | TEST-02 | nmap + codes HTTP | À prouver |
| SEC-03 | DMZ → LAN limité à 3306 et 3500 depuis vm-dmz | R2 | DMZ-01/02/99 | TEST-03 | sonde vm-dmz + filterlog | À prouver |
| SEC-04 | Administration de la DMZ uniquement par le bastion, par clé | R3 | bastion, `AllowUsers`, LAN-04 | TEST-06 | sonde poste admin + journal sshd | À prouver |
| SEC-05 | Une application compromise n'obtient que sa propre base | R2 | privilèges MariaDB, compte lié à l'IP | TEST-07 | `SHOW GRANTS`, `LOAD_FILE`, audit | À prouver |
| SEC-06 | Un conteneur ne sort que vers ses flux justifiés | R2 | `DOCKER-USER` / `INPUT` par conteneur | TEST-08 | sondes conteneurs + journal noyau | À prouver |
| SEC-07 | Les flux du LAN sont explicites (pas de LAN → any) | R3 | LAN-01…99 | TEST-13 | sondes vm-lan / poste admin | À prouver |
| SEC-08 | Aucune interface d'observabilité anonyme | R3 | Grafana sans anonyme | TEST-14.b | HTTP 401 | À prouver |
| MGMT-01 | La NIC de gestion Vagrant ne contourne pas pfSense | R3 | route + nftables | TEST-09 | sonde vm-dmz | À prouver |
| DET-01 | Une injection SQL sur DVWA est détectée | R4 | Suricata SID 9000001 | TEST-04 | alerte dans Loki | À prouver |
| DET-02 | Cette injection est bloquée en ligne sans couper le trafic légitime | R4 | Suricata inline, `drop` | TEST-12 | codes HTTP + `alert.action` | **FAIL attendu en J3** (IDS) → remédiation J4 |
| OBS-01 | Chaque action de test laisse une trace corrélable | R4 | Alloy → Loki → Grafana | TEST-10 | requêtes LogQL | À prouver |
| OBS-02 | La DMZ ne peut ni lire ni falsifier les journaux pare-feu | R4 | relais push seul, `ingest` imposé, Loki non publié | TEST-11, TEST-14.a | HTTP 404, label `ingest` | À prouver |
| REP-01 | Les contrôles reviennent à l'identique après reconstruction | R5 | Vagrant + deploy + validate | TEST-05 (`rebuild.sh`) | comparaison des rapports | À prouver |
| REP-02 | Aucun secret dans le dépôt ni son historique | R5 | `.gitignore`, `sanitize`, gitleaks | CI `secrets` + `policy` | journal CI | À prouver |

## 4. Risques résiduels acceptés

Voir [limites-backlog.md](limites-backlog.md) : flux DMZ → MariaDB en clair, sorties Internet de la DMZ pour le déploiement, HTTPS opaque pour Suricata, poste admin dans le LAN.
