# Projet Security 2026-2027 — Infrastructure de cybersécurité reproductible

PoC d'une organisation qui expose un service web tout en protégeant son SI interne : **WAN / DMZ / LAN** derrière **pfSense + Suricata**, services conteneurisés (**Nginx, DVWA, MariaDB, bastion SSH**), observabilité **Alloy → Loki → Grafana**, attaquant **Kali** borné au lab.

> GitHub décrit l'état attendu. Le lab matérialise l'état réel. Les tests apportent la preuve.

| Document | Contenu |
|---|---|
| [docs/architecture.md](docs/architecture.md) | Zones, adressage, fiches services, matrice des flux, défense en profondeur |
| [docs/risques-exigences.md](docs/risques-exigences.md) | Risque → exigence → contrôle → test → preuve |
| [docs/decisions.md](docs/decisions.md) | Security Decision Records |
| [docs/scenarios.md](docs/scenarios.md) | Scénarios et boucle de remédiation |
| [docs/reproductibilite.md](docs/reproductibilite.md) | Interventions manuelles, idempotence, versions |
| [docs/limites-backlog.md](docs/limites-backlog.md) | Limites connues, backlog résiduel |
| [RUNBOOK.md](RUNBOOK.md) | Exploitation au quotidien |
| [infra/pfsense/README.md](infra/pfsense/README.md) | Installation et versionnement de pfSense |

## Prérequis (hôte)
VirtualBox 7.x, Vagrant 2.4.x, `rsync`, `ssh`, `curl`, `jq`, `make`, `openssl`, Python 3 + PyYAML ; 16 Go de RAM ; ISO pfSense CE.

## Construire depuis un clone propre
```bash
git clone <dépôt> && cd <dépôt>
make secrets                              # .secrets/ : mots de passe, clé admin (jamais versionnés)
make pfsense-vm ISO=~/iso/pfSense-CE.iso  # réseaux VirtualBox + VM pfSense
#   -> installer et restaurer pfSense : infra/pfsense/README.md (MI-01, MI-02)
make up                                   # vm-lan, vm-dmz, kali (pfSense démarrée)
make deploy                               # services, secrets, init DVWA — idempotent
make validate                             # rapport PASS/FAIL : evidence/runs/<date>/report.md
```
Accès : Grafana `http://192.168.56.10:3000` (admin / `GRAFANA_ADMIN_PASSWORD` de `.secrets/lan.env`), site `http://192.168.100.2` depuis Kali, `https://192.168.56.254` pour pfSense.

## Redéployer, remettre à zéro, reconstruire
| Commande | Effet |
|---|---|
| `make deploy` | Applique la version courante du dépôt (rien ne change si rien n'a changé) |
| `make reset` / `make reset-full` | État connu : base réinitialisée / journaux compris |
| `make rebuild` | Détruit et recrée les VM Linux, redéploie, revalide, compare (REP-01) |
| `make idempotence` | Rejoue deploy + provisioning et vérifie l'absence de changement |
| `make s1` / `make s2` / `make s3` | Scénarios : segmentation · boucle IDS→IPS · compromission + confinement (`make s2-compare` pour le tableau avant/après ; S3 demande confirmation, `YES=1` pour l'auto) |
| `make remediation` | Boucle rejouable casser→réparer sur le filtrage de sortie (SEC-06) ; rétablit toujours l'état sain |
| `make lint` / `make policy` | Contrôles de la CI en local |

## Arborescence
```
Vagrantfile, lab.conf        VM Linux et plan d'adressage
infra/provision/             provisioning (routage via pfSense, verrouillage NIC Vagrant, Docker, filtrage de sortie)
infra/pfsense/               création de la VM, policy.yaml, custom.rules Suricata, config.xml (sanitize)
services/dmz/ services/lan/  Compose et configurations par zone
scripts/                     deploy, validate, reset, rebuild, idempotence, secrets
tests/probes/                sondes de validation (WAN, DMZ, LAN, poste admin)
tools/pfsense_config.py      sanitize / render / check du config.xml
evidence/                    rapports générés (runs/ non versionné ; copier les rapports de release)
```

## Sécurité du dépôt
Aucun secret versionné : `.secrets/` et les `.env` sont ignorés, le `config.xml` passe par `sanitize`, gitleaks contrôle tout l'historique en CI.
