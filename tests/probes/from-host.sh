# shellcheck shell=bash disable=SC2154
# Sonde exécutée sur le POSTE D'ADMINISTRATION (hôte, LAN). Variables : lab.conf + LAB_ROOT.
CFG="$LAB_ROOT/.secrets/ssh_config"

# ---------------------------------------------------------------- TEST-06 — SEC-04 (bastion)
out=$(ssh -F "$CFG" -o BatchMode=yes -o PubkeyAuthentication=no \
  -o PreferredAuthentications=password,keyboard-interactive lab-bastion true 2>&1 || true)
if grep -q 'Permission denied (publickey)' <<<"$out"; then
  result TEST-06.a SEC-04 PASS "Bastion : mot de passe non proposé" "seule la clé publique est acceptée"
else
  result TEST-06.a SEC-04 FAIL "Bastion : mot de passe non proposé" "$(tail -1 <<<"$out")"
fi
if out=$(ssh -F "$CFG" -o BatchMode=yes lab-dmz-admin 'echo LAB_JUMP_OK' 2>&1) && grep -q LAB_JUMP_OK <<<"$out"; then
  result TEST-06.b SEC-04 PASS "Administration de vm-dmz par rebond sur le bastion" "clé admin acceptée"
else
  result TEST-06.b SEC-04 FAIL "Administration de vm-dmz par rebond sur le bastion" "$(tail -1 <<<"$out")"
fi
out=$(timeout 10 ssh -F "$CFG" -o BatchMode=yes -W "$VM_DMZ_IP:80" lab-bastion </dev/null 2>&1 || true)
if grep -qi 'prohibited' <<<"$out"; then
  result TEST-06.c SEC-04 PASS "Bastion : rebond vers une autre destination refusé (PermitOpen)" "administratively prohibited"
else
  result TEST-06.c SEC-04 FAIL "Bastion : rebond vers une autre destination refusé (PermitOpen)" "$(tail -1 <<<"$out")"
fi
out=$(ssh -F "$CFG" -o BatchMode=yes -o RequestTTY=force lab-bastion 2>&1 </dev/null || true)
if grep -qiE 'not available|PTY allocation request failed|nologin' <<<"$out"; then
  result TEST-06.d SEC-04 PASS "Bastion : aucun shell interactif" "$(tail -1 <<<"$out")"
else
  result TEST-06.d SEC-04 FAIL "Bastion : aucun shell interactif" "$(tail -1 <<<"$out")"
fi
if ip route get "$VM_DMZ_IP" 2>/dev/null | grep -q "via $PF_LAN_IP"; then
  expect_closed TEST-06.e SEC-04 "$VM_DMZ_IP" 22 "Poste admin -> sshd vm-dmz en direct bloqué (passage obligé par le bastion)"
else
  result TEST-06.e SEC-04 SKIP "Poste admin -> sshd vm-dmz en direct bloqué (passage obligé par le bastion)" "pas de route hôte vers la DMZ (MI-04, facultatif)"
fi

# ---------------------------------------------------------------- TEST-13 — SEC-07 / OBS-01
expect_http TEST-13.e OBS-01 "http://$VM_LAN_IP:3000/api/health" 200 "Grafana joignable depuis le poste admin"
code=$(http_code "https://$PF_LAN_IP/")
case "$code" in
  200|302|303) result TEST-13.f SEC-07 PASS "Interface d'admin pfSense joignable depuis le poste admin (LAN-01)" "HTTP $code" ;;
  *)           result TEST-13.f SEC-07 FAIL "Interface d'admin pfSense joignable depuis le poste admin (LAN-01)" "HTTP $code" ;;
esac
