# Architecture et justifications

> Jalon J1 – CADRER. Ce document répond à : *que construit-on, où place-t-on chaque service, quels flux autorise-t-on, et pourquoi ?*
> Les décisions structurantes sont détaillées dans [decisions.md](decisions.md) (SDR), les risques et exigences dans [risques-exigences.md](risques-exigences.md).

## 1. Synthèse des décisions

| Décision | Choix | Raison principale |
|---|---|---|
| Zones | WAN / LAN / DMZ, **une seule NIC de zone par VM** | Tout flux inter-zones traverse pfSense (filtrage + inspection) |
| Pare-feu | pfSense, politique **déclarée dans `policy.yaml`** et vérifiée contre le `config.xml` exporté | L'intention est versionnée et revue ; la dérive est détectée en CI |
| Détection | Suricata (paquet pfSense) : WAN en IDS puis IPS inline, DMZ en IDS | Voit l'attaque entrante et la tentative de rebond sortant de la DMZ |
| Services | **Nginx + DVWA en DMZ**, **MariaDB + bastion SSH en LAN** | Exposé = DMZ ; données et administration = LAN |
| Administration | **Bastion SSH conteneurisé** (clé seule, rebond vers une seule destination) | Un point d'entrée d'administration unique, tracé |
| Observabilité | Grafana Alloy → Loki → Grafana, **Loki non publié**, relais DMZ **en écriture seule** | Une DMZ compromise ne peut ni lire ni falsifier les journaux pare-feu |
| Défense en profondeur | Filtrage de sortie **par conteneur** sur chaque VM (DOCKER-USER) | pfSense ne distingue pas deux conteneurs d'une même VM |
| Virtualisation | VirtualBox + Vagrant (VM Linux), pfSense créée par script | `vagrant destroy && vagrant up` = reconstruction mesurable |
| Orchestration | Docker Compose, images épinglées | Suffisant et reproductible ; Kubernetes hors socle |

## 2. Schéma

```mermaid
flowchart LR
  subgraph WAN["WAN 192.168.100.0/24 — Internet simulé"]
    KALI["Kali (attaquant)<br/>.50"]
  end
  PF{{"pfSense + Suricata<br/>WAN .2 · LAN .254 · DMZ .254"}}
  subgraph DMZ["DMZ 10.10.10.0/24"]
    subgraph VMD["vm-dmz .10"]
      NGINX["Nginx :80/:443<br/>seul service publié"]
      DVWA["DVWA<br/>aucun port publié"]
      ALD["Alloy (agent)"]
    end
  end
  subgraph LAN["LAN 192.168.56.0/24"]
    subgraph VML["vm-lan .10"]
      DB["MariaDB :3306"]
      BAS["Bastion SSH :2222"]
      ALL["Alloy relais<br/>:3500 push · :1514 syslog"]
      LOKI["Loki (non publié)"]
      GRAF["Grafana :3000"]
    end
    ADM["Poste admin = hôte .1"]
  end
  KALI -- "HTTP/HTTPS (NAT-01/02)" --> PF --> NGINX --> DVWA
  DVWA -. "3306 (DMZ-01)" .-> DB
  ALD -. "3500 push (DMZ-02)" .-> ALL
  PF -. "syslog 1514" .-> ALL
  ALL --> LOKI --> GRAF
  ADM -- "SSH 2222" --> BAS -. "22 (LAN-04)" .-> VMD
  ADM -- "3000" --> GRAF
```

Lecture : les flèches pleines sont les flux d'usage, les pointillés les **seuls** flux qui sortent de leur zone vers une zone plus sensible. Chacun porte l'identifiant de la règle pfSense qui l'autorise.

## 3. Plan d'adressage

Source unique : [`lab.conf`](../lab.conf).

