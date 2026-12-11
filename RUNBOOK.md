# RUNBOOK — exploitation du PoC

## Démarrer / arrêter
1. `VBoxManage startvm lab-pfsense --type headless` ; attendre ~1 min (`https://192.168.56.254` répond).
2. `vagrant up vm-lan vm-dmz` (et `kali` pour les tests). Les conteneurs redémarrent seuls.
3. Contrôle : `make validate`.

Arrêt : `vagrant halt`, puis `VBoxManage controlvm lab-pfsense acpipowerbutton`.

## Vérifier l'état
| Question | Commande |
|---|---|
| Tout est-il conforme ? | `make validate` → `evidence/runs/<date>/report.md` |
| Les conteneurs tournent-ils ? | `vagrant ssh vm-lan -c 'sudo docker ps'` (idem vm-dmz) |
| pfSense dérive-t-il du dépôt ? | exporter, `sanitize`, `python3 tools/pfsense_config.py check …` |
| Que s'est-il passé ? | Grafana → *Lab Security* ; panneau « Chronologie corrélée » avec l'IP concernée |

## Accès d'administration
- vm-dmz : `ssh -F .secrets/ssh_config lab-dmz-admin` (rebond par le bastion, clé seule).
- vm-lan / Kali : `vagrant ssh <vm>` (plan de gestion hors bande, hôte uniquement).
- pfSense : `https://192.168.56.254`, uniquement depuis l'hôte (règle LAN-01).

## Incidents courants
| Symptôme | Cause probable | Action |
|---|---|---|
| `vagrant up` échoue sur `apt` | pfSense éteinte ou règles de sortie absentes | Démarrer pfSense ; vérifier LAN-05 / DMZ-04 |
| Kali ne joint plus rien après un test | Suricata en mode legacy a bloqué son IP | Services > Suricata > Blocks > *Clear* |
| Grafana vide pour pfSense | Syslog distant non configuré ou format non RFC 5424 | Status > System Logs > Settings ; TEST-10.a |
| Grafana vide pour Nginx | Relais 3500 injoignable | TEST-03.b ; `docker logs lab-alloy-dmz` |
| DVWA « Could not connect to the database » | MariaDB pas prête, ou IP source ≠ 10.10.10.10 | `make deploy` ; TEST-07.d ; userland-proxy désactivé ? |
| Base DVWA abîmée par un test | Normal (cible vulnérable) | `make reset` |
| TEST-01.0 en FAIL | Route Kali → LAN absente : le test serait biaisé | `vagrant provision kali` |

## Changements
Toute modification passe par une branche, une PR (modèle : objet, impact sécurité, tests, preuve) et une CI verte. Après fusion : `make deploy && make validate`, rapport joint à la PR ou à l'issue. Pour pfSense : modifier dans l'interface, exporter, `sanitize`, PR.

## Secrets
- Générés par `make secrets` dans `.secrets/` ; chaque VM ne reçoit que les siens au `deploy`.
- Rotation : supprimer `lan.env` **et** `dmz.env`, `make secrets`, `make reset-full` (MariaDB n'applique les mots de passe qu'à l'initialisation).
- Fuite suspectée dans git : rotation immédiate, puis nettoyage de l'historique.

## Preuves pour une soutenance ou une passation
`make release TAG=v1.0` : lance une validation fraîche et rassemble toutes les preuves
(validation, idempotence, rebuild/REP-01, versions, config.xml, scénarios) dans
`evidence/releases/<TAG>/RELEASE.md`. Le script **ne crée pas le tag** : il affiche la commande
`git tag -a … && git push origin …` à lancer une fois les PR fusionnées et `0 FAIL` obtenu.
