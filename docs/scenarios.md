# Scénarios de sécurité

Périmètre : **uniquement** les machines du lab (Kali → IP WAN de pfSense, vm-dmz, vm-lan). Aucune cible extérieure.
Chaque scénario suit : action → trace (Loki/Grafana) → interprétation. Les résultats vont dans `evidence/scenarios/`.

> Les trois scénarios sont automatisés dans `tests/scenarios/` : `make s1` (segmentation), `make s2` (capture de l'état Suricata courant, puis `make s2-compare` pour le tableau avant/après), `make s3` (compromission + confinement). La bascule IDS↔IPS de S2 reste une action manuelle dans pfSense (MI-03) : S2 capture l'état courant et l'étiquette automatiquement.

## S1 — Segmentation (scénario commun 1)
- **But** : prouver SEC-01, SEC-02, SEC-03, SEC-06.
- **Action** : depuis Kali, tentatives vers le LAN et l'admin pfSense ; depuis vm-dmz, tentatives vers les ports LAN non autorisés ; depuis le conteneur DVWA, tentatives de sortie.
- **Déjà automatisé** : TEST-01, 02, 03, 08 de `validate.sh`.
- **Trace attendue** : panneau « Tentatives DMZ → LAN bloquées » et « Top des flux bloqués » ; `app="host-firewall"` pour les sorties de conteneurs.

### Interprétation
Le cloisonnement repose sur **deux couches distinctes**, et c'est leur séparation qui explique la lecture des journaux.

- **Couche pare-feu (pfSense)** — arrête tout ce qui **traverse une zone**. Les tentatives Kali (WAN) → LAN ou → administration de pfSense (TEST-01), et les tentatives de la VM vm-dmz elle-même → LAN:22/3000 (TEST-03), sont rejetées par les règles d'interface. Elles apparaissent dans Loki sous `app="filterlog"` (panneaux « Blocages par interface » et « Tentatives DMZ → LAN bloquées »).
- **Couche hôte (iptables sur vm-dmz / vm-lan)** — arrête ce qui part **d'un conteneur**. Les tentatives du conteneur DVWA → Internet ou → ports LAN non autorisés (TEST-08) sont coupées par la chaîne `LAB-EGRESS` et tracées sous `app="host-firewall"` (préfixe `LAB-EGRESS-DROP`).

**Pourquoi certaines tentatives n'apparaissent pas dans filterlog (SDR-005).** Tous les conteneurs d'une même VM sortent avec **l'adresse IP de la VM** : pfSense ne peut pas les distinguer les uns des autres, ni appliquer une règle « ce conteneur-ci n'a droit qu'à MariaDB ». La restriction par conteneur doit donc vivre **sur l'hôte**, en amont de pfSense. Conséquence directe : une sortie de conteneur interdite est jetée par l'hôte **avant** d'atteindre pfSense, donc elle est absente de `filterlog` et visible uniquement dans `host-firewall`. Ce n'est pas un trou de traçabilité mais la signature des deux couches : à l'oral, montrer la même intention (« un conteneur compromis ne doit pas rebondir ») prise en charge par pfSense entre zones et par l'hôte à l'intérieur d'une zone.

> Nuance à assumer : un flux conteneur → conteneur **dans la même VM** (réseaux Compose internes) n'est vu ni par pfSense ni par `LAB-EGRESS` (qui ne filtre que la sortie de la VM). C'est voulu — la segmentation fine intra-VM relève du découpage en réseaux Compose, pas du pare-feu — et c'est cohérent avec le périmètre de SEC-06.

## S2 — Suricata IDS puis IPS (scénario commun 2) — **boucle de remédiation**
- **But** : DET-01 puis DET-02.
- **Action** : la requête d'injection SQL caractérisée émise par la sonde Kali de `validate.sh` (TEST-04 / TEST-12), rejouée dans les deux modes.
- **Boucle** :

| Étape | Contenu |
|---|---|
| TEST | `validate.sh` en mode IDS |
| ÉCART | TEST-12.a FAIL : la requête obtient une réponse HTTP |
| PREUVE | alerte SID 9000001 `action=allowed` dans Grafana + rapport `evidence/runs/…` |
| ANALYSE | l'IDS détecte mais ne protège pas : DET-02 non satisfaite |
| CORRECTION | `custom.rules` : `alert` → `drop` pour 9000001–9000004 ; interface WAN en mode inline |
| COMMIT / PR | PR « Suricata : bascule IPS », liée à l'issue d'écart, avec la preuve avant |
| REDÉPLOIEMENT | copie des règles dans pfSense (MI-03), export + `sanitize` du config.xml, CI `policy` verte |
| RETEST | `validate.sh` : TEST-12.a PASS (`action=blocked`) |
| NON-RÉGRESSION | tous les autres tests inchangés, TEST-12.b PASS (trafic légitime servi) |

### Interprétation (legacy vs inline, SDR-006)
Observé sur le lab (`make s2-compare`) : en IDS la requête malveillante obtient **HTTP 302** et l'alerte porte `action=allowed` ; en IPS inline elle obtient **HTTP 000** (aucune réponse) avec `action=blocked`, tandis que le trafic légitime reste à **HTTP 200**. L'écart DET-02 passe de FAIL à PASS sans dommage collatéral.

Suricata offre deux façons de bloquer, et le choix n'est pas neutre :

| | **Legacy** (pf table + snort2c) | **Inline** (netmap, retenu) |
|---|---|---|
| Mécanisme | Suricata détecte, puis **ajoute l'IP de l'offenseur** à une table que pfSense bloque | Suricata est **dans le chemin du paquet** et jette le paquet fautif |
| Granularité | **l'adresse IP entière**, pour une durée (*Remove Blocked Hosts* = 15 min) | **le paquet / le flux** ; le reste du trafic de la même IP passe |
| Effet sur le témoin légitime | **le coupe aussi** : une requête saine depuis Kali serait bloquée → TEST-12.b échouerait | intact : TEST-12.b reste à 200 |
| Instant du blocage | *après* détection (quelques paquets peuvent passer) | dès le paquet déclencheur |
| Risque | faible sur la disponibilité du chemin, mais punit toute l'IP | dépend de netmap : **checksum offload à désactiver**, et si une carte virtuelle ne le gère pas l'interface ne démarre pas ; Suricata est sur le chemin (coût CPU, point de panne) |

**Choix du lab : inline**, parce que DET-02 exige explicitement de bloquer l'attaque **sans couper le trafic légitime** — ce que le mode legacy, qui bannit l'IP source entière, ne permet pas de démontrer. Repli documenté si netmap pose problème sur VirtualBox : revenir en legacy et acter la limite (le témoin légitime serait alors coupé le temps du bannissement). À l'oral, c'est l'argument clé : on ne choisit pas « le plus fort » mais celui qui satisfait l'exigence, preuve TEST-12.a **et** TEST-12.b à l'appui.

## S3 — Compromission de DVWA et confinement (scénario libre) — **automatisé**
- **Hypothèse** : l'attaquant obtient une exécution de code dans le conteneur DVWA (DVWA est vulnérable par conception).
- **Question** : *que peut-il atteindre ensuite ?* C'est le test direct de R2.
- **Lancement** : `make s3` (confirmation interactive, §10) ou `make s3 YES=1`. L'attaque part de Kali ; résultats et preuves dans `evidence/scenarios/s3/<horodatage>/`.
- **Déroulé réel** (`tests/scenarios/s3-dvwa-compromise.sh` + `attack/s3-dvwa.sh`) :
  1. **Prise de pied** — connexion DVWA, injection de commande sur `/vulnerabilities/exec/`, RCE `www-data` dans le conteneur. L'attaque passe par **HTTPS**, donc **hors de portée de Suricata** (SDR-003) ; la même injection en clair est coupée par l'IPS (contraste S3-A2). C'est la justification concrète de la défense en profondeur.
  2. **Butin** — avec les identifiants applicatifs, lecture de la base `dvwa` (hachages compris) : **risque résiduel assumé** (SDR-001).
  3. **Confinement** — depuis la RCE : `LOAD_FILE` = NULL, `mysql.user` illisible, root refusé (SEC-05) ; seul le flux conteneur → MariaDB:3306 s'ouvre, tout autre rebond (sshd, bastion, Grafana, Loki, admin pfSense, Internet) est coupé par l'hôte (SEC-06, `LAB-EGRESS-DROP`).
  4. **Traçabilité** — IP réelle de Kali dans Nginx, rejets de sortie sur vm-dmz, tentative root dans l'audit MariaDB ; vérifié dans Loki par le script (S3-T1..T4).
### Interprétation — chronologie corrélée
Dans Grafana, le panneau « Chronologie corrélée » filtré sur l'IP de Kali (`192.168.100.50`) reconstitue la séquence de l'attaque, en recoupant quatre sources de journaux :

1. **Prise de pied (HTTPS)** — `app="nginx"` : des requêtes vers `/vulnerabilities/exec/` portant le `nonce` de la campagne, avec `remote_addr` = **IP réelle de Kali** (préservée malgré le reverse proxy, grâce à `userland-proxy=false`). En regard, `app="suricata"` ne montre **rien** pour cette attaque : le flux est chiffré (SDR-003). C'est l'enseignement central — la détection réseau est aveugle au HTTPS, et seul le confinement limite la casse.
2. **Accès légitime au SGBD** — `app="mariadb-audit"` : connexions du compte applicatif `dvwa` depuis `10.10.10.10`. C'est le seul débouché réseau ouvert au conteneur (confirmé S3-D0).
3. **Tentative d'escalade** — `app="mariadb-audit"` : `FAILED_CONNECT` pour l'utilisateur `root` depuis `10.10.10.10`, et côté applicatif `LOAD_FILE` qui renvoie NULL et `mysql.user` illisible.
4. **Tentatives de rebond** — `app="host-firewall"` : plusieurs `LAB-EGRESS-DROP` sur vm-dmz quand le conteneur essaie de joindre le LAN (sshd, bastion, Grafana, Loki), l'administration de pfSense et Internet.

La lecture d'ensemble : **l'attaquant est entré, mais il est resté enfermé**. Toute la séquence tient dans « conteneur DVWA → sa seule base » ; chaque pas hors de ce périmètre a laissé une trace exploitable, ce qui rendrait une vraie investigation possible.

### Interprétation — risque résiduel (SDR-001)
Le butin réel de l'attaquant est **la base `dvwa`** : il en lit les comptes et leurs hachages (5 comptes, S3-B1). Ce risque est **assumé et borné**, et c'est défendable :

- **Inévitable par conception** — DVWA doit lire et écrire sa base pour fonctionner ; un compte applicatif capable de le faire est obligatoire. On ne peut pas « corriger » cela sans supprimer l'application, qui est justement la cible d'étude.
- **Données non sensibles** — ce sont les données de démonstration de DVWA, pas des données réelles d'utilisateurs (cohérent avec le périmètre : aucun vrai utilisateur impacté).
- **Rayon d'action plafonné** — le moindre privilège (SEC-05) limite l'attaquant à la seule base `dvwa` : pas de lecture de fichiers via SQL, pas des comptes du SGBD, pas de root ; et la segmentation + le filtrage de sortie (SEC-03/SEC-06) l'empêchent de transformer ce pied dans la porte en déplacement latéral.
- **Détecté et tracé** — l'intrusion et chacune de ses tentatives de débordement sont journalisées (OBS-01).

Formulation pour l'oral : *« la compromission d'une application volontairement vulnérable est admise ; ce que l'architecture garantit, c'est que son impact ne dépasse pas la donnée que cette application manipule déjà. »* C'est exactement la réponse à R2.

## Boucle de remédiation rejouable — filtrage de sortie (SEC-06)
En complément de S2 (où la bascule IDS→IPS reste manuelle dans pfSense), `make remediation`
rejoue la boucle complète **en une commande**, sur un contrôle vérifié par les sondes :

| Étape | Contenu |
|---|---|
| TEST | état sain : le conteneur DVWA ne joint que MariaDB (RL-1) |
| ÉCART | `break-egress.sh` efface la liste blanche `LAB-EGRESS` (incident type : flush iptables) |
| PREUVE | le conteneur atteint Internet : le contrôle SEC-06 est tombé (RL-2) |
| CORRECTION | `fix-egress.sh` relance le service versionné `lab-docker-egress` (correction « par le dépôt ») |
| RETEST | sorties non autorisées de nouveau coupées, rejets tracés dans Loki (RL-3, RL-5) |
| NON-RÉGRESSION | flux légitime conteneur → MariaDB intact (RL-4) ; `make validate` pour les 60 tests |

Scripts : `tests/scenarios/remediation-egress.sh` (orchestrateur) et `tests/scenarios/remediation/`
(`break-egress.sh`, `fix-egress.sh`, `egress-probe.sh`). Un garde-fou rétablit toujours le filtrage
en fin d'exécution, même en cas d'erreur. Preuves dans `evidence/scenarios/remediation/<horodatage>/`.
