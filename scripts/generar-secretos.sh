#!/usr/bin/env bash
# Crea los secretos con valores aleatorios y los cifra con sops.
# No sobrescribe un archivo que ya existe (perderías las contraseñas actuales).
#
#   secrets/app/db.yaml              db-password
#   secrets/app/watchdog.yaml        restic-password, watchdog-password, watchdog-hash
#   secrets/watchdog/watchdog.yaml   Grafana, ntfy y la URL de healthchecks.io
#
# Para ver o cambiar un valor:  sops secrets/watchdog/watchdog.yaml
set -euo pipefail
cd "$(dirname "$0")/.."
command -v sops >/dev/null && command -v htpasswd >/dev/null \
  || exec nix develop --command "$0" "$@"

[[ -f .sops.yaml ]] || ./scripts/sops-config.sh
mkdir -p secrets/app secrets/watchdog

rand() { head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "${1:-40}"; }
bcrypt() { htpasswd -nbB -C 10 x "$1" | cut -d: -f2; }

escribir() { # escribir <archivo>: lee el YAML en claro por stdin y lo guarda cifrado
  local archivo=$1
  if [[ -f $archivo ]]; then
    echo "   ya existe, no lo toco: $archivo"; cat >/dev/null; return
  fi
  local tmp; tmp=$(mktemp)
  cat >"$tmp"
  sops --encrypt --filename-override "$archivo" --input-type yaml --output-type yaml "$tmp" >"$archivo" \
    || { rm -f "$tmp" "$archivo"; exit 1; }
  rm -f "$tmp"
  echo "   creado: $archivo"
}

escribir secrets/app/db.yaml <<YAML
db-password: $(rand)
YAML

watchdog_pw=$(rand)
escribir secrets/app/watchdog.yaml <<YAML
restic-password: $(rand 48)
watchdog-password: $watchdog_pw
watchdog-hash: "$(bcrypt "$watchdog_pw")"
YAML

celular_pw=$(rand 24)
escribir secrets/watchdog/watchdog.yaml <<YAML
grafana-admin-password: $(rand 24)
grafana-secret-key: $(rand 48)
ntfy-alertas-hash: "$(bcrypt "$(rand)")"
ntfy-alertas-token: tk_$(head -c 64 /dev/urandom | base64 | tr -dc 'a-z0-9' | head -c 29)
ntfy-celular-password: $celular_pw
ntfy-celular-hash: "$(bcrypt "$celular_pw")"
healthchecks-url: https://hc-ping.com/CAMBIAR
YAML

echo ">> Listo. Falta poner tu URL de healthchecks.io: sops secrets/watchdog/watchdog.yaml"
