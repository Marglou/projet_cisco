# Rapport de projet — Lab réseau sécurisé reproductible

> Projet Cisco Security (M2). Services retenus : **SSH, Nginx, DVWA, MariaDB**.
> Ce rapport synthétise l'architecture, les mesures de sécurité et les preuves obtenues. Il renvoie aux documents de détail plutôt que de les recopier : [architecture.md](architecture.md), [risques-exigences.md](risques-exigences.md), [decisions.md](decisions.md), [scenarios.md](scenarios.md), [reproductibilite.md](reproductibilite.md), [limites-backlog.md](limites-backlog.md), [pilotage.md](pilotage.md), [ia-journal.md](ia-journal.md).

---

## 1. Objet et résultat

Le projet construit un petit système d'information cloisonné (WAN / DMZ / LAN), entièrement **reconstructible par le code**, et en démontre la sécurité par des **tests automatisés** qui produisent des **preuves horodatées**. La méthode suivie de bout en bout est : **Risque → Exigence → Contrôle → Test → Preuve → Statut**.

Résultats vérifiés (dernier état du lab) :

| Indicateur | Résultat | Preuve |
|---|---|---|
| Suite de validation complète | **60 PASS / 0 FAIL** | `evidence/runs/20261212-004140/report.md` |
| Idempotence (re-déploiement sans dérive) | **3 / 3** | `evidence/runs/idempotence-20261212-001243.md` |
| Reproductibilité REP-01 (destruction + reconstruction) | **PASS** (rapports identiques) | `rebuild.sh` → comparaison |
| Scénario S1 — segmentation | **33 PASS / 0 FAIL** | `evidence/scenarios/s1/` |
| Scénario S2 — détection puis blocage inline | boucle **IDS → IPS** complète | `evidence/scenarios/s2/` |
| Scénario S3 — compromission DVWA et confinement | **15 PASS / 0 FAIL** | `evidence/scenarios/s3/` |
| Remédiation rejouable SEC-06 (casser → réparer) | **4 / 0** | `evidence/scenarios/remediation/` |
| Secrets dans le dépôt | **aucun** | CI `secrets` + `policy`, `sanitize` |

---

## 2. Architecture

### 2.1 Principe

Trois zones, **une seule interface réseau de zone par VM**, de sorte que **tout flux inter-zones traverse pfSense** (filtrage + inspection Suricata). Les services exposés sont en DMZ ; les données et l'administration restent au LAN.

```
WAN 192.168.100.0/24        DMZ 10.10.10.0/24            LAN 192.168.56.0/24
  Kali (.50)  ──▶  pfSense + Suricata  ──▶  vm-dmz (.10)      vm-lan (.10)
                  WAN .2 / DMZ .254 / LAN .254   Nginx+DVWA      MariaDB, bastion SSH,
                                                 + Alloy          Alloy→Loki→Grafana
                                                                  poste admin = hôte (.1)
```

Schéma détaillé, flux et identifiants de règles : [architecture.md](architecture.md) §2–§5. Plan d'adressage : source unique [`lab.conf`](../lab.conf).

### 2.2 Choix structurants (Security Decision Records)

Les décisions sont tracées dans [decisions.md](decisions.md) :

- **SDR-001** — MariaDB au LAN, pas en DMZ : la base n'est jamais directement exposée ; seul le flux applicatif DVWA → 3306 la traverse.
- **SDR-002** — Journaux : relais Alloy **en écriture seule**, **Loki non publié** ; une DMZ compromise ne peut ni lire ni falsifier les journaux pare-feu.
- **SDR-003** — Inspection en clair sur le port 80 : Suricata voit le HTTP mais pas le HTTPS (limite assumée, cf. S3).
- **SDR-004** — La NIC NAT de Vagrant (gestion) est verrouillée pour ne pas contourner pfSense (MGMT-01).
- **SDR-005** — Filtrage de sortie **par conteneur** sur chaque VM (`DOCKER-USER`), car pfSense ne distingue pas deux conteneurs d'une même VM (même IP).
- **SDR-006** — IPS en mode **inline** plutôt que « legacy », pour bloquer au paquet sans couper le trafic légitime d'une même source.

---

## 3. Analyse de risque et exigences

Cinq risques retenus (ceux qui justifient les contrôles), détaillés dans [risques-exigences.md](risques-exigences.md) :

| Risque | Événement redouté | Exigences |
|---|---|---|
| R1 | Internet atteint directement un service interne | SEC-01, SEC-02 |
| R2 | L'application exposée sert de tremplin vers le LAN | SEC-03, SEC-05, SEC-06 |
| R3 | L'administration est usurpée | SEC-04, SEC-07, SEC-08, MGMT-01 |
| R4 | Une attaque passe inaperçue ; traces lues ou falsifiées | DET-01/02, OBS-01/02 |
| R5 | Reconstruction impossible ou fuite de secret | REP-01, REP-02 |

