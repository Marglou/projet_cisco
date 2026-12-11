# Limites connues et backlog résiduel

## Limites connues

| ID | Limite | Risque | Traitement |
|---|---|---|---|
| L-01 | Le NAT Network VirtualBox fait transiter le trafic de Kali par la pile de l'hôte : sans route explicite, Kali atteindrait le LAN **sans passer par pfSense** | Test SEC-01 biaisé | Routes vers les réseaux internes via pfSense (kali.sh) ; TEST-01.0 vérifie la route avant de conclure |
| L-02 | Flux DVWA → MariaDB en clair à travers pfSense | Identifiants applicatifs lisibles sur le réseau | Accepté pour le lab ; TLS MariaDB en backlog (DVWA ne le gère pas nativement) |
| L-03 | HTTPS opaque pour Suricata | Attaque en 443 non détectée par l'IDS | Vue applicative Nginx (SDR-003) |
| L-04 | DMZ → Internet 80/443 ouvert pour le déploiement | Téléchargement d'outils par un attaquant **au niveau VM** (les conteneurs restent bloqués par SEC-06) | Ouvrir DMZ-04 seulement pendant le déploiement, ou miroir d'images local |
| L-05 | Poste admin = hôte, dans le LAN, avec accès Vagrant hors bande | Compromission de l'hôte = compromission du lab | Raccourci de lab assumé (SDR-004) |
| L-06 | pfSense installée et restaurée à la main (MI-01/02) | Reconstruction non totalement automatique | Inventoriée ; vérifiée par `pfsense_config.py check` et `validate.sh` |
| L-07 | La DMZ peut inonder ou falsifier ses propres journaux Nginx | Bruit, fausses pistes | Ne peut pas usurper pfSense (OBS-02) ; limitation de débit à étudier |
| L-08 | Certificat Nginx autosigné, pas de HSTS | Pas d'authentification du serveur | Normal pour un lab |
| L-09 | ~~Image DVWA en `latest`~~ | Dérive silencieuse | **Résolu** : image épinglée par digest (`services/dmz/compose.yaml`) |
| L-10 | Les clés d'hôte SSH des VM ne sont pas épinglées (`UserKnownHostsFile /dev/null`) | MITM SSH non détecté | Assumé : VM éphémères (un `rebuild` change la clé d'hôte, l'épinglage casserait l'admin) ; réseau isolé, ancre de confiance = clé admin + `PermitOpen`. Révélé par REP-01 au premier `rebuild` |

## Backlog résiduel (améliorations proposées)
- Zone « données » dédiée pour MariaDB (3ᵉ zone interne) et zone MGMT pour l'observabilité.
- Chargement automatique du `config.xml` de pfSense (External Config Loader) pour supprimer MI-02.
- Alertes Grafana (seuils sur rejets DMZ → LAN, alertes Suricata) plutôt qu'une consultation manuelle.
- TLS entre DVWA et MariaDB ; ModSecurity sur Nginx pour couvrir HTTPS.
- Scripts des scénarios S1–S3 (voir docs/scenarios.md).
- SBOM des images et scan bloquant (le scan Trivy de la CI est pour l'instant informatif).
