# Journal d'usage de l'IA

> Principe : l'IA assiste ; l'étudiant comprend ; l'ingénieur décide ; les tests démontrent.
> Le PoC doit rester reconstructible sans l'historique conversationnel : tout ce qui est retenu est dans le dépôt.

Exigence du sujet : au moins trois usages significatifs (déploiement/automatisation, robustesse défensive, scénario de sécurité), validation humaine avant toute action sur l'infrastructure, au moins une proposition rejetée ou corrigée documentée.

## Modèle d'entrée

| Champ | Contenu |
|---|---|
| Date / auteur | |
| Outil | |
| Catégorie | automatisation / défense / scénario |
| Demande (résumé) | |
| Ce qui a été produit | |
| Vérification humaine | qui a relu, quels tests ont été lancés, résultat |
| Retenu / corrigé / rejeté | et pourquoi |

## Entrée 1 — Ossature du dépôt et révision de l'architecture
| Champ | Contenu |
|---|---|
| Date | 2026-12-11 |
| Outil | Claude (Anthropic), assistant de code |
| Catégorie | automatisation + défense |
| Demande | À partir du sujet et des services retenus (SSH, Nginx, DVWA, MariaDB) : architecture, justifications, IaC, tests, CI, documentation |
| Produit | Révision de l'architecture v0 (cf. docs/architecture.md §10), Vagrantfile et provisioning, Compose, configurations, politique pfSense déclarative + vérificateur, validate/reset/rebuild/idempotence, CI, documentation |
| Vérifié par l'assistant | Configurations testées localement : `docker compose config`, `nginx -t`, `sshd -t` (image bastion construite), Alloy (démarrage réel), `loki -verify-config`, `suricata -T` sur custom.rules, vérificateur pfSense sur les fixtures conforme/non conforme |
| **Non vérifié** | Rien n'a tourné dans le lab réel (pas de pfSense, pas de Vagrant sur le poste) : provisioning, sondes, requêtes Loki, schéma de syslog pfSense/Suricata restent **à éprouver par l'équipe** |
| Vérification humaine | _à compléter : relecteur, date, résultat de `make validate`_ |
| Corrections / rejets | _à compléter au fil des écarts constatés (ex. options pfSense dont le nom XML diffère)_ |

## Entrée 2 — (robustesse défensive)
_À compléter._

## Entrée 3 — (scénario de sécurité)
_À compléter._
