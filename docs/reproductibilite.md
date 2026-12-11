# Reproductibilité

> « La reproductibilité est une propriété démontrée, pas une déclaration. »

## 1. État initial documenté
- Hôte Linux, Windows ou macOS avec VirtualBox 7.x, Vagrant 2.4.x, `rsync`, `ssh`, `curl`, `jq`, `make`, Python 3 + PyYAML, `openssl`.
- ISO pfSense CE (version notée ci-dessous).
- Dépôt cloné au tag évalué ; aucun fichier hors dépôt sauf `.secrets/` (généré).

## 2. Procédure
`make secrets` → `make pfsense-vm ISO=…` → MI-01, MI-02 → `make up` → `make deploy` → `make validate`. Détail : [README](../README.md).

## 3. Interventions manuelles (réduites au strict minimum)

| ID | Intervention | Pourquoi elle reste manuelle | Durée estimée |
|---|---|---|---|
| MI-01 | Installation de pfSense depuis l'ISO + affectation des interfaces en console | Pas de box Vagrant officielle ; installeur interactif | 10 min |
| MI-02 | Restauration du `config.xml` rendu (Diagnostics > Backup & Restore) | Pas d'API native ; la restauration réinstalle Suricata | 5 min |
| MI-03 | Copie de `custom.rules` dans Suricata après modification | Règles stockées dans `config.xml` ; la CI détecte l'écart | 2 min |
| MI-04 | (facultatif) Route hôte vers la DMZ : `sudo ip route add 10.10.10.0/24 via 192.168.56.254` | Nécessite les droits root sur l'hôte | 1 min |

Pistes pour réduire MI-01/02 : chargement automatique du `config.xml` depuis un disque USB virtuel au premier démarrage (External Config Loader de pfSense), à évaluer.

## 4. Idempotence
`make idempotence` rejoue `deploy.sh` et le provisioning, et compare : identifiants de conteneurs, état de la base DVWA, règles nftables/iptables. Limites connues : le provisioning réexécute `apt` et redémarre des services (idempotent dans le résultat, pas dans les actions) ; le certificat TLS change après un `rebuild`.

## 5. Reset et replay
- `make reset` : conteneurs DMZ recréés, base MariaDB réinitialisée, journaux conservés (pour comparer avant/après).
- `make reset-full` : tout, journaux compris.
- Replay : `make validate` après reset ; comparer les deux `results.tsv`.

## 6. Reconstruction (REP-01)
`make rebuild` : destroy + up + deploy + validate, puis tableau des durées et comparaison avec la validation précédente (`evidence/runs/<run>/rebuild.md`). À faire au moins une fois sur le **second PC** depuis un clone propre.

## 7. Versions

| Composant | Version | Épinglage |
|---|---|---|
| pfSense CE | **2.7.2-RELEASE (amd64)**, FreeBSD 14.0-CURRENT, build du 6 déc. 2023 (config.xml version 23.3) | ISO archivée par l'équipe |
| Suricata (paquet pfSense) | **7.0.8_1** (`suricata`, relevé dans `config.xml`) | suit pfSense |
| Box Debian | `debian/bookworm64`, version à relever | `box_version` à fixer dans le Vagrantfile après le 1er `up` |
| Box Kali | `kalilinux/rolling`, version à relever | idem |
| Docker Engine | relevé par `record-versions.sh` | `DOCKER_VERSION` (facultatif) dans `docker.sh` |
| nginx | 1.28-alpine | tag |
| DVWA | `ghcr.io/digininja/dvwa@sha256:563ed76f…9d1d` | épinglé par digest (surcharge : `DVWA_IMAGE` dans `dmz.env`) |
| MariaDB | 11.4 (LTS) | tag |
| Grafana / Loki / Alloy | 12.0.0 / 3.5.0 / v1.9.0 | tags |
| Bastion | alpine:3.22 + openssh | tag de base |

Chaque `deploy` écrit `evidence/versions/<horodatage>.txt` avec les digests réellement exécutés : c'est la référence pour figer les digests avant la release.