---

## 4. Durcissement par service

### 4.1 Nginx (DMZ, seul service publié) — SEC-02
Reverse-proxy unique devant DVWA ; **DVWA ne publie aucun port**. `server_tokens off`, pages d'installation (`setup.php`) refusées depuis le WAN, en-têtes de sécurité, TLS côté WAN. Preuve : nmap + codes HTTP (TEST-02).

### 4.2 DVWA (DMZ) — surface d'attaque volontaire, confinée
DVWA est l'application vulnérable **par conception**. La sécurité ne porte pas sur l'application mais sur son **confinement** : image **épinglée par digest** (`@sha256:563ed76f…`), aucune donnée sensible réelle, et un rayon d'action plafonné par SEC-05/SEC-06 (cf. S3).

### 4.3 MariaDB (LAN) — SEC-05
Compte applicatif **lié à l'IP** du conteneur DVWA, **droits limités à sa seule base**. Pas de privilège `FILE`, pas d'accès à `mysql.user`, root refusé depuis l'extérieur. Audit activé. Preuve : `SHOW GRANTS`, échec de `LOAD_FILE`, journal d'audit (TEST-07).

### 4.4 SSH / bastion (LAN) — SEC-04, MGMT-01
Administration par **bastion conteneurisé, clé seule** (mot de passe refusé), `AllowUsers` restreint, **rebond vers une seule destination** autorisée (`PermitOpen`). La NIC de gestion Vagrant est verrouillée pour ne pas contourner pfSense (SDR-004). Preuve : sonde poste admin, journal sshd, refus « administratively prohibited » (TEST-06, TEST-09).

### 4.5 Défense en profondeur réseau — SEC-01/03/06/07
pfSense : refus implicite WAN → LAN, flux DMZ → LAN limités à 3306/3500, flux LAN explicites (pas de `LAN → any`). Sur chaque VM, **filtrage de sortie par conteneur** (`LAB-EGRESS` dans `DOCKER-USER`), journalisé `LAB-EGRESS-DROP` (SDR-005).

La **politique pfSense est déclarée dans [`policy.yaml`](../infra/pfsense/policy.yaml)** et **vérifiée** contre le `config.xml` exporté par [`tools/pfsense_config.py`](../tools/pfsense_config.py) : l'intention est versionnée, revue, et toute dérive est détectée. Lors de la configuration initiale, l'outil a d'ailleurs détecté de vrais écarts de saisie (ports NAT, alias NTP, blocage RFC1918) qui ont été corrigés — illustration de la boucle test → écart → correction.

---

## 5. Détection et observabilité — DET-01/02, OBS-01/02

- **Chaîne** : Grafana **Alloy** (agent sur chaque VM) → **Loki** (non publié) → **Grafana**. Le relais DMZ est **en écriture seule** et le label `ingest` est **imposé côté serveur**, donc infalsifiable par la source (OBS-02, SDR-002).
- **Suricata** : WAN en **IPS inline**, DMZ en **IDS**. Règles personnalisées versionnées ([`custom.rules`](../infra/pfsense/suricata/custom.rules)) : SID 9000001–9000004 (attaques web, `drop`), SID 9000010 (tentative de rebond DMZ → LAN, `alert`).
- **Corrélation** : chaque action de test porte un *nonce* retrouvable dans Nginx, l'audit MariaDB et le pare-feu hôte, visualisé dans le panneau « Chronologie corrélée » de Grafana (OBS-01, TEST-10).

Un écart réel a été trouvé **en cherchant la preuve** : les alertes Suricata étaient tronquées par syslog. Elles ont été allégées, et le vérificateur refuse désormais une configuration qui les tronquerait.

---

## 6. Scénarios et boucle de remédiation

Déroulés complets et interprétations : [scenarios.md](scenarios.md).

