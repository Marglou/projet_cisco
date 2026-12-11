#!/usr/bin/env bash
# Crée les réseaux VirtualBox du lab et la VM pfSense. Idempotent : ne recrée rien d'existant.
# Usage : ./infra/pfsense/create-vm.sh [chemin/vers/pfSense-CE.iso]
# Suite (manuelle, MI-01/MI-02) : infra/pfsense/README.md
set -euo pipefail
# shellcheck source=../../scripts/lib.sh
source "$(cd "$(dirname "$0")/../.." && pwd)/scripts/lib.sh"
ISO="${1:-}"
command -v VBoxManage >/dev/null || die "VBoxManage introuvable"

# --- WAN : NAT Network sans DHCP (adresses fixes)
if grep -Eq "^Name:[[:space:]]+${WAN_NATNET}\$" <<<"$(VBoxManage natnetwork list)"; then
  log "NAT Network $WAN_NATNET : déjà présent"
else
  log "Création du NAT Network $WAN_NATNET ($WAN_NET)"
  VBoxManage natnetwork add --netname "$WAN_NATNET" --network "$WAN_NET" --enable --dhcp off
fi

# --- LAN : interface host-only portant l'IP du poste admin (Vagrant la réutilisera)
HOSTONLY_IF=$(VBoxManage list hostonlyifs | awk -v ip="$HOST_LAN_IP" '/^Name:/ {n=$2} /^IPAddress:/ && $2 == ip {print n}')
if [ -n "$HOSTONLY_IF" ]; then
  log "Host-only $HOSTONLY_IF ($HOST_LAN_IP) : déjà présent"
else
  out=$(VBoxManage hostonlyif create)
  HOSTONLY_IF=$(sed -n "s/.*Interface '\(.*\)' was successfully created.*/\1/p" <<<"$out")
  [ -n "$HOSTONLY_IF" ] || die "Création host-only impossible : $out"
  VBoxManage hostonlyif ipconfig "$HOSTONLY_IF" --ip "$HOST_LAN_IP" --netmask 255.255.255.0
  log "Host-only $HOSTONLY_IF créé ($HOST_LAN_IP)"
fi
# pfSense est seul maître du LAN : pas de DHCP VirtualBox
VBoxManage dhcpserver remove --interface="$HOSTONLY_IF" >/dev/null 2>&1 || true

# --- VM pfSense : em0 = WAN, em1 = LAN, em2 = DMZ (Intel 82540EM : pilote em(4), compatible netmap/IPS)
if VBoxManage showvminfo "$PF_VM_NAME" >/dev/null 2>&1; then
  log "VM $PF_VM_NAME : déjà présente"
else
  [ -n "$ISO" ] && [ -f "$ISO" ] || die "VM absente : fournir l'ISO pfSense CE ($0 /chemin/pfSense.iso)"
  log "Création de la VM $PF_VM_NAME"
  VBoxManage createvm --name "$PF_VM_NAME" --ostype FreeBSD_64 --register
  VBoxManage modifyvm "$PF_VM_NAME" --memory 1536 --cpus 2 --ioapic on --boot1 disk --boot2 dvd \
    --audio-enabled off \
    --nic1 natnetwork --nat-network1 "$WAN_NATNET" --nictype1 82540EM \
    --nic2 hostonly --host-only-adapter2 "$HOSTONLY_IF" --nictype2 82540EM \
    --nic3 intnet --intnet3 "$DMZ_INTNET" --nictype3 82540EM
  cfg=$(VBoxManage showvminfo "$PF_VM_NAME" --machinereadable | sed -n 's/^CfgFile="\(.*\)"$/\1/p')
  disk="$(dirname "$cfg")/$PF_VM_NAME.vdi"
  VBoxManage createmedium disk --filename "$disk" --size 16384 >/dev/null
  VBoxManage storagectl "$PF_VM_NAME" --name SATA --add sata --controller IntelAhci
  VBoxManage storageattach "$PF_VM_NAME" --storagectl SATA --port 0 --device 0 --type hdd --medium "$disk"
  VBoxManage storageattach "$PF_VM_NAME" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$ISO"
fi

cat <<EOF

Réseaux et VM prêts. Étapes suivantes (infra/pfsense/README.md) :
  1. VBoxManage startvm $PF_VM_NAME        # installer pfSense depuis l'ISO        (MI-01)
  2. Console : em0=WAN, em1=LAN, em2=OPT1 ; IP LAN $PF_LAN_IP/24
  3. Restaurer la configuration versionnée                                      (MI-02)
     python3 tools/pfsense_config.py render infra/pfsense/config/config.xml .secrets/pfsense-config.xml
EOF
