#!/usr/bin/env bash
# Instala NixOS en un VPS con nixos-anywhere (artículo 3). BORRA SU DISCO.
#
#   ./scripts/instalar.sh app
#   ./scripts/instalar.sh watchdog
#
# Antes: cambia los "# CAMBIAR" de flota.nix y copia tu llave al root del Ubuntu:
#   ssh-copy-id root@<ip>
#
# El huevo y la gallina de sops (artículo 5): el servidor descifra sus
# secretos con su llave SSH de host, pero esa llave normalmente nace al
# instalar. Por eso la generamos aquí, ciframos los secretos para ella y
# nixos-anywhere la deja en el disco (--extra-files) antes del primer arranque.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v ssh-to-age >/dev/null && command -v sops >/dev/null \
  || exec nix develop --command "$0" "$@"

host=${1:?uso: instalar.sh app|watchdog}
[[ $host == app || $host == watchdog ]] || { echo "host desconocido: $host"; exit 1; }

if grep -q "# CAMBIAR" flota.nix; then
  echo "Primero cambia los valores marcados con CAMBIAR en flota.nix"; exit 1
fi
ip=$(nix eval --raw --file flota.nix "$host.ip")
[[ -f secrets/app/db.yaml ]] || { echo "Faltan los secretos: ./scripts/generar-secretos.sh"; exit 1; }

echo ">> Comprobando que entro como root a $ip…"
ssh -o BatchMode=yes "root@$ip" 'echo "   $(. /etc/os-release; echo $PRETTY_NAME)"; lsblk -dno NAME,SIZE,TYPE | sed "s/^/   disco: /"' \
  || { echo "No entro como root con tu llave. Haz antes: ssh-copy-id root@$ip"; exit 1; }

extra=$(mktemp -d)
trap 'rm -rf "$extra"' EXIT
install -d -m 0755 "$extra/etc/ssh"
ssh-keygen -q -t ed25519 -N "" -C "root@$host" -f "$extra/etc/ssh/ssh_host_ed25519_key"
ssh-to-age <"$extra/etc/ssh/ssh_host_ed25519_key.pub" >"keys/age/$host.pub"
echo ">> Llave age del servidor: $(cat "keys/age/$host.pub")"
./scripts/sops-config.sh

echo ">> Construyendo .#$host en tu PC…"
nix build --no-link ".#nixosConfigurations.$host.config.system.build.toplevel"

# comin despliega lo que haya en main en cuanto el servidor arranca. Si main
# todavía no tiene los secretos cifrados para esta llave, el servidor no
# podrá descifrarlos: primero el push, después la instalación.
cat <<AVISO

>> Antes de seguir, sube a main la llave nueva y los secretos recifrados:
     git add keys/age/$host.pub .sops.yaml secrets/
     git commit -m "$host: llave age del servidor"
     git push
AVISO
read -r -p "¿Ya está en main? (si/no): " ok
[[ $ok == si ]] || { echo "Cancelado. Vuelve a ejecutar el script después del push (generará otra llave)."; exit 1; }

echo
read -r -p "Se BORRARÁ el disco de $ip y se instalará .#$host. Escribe 'si' para seguir: " ok
[[ $ok == si ]] || { echo "Cancelado"; exit 1; }

nix run github:nix-community/nixos-anywhere -- \
  --flake ".#$host" \
  --extra-files "$extra" \
  --target-host "root@$ip"

ssh-keygen -R "$ip" >/dev/null 2>&1 || true
cat <<FIN

>> Instalado. Desde ahora se entra solo con llave y como ops:
     ssh ops@$ip
   Desde ahora cada cambio llega por main: comin lo aplica solo.
FIN