### 6.1 S1 — Segmentation (33/0)
Démontre que le cloisonnement tient : Kali n'atteint que 80/443, la DMZ ne joint que 3306/3500, le LAN n'a pas de sortie libre. L'interprétation explique **quelle couche arrête quoi** et pourquoi certaines tentatives n'apparaissent pas dans `filterlog` (bloquées en amont sur l'hôte, SDR-005).

### 6.2 S2 — Détection → blocage inline (boucle de remédiation principale, DET-02)
C'est la boucle complète demandée par le sujet :

| Étape | Avant (IDS) | Après (IPS inline) |
|---|---|---|
| Injection SQL depuis Kali | servie (HTTP 302) | **jetée (aucune réponse)** |
| Action Suricata | `allowed` (em0 + em2) | **`blocked`** (em0 seulement) |
| Trafic légitime | HTTP 200 | HTTP 200 (pas de dommage collatéral) |
| Bilan validation | 59 / 1 | **60 / 0** |

La correction (`policy.yaml` : `wan: ips_inline` ; règles en `drop`) a été appliquée, re-déployée, re-testée, **et non-régressée**. En chemin, la bascule a cassé un autre test (TEST-10.b, qui s'appuyait sur la requête malveillante désormais bloquée) : il a été corrigé pour porter le *nonce* sur la requête légitime — exemple concret de l'utilité de la non-régression. Comparaison legacy vs inline : SDR-006.

### 6.3 S3 — Compromission de DVWA et confinement (15/0)
Attaque réaliste depuis Kali (**validation humaine requise avant toute action offensive**, garde-fou `make s3`). L'attaquant exploite DVWA, lit sa propre base (butin assumé, SDR-001), **mais tout le reste est barré** : `LOAD_FILE` à NULL, `mysql.user` illisible, root refusé (SEC-05), rebonds coupés par l'hôte (SEC-06). Point clé : l'attaque en HTTPS est **invisible à Suricata** (SDR-003) — c'est le confinement, pas la détection, qui limite la casse. L'intrusion reste **tracée** (IP réelle de Kali dans Nginx, rejets `LAB-EGRESS-DROP`, tentative root dans l'audit).

### 6.4 Remédiation rejouable SEC-06 (4/0)
Couple **casser → réparer** indépendant de pfSense : `break-egress.sh` efface la liste blanche de sortie (incident réaliste), la preuve montre l'écart, puis `fix-egress.sh` **relance le service versionné** `lab-docker-egress` (la correction vient du dépôt, pas d'un bricolage). Un garde-fou rétablit toujours le filtrage. Démontre la boucle de bout en bout, en direct, sans toucher au pare-feu.

---

## 7. Automatisation et reproductibilité — REP-01/02

- **IaC** : VirtualBox + Vagrant pour les VM Linux (provisioning scripté), pfSense créée par script puis configurée une fois et **versionnée via `config.xml`** (interventions manuelles recensées et minimisées, cf. [reproductibilite.md](reproductibilite.md)). Services en **Docker Compose, images épinglées**.
- **Orchestrateur** : `make up / deploy / validate / idempotence / rebuild`, plus `make s1 / s2 / s2-compare / s3 / remediation / release`.
- **Idempotence** : re-déploiement sans changement (conteneurs inchangés, base préservée, règles identiques) — 3/3.
- **REP-01** : `rebuild.sh` **détruit et reconstruit** les 3 VM Linux puis compare les rapports. Le premier rebuild a **échoué** et révélé un vrai défaut (clés d'hôte SSH épinglées empêchant la reconstruction, documenté L-10) ; après correctif, le second rebuild donne des **rapports identiques** → REP-01 PASS. C'est une preuve de reproductibilité obtenue par l'échec, pas affirmée.
- **REP-02 / secrets** : `.gitignore`, `sanitize` du `config.xml` (placeholders `__LAB_…__`), gitleaks en CI avec allowlist des seules données de test synthétiques. **Aucun secret** dans le dépôt ni l'historique.
- **CI** : ShellCheck, yamllint, hadolint, validation des configs, conformité `policy.yaml`, gitleaks, scan Trivy informatif.

---

## 8. Usage de l'IA — critique et borné

Conformément au sujet : l'IA a assisté sur l'automatisation, la robustesse défensive et les scénarios, mais **chaque action sur l'infrastructure a été validée par un humain** et **démontrée par les tests**. Le PoC est reconstructible **sans l'historique conversationnel** : tout ce qui est retenu est dans le dépôt. Les propositions corrigées ou rejetées sont tracées dans [ia-journal.md](ia-journal.md) et dans `CHANGELOG.md` (ex. sonde bastion, chemin de données Alloy, troncature syslog, clés d'hôte REP-01).

---

## 9. Limites et risques résiduels assumés

Détail et backlog : [limites-backlog.md](limites-backlog.md). Principaux points assumés :
- flux DMZ → MariaDB **en clair** dans le lab ;
- la DMZ a besoin d'une **sortie Internet** pour le déploiement (déploiement hors chemin d'attaque) ;
- **HTTPS opaque** à Suricata (SDR-003) — compensé par le confinement ;
- le **poste admin est dans le LAN** (modèle de lab).

Chacun est borné par au moins un autre contrôle et reste tracé.

---

## 10. Conclusion

Le lab atteint ses objectifs : un système cloisonné, durci par service, **observable**, dont la sécurité n'est pas affirmée mais **prouvée** par 60 contrôles verts, deux boucles de remédiation complètes et une reproductibilité démontrée par reconstruction (REP-01). La démarche « Risque → Exigence → Contrôle → Test → Preuve » relie chaque mesure à une preuve horodatée du dépôt, et l'usage de l'IA y est documenté et vérifié.
