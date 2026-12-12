# RUNBOOK — exploitation du PoC

## Aide-mémoire des commandes

> Toutes les commandes `make` se lancent depuis la racine du dépôt. pfSense doit
> tourner **avant** `make up` : c'est la passerelle des VM.

### Première mise en route (une seule fois)
```bash
# Prérequis hôte : VirtualBox, Vagrant, rsync, ssh, curl, jq, make, python3+PyYAML, openssl
make secrets                              # génère .secrets/ (clés, mots de passe)
make pfsense-vm ISO=/chemin/pfSense.iso   # crée la VM pare-feu
# → installer + configurer pfSense à la main : voir infra/pfsense/README.md
make up                                   # crée vm-lan, vm-dmz, kali (20–30 min la 1re fois)
make deploy                               # déploie les conteneurs (MariaDB, Nginx, DVWA, bastion, observabilité)
make validate                             # lance les 60 contrôles → evidence/runs/<date>/report.md
```

### Lancer (au quotidien)
```bash
VBoxManage startvm lab-pfsense --type headless        # démarrer le pare-feu
until ping -c1 -W2 192.168.56.254 >/dev/null; do sleep 5; done   # attendre qu'il réponde
make up            # démarre/relance vm-lan, vm-dmz, kali (les conteneurs repartent seuls)
make validate      # vérifier que tout est conforme (60/60 attendu)
```

### Utiliser
```bash
make s1            # scénario 1 — segmentation (preuves dans evidence/scenarios/s1/)
make s2            # scénario 2 — détection puis blocage inline (IDS→IPS)
make s2-compare    # tableau avant/après du scénario 2
make s3            # scénario 3 — compromission DVWA (demande une confirmation : action offensive)
make remediation   # boucle casser → réparer du filtrage de sortie (SEC-06)
make idempotence   # re-déploiement sans dérive (3/3 attendu)
make reset         # réinitialise la base DVWA après un test destructif
```
Grafana : `http://192.168.56.10:3000` (admin / `GRAFANA_ADMIN_PASSWORD` dans `.secrets/lan.env`),
tableau « Lab Security », panneau « Chronologie corrélée ».
Admin DMZ : `ssh -F .secrets/ssh_config lab-dmz-admin`. pfSense : `https://192.168.56.254` (depuis l'hôte).

### Fermer
```bash
vagrant halt                                   # éteint vm-lan, vm-dmz, kali
VBoxManage controlvm lab-pfsense acpipowerbutton   # éteint le pare-feu en dernier
```
Pour tout détruire et repartir de zéro (les VM se recréent au prochain `make up`) :
```bash
vagrant destroy -f     # supprime les 3 VM Linux (pfSense conservée)
make rebuild           # détruit, reconstruit, redéploie et re-valide (preuve REP-01)
```

### Régénérer le rapport PDF
```bash
make rapport           # diagrammes .d2 → PDF + compilation docs/rapport.tex → docs/rapport.pdf
```

---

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
