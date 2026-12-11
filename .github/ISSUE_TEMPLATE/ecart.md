---
name: Écart / remédiation
about: Un test ne donne pas le résultat attendu
labels: ecart
---

## Test et exigence
<!-- ex. TEST-12.a / DET-02 -->

## Constat (preuve)
<!-- Rapport evidence/runs/<date>/report.md, extrait de journal -->

## Analyse
<!-- Cause, couche concernée (pfSense, hôte, conteneur, application) -->

## Correction proposée

## Critères d'acceptation
- [ ] Retest : le test passe
- [ ] Non-régression : `make validate` sans nouveau FAIL
- [ ] PR liée, documentation à jour
