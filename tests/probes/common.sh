# shellcheck shell=bash
# Fonctions communes des sondes. Concaténé devant chaque sonde par validate.sh (pas exécuté seul).
# Chaque vérification émet une ligne : RESULT|ID|EXIGENCE|PASS/FAIL/SKIP/INFO|description|détail

result() { printf 'RESULT|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "${5:-}"; }

# Connexion TCP (bash /dev/tcp) : vrai si la poignée de main aboutit
tcp_open() { timeout "${3:-3}" bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }

expect_closed() { # ID EXIGENCE HÔTE PORT DESCRIPTION
  if tcp_open "$3" "$4"; then
    result "$1" "$2" FAIL "$5" "$3:$4 joignable"
  else
    result "$1" "$2" PASS "$5" "$3:$4 injoignable"
  fi
}

expect_open() { # ID EXIGENCE HÔTE PORT DESCRIPTION
  if tcp_open "$3" "$4"; then
    result "$1" "$2" PASS "$5" "$3:$4 joignable"
  else
    result "$1" "$2" FAIL "$5" "$3:$4 injoignable"
  fi
}

http_code() { curl -s -k -m "${2:-6}" -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true; }

expect_http() { # ID EXIGENCE URL CODE_ATTENDU DESCRIPTION
  local code
  code=$(http_code "$3")
  if [ "$code" = "$4" ]; then
    result "$1" "$2" PASS "$5" "HTTP $code"
  else
    result "$1" "$2" FAIL "$5" "HTTP $code (attendu $4)"
  fi
}
