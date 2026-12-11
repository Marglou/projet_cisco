#!/usr/bin/env python3
"""Outil pfSense du lab : sanitize / render / check d'un config.xml.

  sanitize EXPORT.xml OUT.xml   retire les secrets d'un config.xml exporté (à faire AVANT tout commit)
  render   IN.xml OUT.xml       réinjecte les secrets locaux (.secrets/) pour une restauration
  check    CONFIG.xml           vérifie la conformité à infra/pfsense/policy.yaml et l'absence de secrets

Le config.xml versionné (infra/pfsense/config/config.xml) est toujours la version « sanitize ».
Dépendance : PyYAML (pip install pyyaml).
"""
from __future__ import annotations

import argparse
import base64
import binascii
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
POLICY = ROOT / "infra" / "pfsense" / "policy.yaml"
SECRETS = ROOT / ".secrets"

PH_BCRYPT = "__LAB_ADMIN_BCRYPT__"
PH_PUBKEY = "__LAB_ADMIN_PUBKEY_B64__"
PH_REDACTED = "__LAB_REDACTED__"

# Éléments dont le contenu est secret, quel que soit leur emplacement dans config.xml
SECRET_ELEMENTS = [
    "password", "sha512-hash", "pre-shared-key", "ipsecpsk", "community", "rocommunity", "rwcommunity", "radius_secret",
    "ldap_bindpw", "shared_key", "tls", "oinkmastercode", "etpro_code", "api_key", "secret",
]
SECRET_PATTERNS = [
    (re.compile(r"\$2[abxy]\$\d{2}\$[./A-Za-z0-9]{53}"), "empreinte bcrypt"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"), "clé privée PEM"),
    (re.compile(r"<prv>\s*[A-Za-z0-9+/=]{40,}"), "clé privée de certificat (<prv>)"),
]


# --------------------------------------------------------------------------- sanitize / render
def sanitize(text: str) -> tuple[str, list[str]]:
    notes = []
    # Certificats dont la clé privée est présente : supprimés (pfSense régénère un certificat
    # autosigné pour l'interface web au démarrage si ssl-certref ne pointe sur rien)
    cert_re = re.compile(r"[ \t]*<cert>(?:(?!</cert>).)*?<prv>(?:(?!</cert>).)*?</cert>\s*\n?", re.S)
    text, n = cert_re.subn("", text)
    if n:
        text = re.sub(r"<ssl-certref>.*?</ssl-certref>", "<ssl-certref></ssl-certref>", text, flags=re.S)
        notes.append(f"{n} certificat(s) avec clé privée supprimé(s) ; ssl-certref vidé")
    text, n = re.subn(r"<bcrypt-hash>.*?</bcrypt-hash>", f"<bcrypt-hash>{PH_BCRYPT}</bcrypt-hash>", text, flags=re.S)
    if n:
        notes.append(f"{n} empreinte(s) bcrypt remplacée(s) par {PH_BCRYPT}")
    text, n = re.subn(r"<authorizedkeys>.*?</authorizedkeys>", f"<authorizedkeys>{PH_PUBKEY}</authorizedkeys>", text, flags=re.S)
    if n:
        notes.append(f"{n} clé(s) SSH autorisée(s) remplacée(s) par {PH_PUBKEY}")
    for el in SECRET_ELEMENTS:
        pat = re.compile(rf"<{re.escape(el)}>(?!\s*</)(.+?)</{re.escape(el)}>", re.S)
        text, n = pat.subn(f"<{el}>{PH_REDACTED}</{el}>", text)
        if n:
            notes.append(f"{n} élément(s) <{el}> masqué(s)")
    return text, notes


def read_env(path: Path) -> dict[str, str]:
    env = {}
    if path.exists():
        for line in path.read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                k, v = line.split("=", 1)
                env[k.strip()] = v.strip().strip("'\"")
    return env


def render(text: str) -> tuple[str, list[str]]:
    notes = []
    env = read_env(SECRETS / "pfsense.env")
    bcrypt = env.get("PFSENSE_ADMIN_BCRYPT", "")
    if PH_BCRYPT in text:
        if not bcrypt:
            raise SystemExit("PFSENSE_ADMIN_BCRYPT absent de .secrets/pfsense.env (scripts/init-secrets.sh)")
        text = text.replace(PH_BCRYPT, bcrypt)
        notes.append("empreinte du mot de passe admin injectée")
    pub = SECRETS / "admin_ed25519.pub"
    if PH_PUBKEY in text:
        if not pub.exists():
            raise SystemExit(".secrets/admin_ed25519.pub absent (scripts/init-secrets.sh)")
        text = text.replace(PH_PUBKEY, base64.b64encode(pub.read_bytes()).decode())
        notes.append("clé SSH admin injectée")
    if PH_REDACTED in text:
        notes.append(f"ATTENTION : des éléments {PH_REDACTED} subsistent (à ressaisir dans l'interface)")
    return text, notes


# --------------------------------------------------------------------------- check
class Report:
    def __init__(self) -> None:
        self.fails = 0

    def ok(self, msg: str) -> None:
        print(f"PASS  {msg}")

    def ko(self, msg: str) -> None:
        self.fails += 1
        print(f"FAIL  {msg}")

    def info(self, msg: str) -> None:
        print(f"INFO  {msg}")


def endpoint(el: ET.Element | None) -> str:
    """Traduit une extrémité <source>/<destination> pfSense dans la notation de policy.yaml."""
    if el is None:
        return "any"
    neg = "!" if el.find("not") is not None else ""
    net = (el.findtext("network") or "").strip()
    addr = (el.findtext("address") or "").strip()
    if el.find("any") is not None or (not net and not addr):
        value = "any"
    elif net == "(self)":
        value = "self"
    elif net.endswith("ip"):
        value = f"ip:{net[:-2]}"
    elif net:
        value = f"net:{net}"
    else:
        value = addr
    return neg + value


def rule_id(descr: str) -> str | None:
    m = re.search(r"\[([A-Z]+-\d+)\]", descr or "")
    return m.group(1) if m else None


def norm(v) -> str:
    return "any" if v in (None, "", "any") else str(v)


def check(config_path: Path, policy: dict, rep: Report) -> None:
    raw = config_path.read_text(encoding="utf-8")
    for pat, label in SECRET_PATTERNS:
        if pat.search(raw):
            rep.ko(f"secret détecté dans le fichier : {label} (lancer `sanitize` avant tout commit)")
    for el in SECRET_ELEMENTS:
        for m in re.finditer(rf"<{re.escape(el)}>(.+?)</{re.escape(el)}>", raw, re.S):
            if m.group(1).strip() not in (PH_REDACTED, ""):
                rep.ko(f"élément <{el}> non masqué")
                break

    root = ET.fromstring(raw)
    managed = set(policy["rules"].keys())

    # ---- règles de filtrage
    actual: dict[str, list[tuple[str, ET.Element]]] = {i: [] for i in managed}
    for r in root.findall("./filter/rule"):
        if r.find("disabled") is not None:
            continue
        iface = (r.findtext("interface") or "").strip()
        rtype = (r.findtext("type") or "pass").strip()
        descr = r.findtext("descr") or ""
        if (r.findtext("floating") or "").strip() == "yes":
            if rtype == "pass" and policy["invariants"].get("forbid_floating_pass"):
                rep.ko(f"règle flottante « pass » interdite : {descr!r}")
            continue
        if iface in actual:
            actual[iface].append((rule_id(descr) or f"<sans ID: {descr!r}>", r))

    for iface, expected in policy["rules"].items():
        got = actual.get(iface, [])
        got_ids = [i for i, _ in got]
        exp_ids = [r["id"] for r in expected]
        for unknown in [i for i in got_ids if i not in exp_ids]:
            rep.ko(f"{iface} : règle non déclarée dans policy.yaml : {unknown}")
        for exp in expected:
            matches = [r for i, r in got if i == exp["id"]]
            if not matches:
                rep.ko(f"{iface} : règle {exp['id']} absente")
                continue
            r = matches[0]
            diffs = []
            fields = {
                "action": (exp.get("action", "pass"), (r.findtext("type") or "pass").strip()),
                "protocol": (norm(exp.get("protocol")), norm((r.findtext("protocol") or "").strip())),
                "src": (norm(exp.get("src")), endpoint(r.find("source"))),
                "dst": (norm(exp.get("dst")), endpoint(r.find("destination"))),
                "port": (norm(exp.get("port")), norm((r.findtext("destination/port") or "").strip())),
            }
            for name, (want, have) in fields.items():
                if want != have:
                    diffs.append(f"{name} attendu={want} réel={have}")
            if exp.get("log") and r.find("log") is None:
                diffs.append("journalisation attendue")
            if diffs:
                rep.ko(f"{iface} : {exp['id']} non conforme ({'; '.join(diffs)})")
            else:
                rep.ok(f"{iface} : {exp['id']} conforme")
        # ordre (first match)
        order = [i for i in got_ids if i in exp_ids]
        if order != [i for i in exp_ids if i in order]:
            rep.ko(f"{iface} : ordre des règles différent de policy.yaml : {order}")

    # ---- invariant WAN : aucune règle pass vers autre chose que les destinations publiées
    allowed = set(policy["invariants"].get("wan_pass_destinations", []))
    for _, r in actual.get("wan", []):
        if (r.findtext("type") or "pass").strip() == "pass":
            dst = endpoint(r.find("destination"))
            if dst not in allowed:
                rep.ko(f"wan : règle pass vers {dst} interdite (seules {sorted(allowed)} sont publiables)")

    # ---- NAT (port forwards)
    nat_rules = [n for n in root.findall("./nat/rule") if n.find("disabled") is None]
    nat_ids = [rule_id(n.findtext("descr") or "") for n in nat_rules]
    for exp in policy.get("nat", []):
        found = [n for n, i in zip(nat_rules, nat_ids) if i == exp["id"]]
        if not found:
            rep.ko(f"NAT {exp['id']} absent")
            continue
        n = found[0]
        have = {
            "interface": (n.findtext("interface") or "").strip(),
            "protocol": (n.findtext("protocol") or "").strip(),
            "dst": endpoint(n.find("destination")),
            "dst_port": (n.findtext("destination/port") or "").strip(),
            "target": (n.findtext("target") or "").strip(),
            "local_port": (n.findtext("local-port") or "").strip(),
        }
        diffs = [f"{k} attendu={exp[k]} réel={v}" for k, v in have.items() if str(exp.get(k)) != v]
        rep.ko(f"NAT {exp['id']} non conforme ({'; '.join(diffs)})") if diffs else rep.ok(f"NAT {exp['id']} conforme")
    for i in nat_ids:
        if i not in [e["id"] for e in policy.get("nat", [])]:
            rep.ko(f"NAT non déclaré dans policy.yaml : {i}")

    # ---- alias
    aliases = {a.findtext("name"): (a.findtext("address") or "").split() for a in root.findall("./aliases/alias")}
    for name, spec in policy.get("aliases", {}).items():
        values = [str(v) for v in spec["values"]]
        if name not in aliases:
            rep.ko(f"alias {name} absent")
        elif sorted(aliases[name]) != sorted(values):
            rep.ko(f"alias {name} : attendu {values}, réel {aliases[name]}")
        else:
            rep.ok(f"alias {name} conforme")

    # ---- invariants système
    inv = policy["invariants"]
    remote = [(root.findtext(f"./syslog/{k}") or "").strip() for k in ("remoteserver", "remoteserver2", "remoteserver3")]
    if inv.get("syslog_remote"):
        if inv["syslog_remote"] in remote and root.find("./syslog/enable") is not None:
            rep.ok(f"syslog distant vers {inv['syslog_remote']}")
        else:
            rep.ko(f"syslog distant vers {inv['syslog_remote']} non configuré (réel : {[r for r in remote if r]})")
    if inv.get("antilockout_disabled"):
        if root.find("./system/webgui/noantilockout") is not None:
            rep.ok("règle anti-lockout désactivée (remplacée par LAN-01)")
        else:
            rep.ko("règle anti-lockout encore active (LAN-01 doit la remplacer)")
    if "wan_blockpriv" in inv:
        has = root.find("./interfaces/wan/blockpriv") is not None
        if has == inv["wan_blockpriv"]:
            rep.ok(f"WAN « Block private networks » = {has}")
        else:
            rep.ko(f"WAN « Block private networks » = {has}, attendu {inv['wan_blockpriv']}")

    # ---- Suricata : mode, sortie EVE et règles personnalisées alignés sur le dépôt
    sur = policy.get("suricata", {})
    expected = sur.get("interfaces", {}) or {}
    rules_file = ROOT / sur.get("custom_rules", "")
    want = canon_rules(rules_file.read_text()) if rules_file.is_file() else None
    blocks = root.findall(".//installedpackages/suricata/rule/item") or root.findall(".//installedpackages/suricata/rule")
    blocks = [b for b in blocks if b.find("interface") is not None]
    if not blocks:
        if expected:
            rep.info("pas de section Suricata dans ce config.xml (attendue : " + ", ".join(expected) + ")")
        return
    seen = set()
    for b in blocks:
        iface = (b.findtext("interface") or "?").strip()
        seen.add(iface)
        exp = expected.get(iface)
        if exp is None:
            rep.info(f"Suricata {iface} : interface non décrite dans policy.yaml")
            continue
        if (b.findtext("enable") or "").strip() != "on":
            rep.ko(f"Suricata {iface} : interface désactivée")
        got_mode = suricata_mode(b)
        if got_mode == exp.get("mode", "ids"):
            rep.ok(f"Suricata {iface} : mode {got_mode}")
        else:
            rep.ko(f"Suricata {iface} : mode {got_mode}, attendu {exp.get('mode', 'ids')}")
        if exp.get("eve_syslog"):
            out = (b.findtext("eve_output_type") or "").strip()
            ok = ((b.findtext("enable_eve_log") or "").strip() == "on" and out == "syslog"
                  and (b.findtext("eve_log_alerts") or "").strip() == "on")
            if ok:
                rep.ok(f"Suricata {iface} : alertes EVE JSON envoyées en syslog")
            else:
                rep.ko(f"Suricata {iface} : EVE JSON pas en syslog (eve_output_type={out or '?'}) : alertes absentes de Loki")
            # syslog tronque vers 1024 octets : une alerte HTTP complète devient du JSON invalide
            heavy = [lbl for tag, lbl in EVE_HEAVY if (b.findtext(tag) or "off").strip() == "on"]
            if heavy:
                rep.ko(f"Suricata {iface} : alertes EVE trop longues pour syslog (tronquées) : décocher {', '.join(heavy)}")
            else:
                rep.ok(f"Suricata {iface} : alertes EVE assez courtes pour syslog (JSON non tronqué)")
        if want is not None:
            have = canon_rules(decode_maybe_b64(b.findtext("customrules") or ""))
            if have == want:
                rep.ok(f"Suricata {iface} : custom.rules aligné sur le dépôt")
            else:
                rep.ko(f"Suricata {iface} : custom.rules divergent "
                       f"(manquantes={len(want - have)}, en trop={len(have - want)})")
    for iface in sorted(set(expected) - seen):
        rep.ko(f"Suricata {iface} : interface attendue par policy.yaml mais absente")


EVE_HEAVY = [
    ("eve_log_alerts_payload", "Log Payload"),
    ("eve_log_alerts_packet", "Log Packet"),
    ("eve_log_alerts_metadata", "Log Metadata"),
    ("eve_log_alerts_http", "Log App Layer HTTP (alertes)"),
]


def suricata_mode(b: ET.Element) -> str:
    """ids si Block Offenders est décoché, sinon ips_legacy / ips_inline selon ips_mode."""
    if (b.findtext("blockoffenders") or "").strip() != "on":
        return "ids"
    return "ips_inline" if (b.findtext("ips_mode") or "").strip() == "ips_mode_inline" else "ips_legacy"


def decode_maybe_b64(s: str) -> str:
    s = s.strip()
    try:
        out = base64.b64decode(s, validate=True).decode("utf-8")
        return out if "sid:" in out else s
    except (binascii.Error, UnicodeDecodeError, ValueError):
        return s


def canon_rules(text: str) -> set[str]:
    return {" ".join(line.split()) for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#")}


# --------------------------------------------------------------------------- main
def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("sanitize", "render"):
        p = sub.add_parser(name)
        p.add_argument("src", type=Path)
        p.add_argument("dst", type=Path)
    p = sub.add_parser("check")
    p.add_argument("config", type=Path)
    p.add_argument("--policy", type=Path, default=POLICY)
    args = ap.parse_args()

    if args.cmd in ("sanitize", "render"):
        text = args.src.read_text(encoding="utf-8")
        text, notes = (sanitize if args.cmd == "sanitize" else render)(text)
        args.dst.write_text(text, encoding="utf-8")
        if args.cmd == "render":
            args.dst.chmod(0o600)
        for n in notes:
            print(f"- {n}")
        print(f"{args.cmd} : {args.src} -> {args.dst}")
        return 0

    try:
        import yaml  # noqa: PLC0415
    except ImportError:
        print("PyYAML requis : pip install pyyaml", file=sys.stderr)
        return 2
    policy = yaml.safe_load(args.policy.read_text(encoding="utf-8"))
    rep = Report()
    print(f"# Conformité de {args.config} à {args.policy.relative_to(ROOT) if args.policy.is_relative_to(ROOT) else args.policy}")
    check(args.config, policy, rep)
    print(f"# Résultat : {'CONFORME' if rep.fails == 0 else f'NON CONFORME ({rep.fails} écart(s))'}")
    return 0 if rep.fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
