# Pilotage

## Rôles (à attribuer, rotation possible)
| Rôle | Titulaire | Suppléant |
|---|---|---|
| Coordination / pilotage GitHub | | |
| Architecture / sécurité (pfSense, Suricata) | | |
| Infrastructure / automatisation (Vagrant, Compose, scripts) | | |
| Validation / qualité (validate.sh, scénarios, CI) | | |
| Documentation / transmission | | |

Chaque membre doit savoir expliquer l'architecture, la politique de flux et lire un rapport de validation.

## Kanban
BACKLOG → READY → IN PROGRESS → REVIEW / VALIDATION → DONE. Une carte passe en DONE si la **Definition of Done** est remplie : réalisé + versionné + testé + documenté + prouvé (lien vers un rapport `evidence/`).

## Jalons et issues initiales

| Jalon | Issues |
|---|---|
| **J1 – CADRER** | Valider architecture.md et risques-exigences.md en équipe · Répartir les rôles · Créer le Project et les labels · Relire les SDR |
| **J2 – CONSTRUIRE** | Installer pfSense (MI-01) et appliquer policy.yaml · Exporter + `sanitize` + versionner config.xml · `vagrant up` sur les deux PC · `deploy.sh` vert · Épingler les boxes |
| **J3 – PROUVER** | Suricata + règles du lab · Syslog distant pfSense → Alloy · `validate.sh` complet · Tableau de bord Grafana commenté · CI verte · Scénario S1 |
| **J4 – CORRIGER & TRANSMETTRE** | Boucle S2 (IDS → IPS) par PR · Scénario S3 · `rebuild.sh` sur le second PC · `idempotence.sh` · Épinglage DVWA · RUNBOOK relu par un tiers · Release |

## Pull Requests attendues
Règles pfSense, Suricata, automatisation, ajout de service, scénario. Le modèle de PR impose : objet, impact sécurité, tests, preuve.

## Risques projet
| Risque | Parade |
|---|---|
| RAM insuffisante sur un poste | Budget 6,5 Go ; Kali démarrée seulement pour les tests |
| IPS inline instable sous VirtualBox | Repli en mode legacy, documenté (SDR-006) |
| Dépendance à une personne pour pfSense | Procédure écrite (infra/pfsense/README.md) jouée par un second membre |
| Secret commité par erreur | gitleaks en CI ; `sanitize` obligatoire ; rotation immédiate si fuite |
| Dérive entre pfSense et le dépôt | `pfsense_config.py check` en CI sur chaque export |
