# Changelog

Format : [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/), versions sémantiques. La version évaluée est identifiée par un tag.

## [Unreleased]
### Ajouté
- Architecture révisée (docs/architecture.md), analyse de risque, SDR, scénarios, reproductibilité, limites, pilotage, journal IA.
- Vagrantfile (vm-lan, vm-dmz, kali) ; provisioning : routage via pfSense, verrouillage de la NIC Vagrant, Docker, filtrage de sortie par conteneur.
- pfSense : création de la VM par script, politique déclarative `policy.yaml`, outil `sanitize` / `render` / `check`, règles Suricata du lab.
- Services : Nginx (reverse proxy durci), DVWA, MariaDB (moindre privilège, audit), bastion SSH, Alloy / Loki / Grafana provisionnés.
- Scripts : deploy, validate (sondes multi-points de vue + traces Loki), reset, rebuild, idempotence, inventaire des versions.
- CI : ShellCheck, yamllint, hadolint, validation des configurations, policy as code, gitleaks, scan Trivy informatif.
- pfSense : `config.xml` initial (nettoyé, conforme) ; le vérificateur contrôle aussi le mode Suricata (IDS/IPS) et la sortie EVE en syslog.

### Ajouté
- Scénario S3 automatisé (`tests/scenarios/`, `make s3`) : compromission réelle de DVWA (RCE via HTTPS, angle mort SDR-003) puis preuve du confinement (SEC-05/06) et des traces (OBS-01). 15 PASS / 0 FAIL.
- Scénarios S1 et S2 automatisés : `make s1` (segmentation, 33 PASS), `make s2` / `make s2-compare` (boucle IDS→IPS, tableau avant/après ; l'action Suricata est relue dans Loki par SID + IP source, l'EVE étant allégé).
- Boucle de remédiation rejouable (`make remediation`) sur le filtrage de sortie SEC-06 : casser→réparer→retester avec garde-fou de rétablissement (4 PASS + écart injecté).

### Modifié
- Scénario 2 (remédiation DET-02) : Suricata WAN en IPS inline, SID 9000001-9000004 en `drop` (rev:2). TEST-12.a FAIL → PASS, 60/60 sans régression (preuves avant/après : `evidence/scenarios/s2/`).
- Image DVWA épinglée par digest (`@sha256:563ed76f…`) au lieu de `:latest` : déploiement déterministe (reproductibilité). Surcharge possible via `DVWA_IMAGE`.

### Corrigé (première exécution réelle, 2026-12-11)
- Clés d'hôte SSH : `make rebuild` (REP-01) échouait (bastion « Host key verification failed ») car `known_hosts` épinglait des clés que le rebuild régénère → `ssh_config` admin en `UserKnownHostsFile /dev/null` (limite L-10). 60/60 rétabli après rebuild.
- Suricata : alertes HTTP tronquées par syslog (~1024 octets, JSON invalide, panneaux sous-estimés) → EVE allégé (payload, packet, metadata, HTTP) et contrôlé par `check`.
- validate : TEST-10.b dépendait de la requête malveillante, qui n'atteint plus Nginx en IPS → nonce porté par la requête légitime.
- Bastion : healthcheck `pgrep -x sshd` toujours en échec (titre de processus réécrit) → `nc -z 127.0.0.1 2222`.
- Alloy (LAN et DMZ) : redémarrage en boucle, état non inscriptible (dossier de l'image à l'uid 473, `cap_drop: ALL`) → volume `alloy-state` sur un chemin créé par root.
- DVWA : initialisation jugée en échec à tort (réponse 302 non suivie) → `curl -L`.
- validate : TEST-10.a toujours en échec (`\.` dans une chaîne LogQL entre guillemets = erreur de syntaxe) → regex entre backticks.
- Grafana : « Top des flux bloqués » dépassait la limite de 500 séries de Loki après un scan de ports → regroupement sans le port.
- NTP : la box Debian utilise chrony (et non timesyncd) et interrogeait le pool public → chrony pointé sur pfSense.
- pfSense (configuration manuelle) : 4 écarts (NAT-02, alias P_FW_INFRA, Block private networks) puis 2 écarts Suricata DMZ (Block Offenders, EVE en fichier) détectés par `check` et corrigés.

### Supprimé
- `architecture-et-justifications.md` (v0), remplacé par docs/architecture.md (§10 : évolutions).
