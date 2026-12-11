# pfSense : création, configuration, versionnement

La **politique** (intention) est dans [`policy.yaml`](policy.yaml). La **configuration** (état) est le `config.xml` exporté de pfSense, versionné **après** `sanitize` dans `config/config.xml`. La CI vérifie que l'un respecte l'autre.

## 1. Créer la VM (automatisé)
```bash
./infra/pfsense/create-vm.sh ~/iso/pfSense-CE.iso
```
Crée le NAT Network `lab-wan`, l'interface host-only `192.168.56.1`, l'internal network `lab-dmz` et la VM (em0 = WAN, em1 = LAN, em2 = DMZ).

## 2. Installer (MI-01)
1. `VBoxManage startvm lab-pfsense`, installation par défaut, retirer l'ISO au redémarrage.
2. Console, option 1 (*Assign interfaces*) : WAN = `em0`, LAN = `em1`, OPT1 = `em2`.
3. Option 2 (*Set interface IP*) : LAN `192.168.56.254/24`, sans DHCP.
4. Relever la version exacte → `docs/reproductibilite.md`.

## 3a. Restaurer la configuration versionnée (MI-02) — cas normal
```bash
python3 tools/pfsense_config.py render infra/pfsense/config/config.xml .secrets/pfsense-config.xml
```
Depuis le poste admin : `https://192.168.56.254` → *Diagnostics > Backup & Restore* → restaurer `.secrets/pfsense-config.xml`. Le paquet Suricata est réinstallé automatiquement. Identifiants : `admin` / `PFSENSE_ADMIN_PASSWORD` de `.secrets/pfsense.env`.

## 3b. Première configuration (J2, une seule fois) — appliquer `policy.yaml` à la main
- **Interfaces** : WAN statique `192.168.100.2/24`, passerelle `192.168.100.1`, **décocher « Block private networks »** (le WAN du lab est privé). OPT1 renommée `DMZ`, `10.10.10.254/24`.
- **Alias** : ceux de `policy.yaml` (H_VM_DMZ, H_VM_LAN, H_ADMIN, N_PRIVATE, P_WEB, P_FW_ADMIN, P_FW_INFRA).
- **NAT > Port Forward** : NAT-01 (80) et NAT-02 (443) vers `H_VM_DMZ`, règle de filtrage associée.
- **Règles** : dans l'ordre exact de `policy.yaml`, **description commençant par l'ID** (`[DMZ-01] …`). Les règles de refus `LAN-99` et `DMZ-99` avec journalisation.
- **System > Advanced > Admin Access** : cocher *Disable webConfigurator anti-lockout rule* **après** avoir créé LAN-01 ; activer SSH par clé seule.
- **DNS Resolver / NTP** : écouter sur LAN et DMZ.
- **Status > System Logs > Settings** : format **RFC 5424**, *Remote logging* vers `192.168.56.10:1514`, contenu : *Everything*. Cocher *Log packets matched from the default block rules*.
- **Suricata** (System > Package Manager) : interfaces WAN et DMZ ; ruleset ET Open ; `custom.rules` = contenu de [`suricata/custom.rules`](suricata/custom.rules) ; *EVE JSON Log* activé, sortie **SYSLOG** ; WAN en IDS au départ (l'IPS est la remédiation du scénario 2).

## 4. Versionner un changement
```bash
# 1. Diagnostics > Backup & Restore > Download configuration as XML  ->  ~/Téléchargements/config-pfsense.xml
python3 tools/pfsense_config.py sanitize ~/Téléchargements/config-pfsense.xml infra/pfsense/config/config.xml
python3 tools/pfsense_config.py check infra/pfsense/config/config.xml
# 2. Mettre à jour policy.yaml si l'intention change, puis PR (la CI rejoue check)
```
`sanitize` remplace l'empreinte du mot de passe et la clé SSH par des marqueurs, retire les certificats porteurs de clé privée et masque les autres secrets. **Ne jamais commiter un export brut.**

Pour Suricata, le vérificateur contrôle, interface par interface, le mode attendu par `policy.yaml` (`ids` = *Block Offenders* décoché, `ips_legacy`, `ips_inline`), la sortie des alertes EVE JSON en syslog (seul chemin vers Loki) et l'alignement de `custom.rules` sur le dépôt. Noms d'éléments XML (`blockoffenders`, `ips_mode`, `eve_output_type`, `customrules` en base64) vérifiés sur pfSense 2.7.2 / paquet `suricata` 7.0.8_1.

Lors du passage en IPS (remédiation du scénario 2), modifier `mode` dans `policy.yaml` dans le même commit que le nouveau `config.xml`.