| Zone | Réseau | Support VirtualBox | Équipement | IP |
|---|---|---|---|---|
| WAN | 192.168.100.0/24 | NAT Network `lab-wan` (sans DHCP) | passerelle VirtualBox / pfSense / Kali | .1 / .2 / .50 |
| LAN | 192.168.56.0/24 | Host-only (`vboxnet0`) | hôte-admin / vm-lan / pfSense | .1 / .10 / .254 |
| DMZ | 10.10.10.0/24 | Internal network `lab-dmz` | vm-dmz / pfSense | .10 / .254 |
| Compose DMZ | 172.30.10.0/24 (web), 172.30.12.0/24 (obs) | bridges Docker | nginx .5, dvwa .10, alloy .10 | fixes |
| Compose LAN | 172.30.20–22.0/24 (data, obs, admin) | bridges Docker | mariadb, loki/alloy/grafana, bastion | fixes |

Choix motivés :
- **LAN en 192.168.56.0/24** : plage host-only autorisée par défaut par VirtualBox 7 sous Linux (pas de `networks.conf` à modifier) et réutilisée telle quelle par Vagrant. La passerelle pfSense est en `.254` parce que Vagrant attribue `.1` à l'hôte.
- **IP de conteneurs fixes** : les listes blanches de sortie (couche hôte) visent un conteneur précis, pas un sous-réseau.
- **Ports publiés liés à l'IP de zone** (`10.10.10.10:80`, `192.168.56.10:3306`...) : jamais exposés sur la NIC de gestion Vagrant.

## 4. Principe de placement

Deux questions par service : *qui doit pouvoir l'atteindre ?* et *si ce service est compromis, que peut atteindre l'attaquant ?*

| Sens | Politique |
|---|---|
| WAN → DMZ | Uniquement ce qui est publié (80/443 vers vm-dmz) |
| WAN → LAN | Jamais |
| DMZ → LAN | Deux flux, port par port, IP par IP (3306, 3500) |
| LAN → DMZ | Web pour recette ; SSH **uniquement depuis le bastion** |
| LAN → pfSense | Administration **uniquement depuis le poste admin** |
| Sorties Internet | 80/443 vers des adresses non privées, pour les mises à jour |

Différence majeure avec la v0 : le LAN n'a plus de règle « LAN → any ». Un LAN de confiance totale est précisément ce qu'un attaquant ayant pris pied dans le LAN exploite.

## 5. Fiches services

### Nginx — reverse proxy (DMZ)
- **Rôle** : seul point d'exposition. TLS (certificat autosigné généré sur la VM), journal JSON, limitation du débit sur `login.php`, en-têtes de sécurité, `server_tokens off`.
- **Flux** : WAN → 80/443 (NAT-01/02) ; Nginx → DVWA par le réseau Compose interne.
- **Risques** : exposition de pages d'administration, divulgation de version, force brute.
- **Contrôles** : pages `setup.php`, `phpinfo.php`, `config/` refusées hors LAN ; conteneur `read_only`, capacités minimales.
- **Observation** : `app="nginx"` dans Loki, avec l'IP source réelle (pas de SNAT sur le port forward, Docker sans userland-proxy).
- **Tests** : TEST-02.a–e, TEST-10.b.

