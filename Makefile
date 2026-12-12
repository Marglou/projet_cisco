# Point d'entrée unique du cycle de vie du PoC.  `make help` pour la liste.
SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help secrets pfsense-vm up deploy validate all reset reset-full rebuild idempotence \
        s1 s2 s2-compare s3 remediation release rapport lint policy halt destroy

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

secrets: ## Génère les secrets locaux (.secrets/), une seule fois
	./scripts/init-secrets.sh

pfsense-vm: ## Crée les réseaux VirtualBox et la VM pfSense (ISO=chemin/vers/pfsense.iso)
	./infra/pfsense/create-vm.sh $(ISO)

up: ## Démarre / provisionne vm-lan, vm-dmz et kali (pfSense doit tourner)
	vagrant up vm-lan vm-dmz kali

deploy: ## Déploie les services (idempotent)
	./scripts/deploy.sh

validate: ## Prouve l'état du PoC : rapport PASS/FAIL dans evidence/runs/
	./scripts/validate.sh

all: secrets up deploy validate ## Chaîne complète depuis un clone propre (après pfSense)

s1: ## Scénario S1 : preuve de la segmentation (Kali + DMZ) + traces de blocage
	./tests/scenarios/s1-segmentation.sh

s2: ## Scénario S2 : capture l'état Suricata courant (IDS/IPS) et le compare à l'autre mode
	./tests/scenarios/s2-ids-ips.sh

s2-compare: ## Scénario S2 : tableau avant (IDS) / après (IPS) sans rejouer l'attaque
	./tests/scenarios/s2-ids-ips.sh --compare

s3: ## Scénario S3 : attaque réelle de DVWA + confinement (demande confirmation ; YES=1 pour l'auto)
	./tests/scenarios/s3-dvwa-compromise.sh $(if $(YES),--yes,)

remediation: ## Boucle rejouable casser->réparer sur le filtrage de sortie (SEC-06) ; rétablit toujours l'état sain
	./tests/scenarios/remediation-egress.sh

release: ## Rassemble les preuves d'une version dans evidence/releases/<TAG>/ (ne crée pas le tag). Ex. make release TAG=v1.0
	@test -n "$(TAG)" || { echo "usage: make release TAG=v1.0"; exit 2; }
	./scripts/release.sh $(TAG)

rapport: ## Régénère docs/rapport.pdf (diagrammes D2 + LaTeX)
	./scripts/build-rapport.sh

reset: ## Remet les services dans un état connu (base DVWA réinitialisée)
	./scripts/reset.sh

reset-full: ## Reset complet, journaux compris
	./scripts/reset.sh --full

rebuild: ## Détruit et reconstruit les VM Linux, redéploie, revalide, compare
	./scripts/rebuild.sh

idempotence: ## Rejoue deploy + provision et vérifie l'absence de changement
	./scripts/idempotence.sh

lint: ## Contrôles statiques (comme la CI)
	git ls-files '*.sh' | xargs shellcheck -x
	yamllint -c .yamllint.yaml .
	$(MAKE) policy

policy: ## Vérifie la politique pfSense (fixtures + config.xml s'il existe)
	python3 tools/pfsense_config.py check tests/fixtures/pfsense/conforme.xml
	! python3 tools/pfsense_config.py check tests/fixtures/pfsense/non-conforme.xml > /dev/null
	@if [ -f infra/pfsense/config/config.xml ]; then python3 tools/pfsense_config.py check infra/pfsense/config/config.xml; fi

halt: ## Arrête les VM Linux
	vagrant halt

destroy: ## Détruit les VM Linux (pfSense conservée)
	vagrant destroy -f vm-dmz vm-lan kali
