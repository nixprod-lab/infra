#!/usr/bin/env bash
# Escanea los sistemas del flake en busca de CVEs con vulnix.
#
#   ./security/vulnix.sh             # app y watchdog
#   ./security/vulnix.sh app         # solo ese
#
# Sale con código 1 si hay CVEs que NO están en security/vulnix-whitelist.toml:
# eso es lo que bloquea el PR. Los de la whitelist se cuentan, pero no bloquean.
#
# Escribe el reporte en Markdown en la salida estándar y, si existen, en
# $GITHUB_STEP_SUMMARY (resumen del job en GitHub) y en $VULNIX_REPORT (el
# workflow diario lo usa como cuerpo del issue).
#
# Escanea el closure de runtime de cada sistema (-C): lo que de verdad queda
# instalado en el servidor, incluidas las imágenes de los contenedores. Las
# herramientas que solo se usan para compilar no cuentan.
set -euo pipefail
cd "$(dirname "$0")/.."

whitelist=${VULNIX_WHITELIST:-security/vulnix-whitelist.toml}  # se puede cambiar para probar
hosts=("$@")
[[ ${#hosts[@]} -gt 0 ]] || hosts=(app watchdog)

# vulnix y jq de la MISMA versión de nixpkgs que fija flake.lock.
if ! command -v vulnix >/dev/null || ! command -v jq >/dev/null; then
  exec nix shell --inputs-from . nixpkgs#vulnix nixpkgs#jq -c "$0" "$@"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for host in "${hosts[@]}"; do
  echo ">> $host: construyendo y escaneando…" >&2
  top=$(nix build --no-link --print-out-paths ".#nixosConfigurations.$host.config.system.build.toplevel")
  # Código de salida de vulnix: 0 limpio, 1 solo aceptados, 2 hay pendientes.
  # Lo decidimos nosotros a partir del JSON, así que no lo usamos.
  vulnix --closure --json --show-whitelisted --whitelist "$whitelist" "$top" >"$tmp/$host.json" || true
  jq -e 'type == "array"' "$tmp/$host.json" >/dev/null \
    || { echo "vulnix no devolvió JSON para $host" >&2; exit 2; }
  jq --arg host "$host" 'map(. + {host: $host})' "$tmp/$host.json" >"$tmp/$host.tagged.json"
done

# Una fila por (paquete, CVE), con la lista de servidores donde aparece.
jq -s '
  add
  | map(. as $p
      | ($p.affected_by | map({cve: ., aceptado: false}))
        + ($p.whitelisted | map({cve: ., aceptado: true}))
      | map(. + {paquete: $p.pname, version: $p.version, host: $p.host,
                 cvss: ($p.cvssv3_basescore[.cve] // null),
                 descripcion: (($p.description[.cve] // "") | gsub("\\s+"; " ") | .[0:140])}))
  | flatten
  | group_by([.paquete, .cve])
  | map(.[0] + {hosts: (map(.host) | unique)})
  | sort_by(-(.cvss // 0))
' "$tmp"/*.tagged.json >"$tmp/todo.json"

pendientes=$(jq '[.[] | select(.aceptado | not)] | length' "$tmp/todo.json")
aceptados=$(jq '[.[] | select(.aceptado)] | length' "$tmp/todo.json")

{
  echo "## Vulnerabilidades (vulnix)"
  echo
  echo "Sistemas: \`${hosts[*]}\` · nixpkgs: \`$(jq -r '.nodes.nixpkgs.locked.narHash // "?"' flake.lock | cut -c1-20)…\`"
  echo
  if [[ $pendientes -eq 0 ]]; then
    echo "**Sin CVEs pendientes.** $aceptados revisados en la whitelist."
  else
    echo "**$pendientes CVEs sin revisar** (y $aceptados ya revisados en la whitelist)."
    echo
    echo "| CVSS | Paquete | CVE | Servidores | Descripción |"
    echo "|---|---|---|---|---|"
    jq -r '.[] | select(.aceptado | not)
      | "| \(.cvss // "?") | \(.paquete) \(.version) | [\(.cve)](https://nvd.nist.gov/vuln/detail/\(.cve)) | \(.hosts | join(", ")) | \(.descripcion | gsub("\\|"; "/")) |"' \
      "$tmp/todo.json"
    echo
    echo "Para cada uno: ¿lo arregla actualizar \`flake.lock\`? ¿es otro producto? ¿aplica a estos servidores?"
    echo "Corrígelo o agrégalo a \`security/vulnix-whitelist.toml\` con el motivo (y \`until\` si es un riesgo aceptado)."
  fi
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}" "${VULNIX_REPORT:-/dev/null}"

[[ $pendientes -eq 0 ]]
