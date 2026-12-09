#!/usr/bin/env bash
# Genera .sops.yaml a partir de las llaves públicas de keys/age/ y vuelve a
# cifrar los secretos para los destinatarios actuales (sops updatekeys).
#
#   keys/age/admin.pub     tu llave (artículo 5)
#   keys/age/app.pub       la del servidor app      (la deja scripts/instalar.sh)
#   keys/age/watchdog.pub  la del servidor watchdog (ídem)
#
# Quién lee qué:
#   secrets/app/watchdog.yaml  admin + app + watchdog (el watchdog necesita el
#                              hash de la credencial de la app y la contraseña
#                              del repo para podar)
#   secrets/app/*              admin + app
#   secrets/watchdog/*         admin + watchdog
set -euo pipefail
cd "$(dirname "$0")/.."

llave() { [[ -f keys/age/$1.pub ]] && echo "  - &$1 $(cat "keys/age/$1.pub")"; }
hay() { [[ -f keys/age/$1.pub ]]; }
lista() { local out=""; for k in "$@"; do hay "$k" && out+="${out:+, }*$k"; done; echo "$out"; }

{
  echo "# Generado por scripts/sops-config.sh: no lo edites a mano."
  echo "keys:"
  llave admin
  llave app || true
  llave watchdog || true
  echo "creation_rules:"
  echo "  - path_regex: secrets/app/watchdog\\.yaml\$"
  echo "    key_groups:"
  echo "      - age: [$(lista admin app watchdog)]"
  echo "  - path_regex: secrets/app/.*\\.yaml\$"
  echo "    key_groups:"
  echo "      - age: [$(lista admin app)]"
  echo "  - path_regex: secrets/watchdog/.*\\.yaml\$"
  echo "    key_groups:"
  echo "      - age: [$(lista admin watchdog)]"
} >.sops.yaml

echo ">> .sops.yaml actualizado"
for f in secrets/*/*.yaml; do
  [[ -f $f ]] || continue
  sops updatekeys --yes "$f" >/dev/null
  echo "   recifrado: $f"
done