### DVWA — application vulnérable (DMZ)
- **Rôle** : cible pédagogique, vulnérable par conception. Placée là où sa compromission coûte le moins.
- **Flux** : uniquement Nginx → DVWA en entrée ; DVWA → MariaDB 3306 en sortie (seul flux autorisé par l'hôte **et** par pfSense).
- **Risques** : injection SQL, injection de commande, rebond vers le LAN.
- **Contrôles** : aucun port publié ; filtrage de sortie du conteneur ; compte MariaDB sans privilège global ; capacités Linux réduites.
- **Observation** : Suricata (SID 9000001–9000004), Nginx, rejets de sortie du noyau (`app="host-firewall"`).
- **Tests** : TEST-04, TEST-07, TEST-08, TEST-12.

### MariaDB — données (LAN)
- **Rôle** : base de DVWA. Les données sont l'actif le plus précieux : elles vont dans la zone la plus protégée.
- **Flux** : 3306 depuis `10.10.10.10` seulement (pfSense DMZ-01) ; aucun autre client.
- **Risques** : lecture de fichiers ou exfiltration via injection SQL, réutilisation des identifiants volés.
- **Contrôles** : compte `dvwa@10.10.10.10` limité à `dvwa.*` (ni `FILE`, ni accès à `mysql.*`) ; `root` limité à `localhost` ; `skip-name-resolve`, `local-infile=0` ; audit des connexions.
- **Observation** : `app="mariadb-audit"` (connexions refusées).
- **Tests** : TEST-03.a, TEST-07, TEST-10.d.

### SSH — bastion (LAN)
- **Rôle** : unique point d'entrée de l'administration de la DMZ. Image construite dans le dépôt (Alpine + OpenSSH) : chaque option est lisible.
- **Flux** : poste admin → 2222 ; bastion → `10.10.10.10:22` (pfSense LAN-04 et liste blanche hôte).
- **Risques** : force brute, vol de mot de passe, rebond arbitraire.
- **Contrôles** : clé seule, un compte `jump` sans shell, `PermitOpen 10.10.10.10:22`, pas de TTY, cryptographie moderne ; sur vm-dmz, `AllowUsers admin@192.168.56.10`.
- **Observation** : `app="sshd"` (empreinte de la clé utilisée), `app="sshd-dmz"`.
- **Tests** : TEST-06, TEST-03.c (la DMZ ne peut pas l'atteindre), TEST-10.c.

### Chaîne d'observabilité (LAN)
- **Alloy (vm-lan)** reçoit le syslog pfSense (UDP 1514), offre à la DMZ une API **push seule** (3500) et lit les journaux locaux. Il impose le label `ingest` : une ligne venue de la DMZ est toujours `ingest="dmz-push"`, quoi qu'elle prétende.
- **Loki** n'a aucun port publié. **Grafana** est authentifié (pas d'anonyme) et provisionné depuis le dépôt (source de données + tableau de bord).
- **Tests** : TEST-10, TEST-11, TEST-14.

## 6. Matrice des flux

| # | Source | Destination | Port | Décision | Règle | Justification |
|---|---|---|---|---|---|---|
| F1 | WAN | IP WAN → vm-dmz | 80, 443 | Autorisé (NAT) | NAT-01/02 | Seul service publié |
| F2 | WAN | LAN, pfSense, DMZ hors F1 | tous | **Bloqué** | implicite | SEC-01, SEC-02 |
| F4 | vm-dmz | vm-lan | 3306 | Autorisé | DMZ-01 | DVWA → base |
| F5 | vm-dmz | vm-lan | 3500 | Autorisé | DMZ-02 | Journaux, push seul |
| F6 | LAN | vm-dmz | 80, 443 | Autorisé | LAN-03 | Recette |
| F7 | vm-lan (bastion) | vm-dmz | 22 | Autorisé | LAN-04 | Administration |
| F8 | poste admin | pfSense | 22, 443 | Autorisé | LAN-01 | Administration pfSense |
| F9 | LAN, vm-dmz | pfSense | 53, 123 | Autorisé | LAN-02, DMZ-03 | DNS, NTP (horloge commune) |
| F10 | LAN, vm-dmz | Internet (hors RFC 1918) | 80, 443 | Autorisé | LAN-05, DMZ-04 | Paquets, images (limite L-04) |
| — | DMZ | tout le reste | tous | **Bloqué, journalisé** | DMZ-99 | Anti-rebond (SEC-03) |
| — | LAN | tout le reste | tous | **Bloqué, journalisé** | LAN-99 | Moindre privilège |
| — | pfSense | vm-lan | 1514/udp | Sortant du pare-feu | — | Syslog |

Chaque ligne « Bloqué » est éprouvée par une sonde de `validate.sh` ; chaque ligne « Autorisé » est une règle de [`policy.yaml`](../infra/pfsense/policy.yaml), vérifiée contre `config.xml`.

## 7. Défense en profondeur : qui arrête quoi

| Couche | Mécanisme | Ce qu'elle arrête | Preuve |
|---|---|---|---|
| Réseau | pfSense (politique par zone) | Flux inter-zones non justifiés | TEST-01, 02, 03, 13 |
| Détection réseau | Suricata | Attaques web en clair, rebond DMZ → LAN | TEST-04, 12 |
| Hôte | `DOCKER-USER` + `INPUT` par conteneur | Un conteneur compromis qui sort de sa liste blanche (y compris vers sa propre VM) | TEST-08 |
| Hôte | NIC de gestion Vagrant verrouillée | Contournement de pfSense par la NAT VirtualBox | TEST-09 |
| Conteneur | `cap_drop`, `no-new-privileges`, `read_only`, limites mémoire/PID | Escalade, épuisement de ressources | revue de `compose.yaml` |
| Application | Nginx (pages sensibles, débit) | Accès à l'installation, force brute | TEST-02.d |
| Données | Privilèges MariaDB, compte lié à l'IP | Lecture de fichiers, réutilisation d'identifiants | TEST-07 |
| Traces | Relais en écriture seule, `ingest` imposé | Lecture ou falsification des journaux depuis la DMZ | TEST-11 |

## 8. Choix techniques

- **Docker Compose plutôt que Kubernetes** : hors socle, coûteux en RAM, inutile pour 8 conteneurs.
- **VirtualBox + Vagrant** : multiplateforme pour le groupe ; `vagrant destroy/up` rend la reconstruction mesurable. pfSense n'a pas de box officielle : réseaux et VM créés par [`create-vm.sh`](../infra/pfsense/create-vm.sh), installation et restauration recensées comme interventions manuelles.
- **Grafana Alloy plutôt que Promtail** : Promtail est en fin de vie ; Alloy est son successeur et sait servir de relais d'ingestion (`loki.source.api`).
- **Loki plutôt qu'ELK** : quelques centaines de Mo au lieu de plusieurs Go.
- **Suricata en paquet pfSense** : inspection sur les interfaces du pare-feu, mode inline disponible pour la démonstration IPS.
- **Bastion maison plutôt qu'une image tierce** : 15 lignes de Dockerfile et une configuration entièrement lisible, testée en CI (`sshd -t`).

## 9. Budget mémoire

| VM | RAM |
|---|---|
| pfSense + Suricata | 1,5 Go |
| vm-lan (MariaDB, bastion, Loki, Alloy, Grafana) | 2 Go |
| vm-dmz (Nginx, DVWA, Alloy) | 1 Go |
| Kali | 2 Go |
| **Total lab** | **6,5 Go** (+ ~4 Go pour l'hôte) |

Le lab tient sur un PC de 16 Go ; un second PC sert au déploiement propre depuis `git clone` (preuve de reproductibilité, REP-01).

## 10. Évolutions par rapport à la v0

| v0 | Ici | Pourquoi |
|---|---|---|
| LAN → toutes zones autorisé | Flux LAN explicites, admin pfSense réservée au poste admin | Moindre privilège aussi à l'intérieur |
| Loki publié en 3100 pour la DMZ | Loki non publié, relais Alloy en push seul, `ingest` imposé | Une DMZ compromise ne lit ni ne falsifie les traces |
| Promtail | Alloy | Promtail en fin de vie |
| SSH « service » sur 2222 sans rôle précis | Bastion : seul chemin d'administration vers la DMZ | Rôle sécurité clair et testable |
| « Une NIC par VM » | Constat : Vagrant impose une NIC NAT → verrouillée (SDR-004) | Le principe de la v0 n'était pas tenu en pratique |
| Contrôles uniquement sur pfSense | + filtrage par conteneur, privilèges MariaDB, durcissement Compose | pfSense ne voit pas l'intérieur d'une VM |
| Réseaux 10.10.20.0/24 en host-only | 192.168.56.0/24 | Plage autorisée par défaut par VirtualBox 7 |
