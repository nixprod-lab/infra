# infra

La configuración completa de la serie **Producción reproducible con NixOS**: dos VPS con NixOS, uno para la app y otro, el *watchdog*, que la vigila, guarda sus logs y sus backups, y avisa al teléfono.

```mermaid
flowchart LR
    subgraph app["VPS app"]
        nginx --> api["notes-api ×2"] --> pg[(PostgreSQL)]
        nginx --> php["php-web ×2"]
        alloy[Alloy]
        restic[restic]
    end
    subgraph watchdog["VPS watchdog"]
        ing[nginx TLS] --> loki[Loki]
        ing --> prom[Prometheus]
        ing --> rest[rest-server]
        prom --> am[Alertmanager] --> ntfy
    end
    alloy -- logs y métricas --> ing
    restic -- backups --> ing
    prom -. health checks .-> nginx
    ntfy --> phone((📱))
```

Todo lo que hay en los servidores está en este repo. Lo que no está en los `.nix`, no existe.

## Los repos de [nixprod-lab](https://github.com/nixprod-lab)

| Repo | Qué decide | Quién escribe |
|---|---|---|
| **infra** (este) | **Cómo** se ejecuta todo: servidores, contenedores, red, secretos, monitoreo | Plataforma |
| [notes-api](https://github.com/nixprod-lab/notes-api) | **Qué** se ejecuta: el código de la API | El equipo de Node |
| [php-web](https://github.com/nixprod-lab/php-web) | **Qué** se ejecuta: el código de la web | El equipo de PHP |
| [serie](https://github.com/nixprod-lab/serie) | Los artículos | — |

Las apps entran aquí como *inputs* del flake (con `inputs.nixpkgs.follows`), y `flake.lock` fija el commit exacto de cada una. Cuando el CI de una app pasa en su `main`, le pide a este repo un PR que actualiza su línea del lock ([`actualizar-app.yml`](.github/workflows/actualizar-app.yml)). Al hacer merge, comin lo despliega con el rollout sin caída.

## Qué hay en cada archivo

| Archivo | Qué hace | Artículo |
|---|---|---|
| [`flota.nix`](flota.nix) | IPs, dominios, red y disco de los dos servidores. **Lo primero que cambias** | 3 |
| [`flake.nix`](flake.nix) | Las configuraciones `app`, `watchdog` y las de la demo `app-vulndemo*`; las apps como inputs | 11 |
| [`modules/vps.nix`](modules/vps.nix) | Disco (disko), red del proveedor, GRUB, Let's Encrypt | 3 |
| [`modules/base.nix`](modules/base.nix) | Usuarios, SSH, firewall, sysctl del kernel, Nix | 4 |
| [`modules/crowdsec.nix`](modules/crowdsec.nix) | CrowdSec + bouncer de nftables; los accesos de nginx al journal | 4 |
| [`modules/sandbox.nix`](modules/sandbox.nix) | El perfil de sandbox de systemd que usan Loki, Alloy y restic | 4 |
| [`hosts/app/contenedores.nix`](hosts/app/contenedores.nix) | Podman rootless, dos réplicas por app, rollout sin caída, egress por usuario | 6, 11 |
| [`hosts/app/imagenes.nix`](hosts/app/imagenes.nix) | Las imágenes OCI hechas con Nix; `php.ini` con `disable_functions` | 6, 10 |
| [`hosts/app/nginx.nix`](hosts/app/nginx.nix) | TLS, cabeceras, `limit_req`, reparto entre réplicas | 6, 11 |
| [`hosts/app/postgres.nix`](hosts/app/postgres.nix) | Postgres solo por socket, roles con mínimo privilegio | 6 |
| [`hosts/app/backup.nix`](hosts/app/backup.nix) | restic cada hora al watchdog y `notes-restore` | 7 |
| [`hosts/app/tetragon.nix`](hosts/app/tetragon.nix) | Bloqueo de ejecución en el kernel, fail-closed | 10 |
| [`modules/agente.nix`](modules/agente.nix) | node_exporter, Alloy (logs y métricas al watchdog) y el latido | 8, 9 |
| [`hosts/watchdog/ingesta.nix`](hosts/watchdog/ingesta.nix) | La puerta de entrada: solo la IP de la app, con usuario y contraseña | 7, 8, 9 |
| [`hosts/watchdog/backups.nix`](hosts/watchdog/backups.nix) | rest-server append-only y la poda semanal | 7 |
| [`hosts/watchdog/prometheus.nix`](hosts/watchdog/prometheus.nix) | Prometheus, blackbox y las alertas de métricas | 8 |
| [`hosts/watchdog/alertas.nix`](hosts/watchdog/alertas.nix) | Alertmanager, ntfy y el dead man's switch | 8 |
| [`hosts/watchdog/loki.nix`](hosts/watchdog/loki.nix) | Loki sin API de borrado y las alertas de logs | 9, 10 |
| [`hosts/watchdog/grafana.nix`](hosts/watchdog/grafana.nix) | Grafana, solo por túnel SSH | 8 |
| [`modules/gitops.nix`](modules/gitops.nix) | comin: cada servidor se despliega solo desde `main` | 11 |
| [`.github/workflows/`](.github/workflows) | CI, vulnix diario, actualización semanal de `flake.lock` y el PR de despliegue de cada app | 11 |
| [`security/`](security) | El escaneo de vulnix y su whitelist | 11 |
| [`scripts/`](scripts) | Generar secretos, `.sops.yaml` e instalar un servidor | 3, 5 |

## Requisitos

- Nix con flakes en tu PC. Todas las herramientas (sops, age, ssh-to-age…) vienen con `nix develop`.
- Dos VPS con cualquier Linux (Ubuntu, por ejemplo), acceso root por SSH y al menos 1,5 GB de RAM.
- Dos subdominios en [DuckDNS](https://www.duckdns.org) apuntando a sus IPs.
- Los repos **públicos** en GitHub: comin descarga este y, al construir, los de las apps, sin credenciales.
- En este repo, el secreto `FLAKE_LOCK_TOKEN` (token con *contents* y *pull-requests* de escritura). Sin él, los PRs automáticos no disparan el CI.
- En cada repo de app, el secreto `INFRA_DISPATCH_TOKEN` (solo sobre `nixprod-lab/infra`, *contents* de escritura). Como ese permiso también deja hacer push, protege `main` aquí: merge solo por PR con el CI en verde.
- Una cuenta gratis en [healthchecks.io](https://healthchecks.io) para el dead man's switch.

## Puesta en marcha

### 0. Tu copia del repo

Este repo es el de la serie: sus secretos están cifrados para las llaves de su autor y de sus servidores, y comin en esos servidores vigila **este** `main`. Para montar los tuyos, haz tu propia copia (*fork*, o *Use this template*) y empieza limpio:

```bash
git clone git@github.com:<tu-usuario>/infra.git && cd infra
git rm -r secrets/ .sops.yaml keys/age/
mkdir -p keys/age
```

Sin esto, `generar-secretos.sh` ve los archivos que ya existen, no los toca (para no perder contraseñas), y tú no podrías descifrarlos.

### 1. Tus llaves

```bash
nix develop
```

- **SSH:** pon tu llave pública en [`keys/ops.pub`](keys/ops.pub). Es la única forma de entrar a los servidores.
- **age:** si no tienes una, créala y guarda la pública en el repo. La privada **nunca** entra al repo: haz un respaldo.

  ```bash
  age-keygen -o ~/.config/sops/age/keys.txt
  age-keygen -y ~/.config/sops/age/keys.txt > keys/age/admin.pub
  ```

### 2. Los datos de los servidores

En el Ubuntu de cada VPS, anota `ip -4 a`, `ip -4 r` y `lsblk`, y cambia todo lo marcado con `CAMBIAR` en [`flota.nix`](flota.nix): las IPs, el gateway, tu correo, tus dominios y, sobre todo, `repo`, la URL de **tu** copia. `instalar.sh` no arranca mientras quede algún `CAMBIAR`.

En Contabo, usa `/32` aunque `ip -4 a` diga otra cosa (el porqué, en el artículo 3).

### 3. Los secretos

```bash
./scripts/sops-config.sh       # .sops.yaml con las llaves que haya en keys/age/
./scripts/generar-secretos.sh  # contraseñas aleatorias, cifradas
sops secrets/watchdog/watchdog.yaml   # pon tu URL de healthchecks.io
```

Al principio los secretos solo están cifrados para ti. Cada servidor se agrega como destinatario al instalarlo.

### 4. Instalar: primero el watchdog, después la app

```bash
ssh-copy-id root@<ip-del-watchdog>
./scripts/instalar.sh watchdog

ssh-copy-id root@<ip-de-la-app>
./scripts/instalar.sh app
```

El script:

1. Genera la llave SSH del servidor en tu PC y la convierte a age.
2. Vuelve a cifrar los secretos para ella.
3. **Te pide que hagas push a `main`.** comin despliega lo que haya en `main` en cuanto el servidor arranca. Si allí los secretos no están cifrados para su llave, no podrá leerlos.
4. Ejecuta nixos-anywhere. **Esto borra el disco del VPS.**

Si prefieres el comando del artículo 3, también funciona. Pero entonces la llave del servidor nace al instalar, y hay que agregarla a los secretos después, como cuenta el artículo 5.

### 5. El teléfono y Grafana

- **ntfy:** en la app, servidor `https://<tu-dominio-del-watchdog>`, topic `alertas`, usuario `celular`. La contraseña está en `sops -d secrets/watchdog/watchdog.yaml` (`ntfy-celular-password`).
- **Grafana:**

  ```bash
  ssh -L 3000:127.0.0.1:3000 ops@<tu-dominio-del-watchdog>
  ```

  Abre http://localhost:3000. Usuario `admin`; la contraseña es `grafana-admin-password`.

## El día a día

| Quiero… | Cómo |
|---|---|
| Cambiar algo | Un PR. El CI construye y pasa vulnix; al hacer merge, comin lo aplica en ~1 min |
| Desplegar una versión de una app | Push a `main` en su repo: llega solo el PR `deploy: <app>` aquí. A mano: `nix flake update notes-api` |
| Probar una app sin publicarla | `nix build .#nixosConfigurations.app.config.system.build.toplevel --override-input notes-api ../notes-api` |
| Ver qué se reiniciaría | `nixos-rebuild dry-activate --flake .#app --target-host ops@<ip> --sudo` |
| Volver atrás | `git revert` del commit. En una emergencia, `sudo nixos-rebuild switch --rollback` en el servidor, pero comin vuelve a aplicar `main` con el siguiente commit |
| Restaurar la base | `sudo notes-restore` (o `sudo notes-restore <snapshot>`) en la app |
| Saber si toca reiniciar por un kernel nuevo | `readlink /run/booted-system/kernel /run/current-system/kernel` |
| Cambiar un secreto | `sops secrets/…/archivo.yaml`, PR y merge. El servicio se reinicia solo |

## La demo de intrusión (artículo 10)

`app-vulndemo*` agrega `/vuln.php`, que ejecuta lo que le pasen en `?cmd=`. **Nunca va a `main`.** Para usarla:

```bash
ssh ops@<ip-de-la-app> sudo systemctl stop comin   # que no la deshaga a mitad
nixos-rebuild switch --flake .#app-vulndemo --target-host ops@<ip-de-la-app> --sudo
# … la demo …
nixos-rebuild switch --flake .#app --target-host ops@<ip-de-la-app> --sudo
ssh ops@<ip-de-la-app> sudo systemctl start comin
```

## Probado en VPS reales

Todo esto se instaló y se probó en dos VPS de Contabo en diciembre de 2026 (las capturas están en los artículos). Los tropiezos que salieron, ya corregidos aquí:

- Contabo: dirección `/32` y `GatewayOnLink`, o los dos servidores no se ven.
- Loki: `memberlist` en `127.0.0.1`, o no arranca con el sandbox.
- CrowdSec: las credenciales dentro de `data_dir`, y `nohostname` en el `access_log` de nginx, o no lee ni un acceso.
- Postgres: `listen_addresses = ""` (sin eso escucha en localhost) y `RuntimeDirectoryPreserve`, o la API no se recupera tras un reinicio.
- nginx `enableReload`, y una espera entre réplicas en el rollout, o hay 502 en los despliegues.
- El token de los PRs automáticos necesita **Contents** y **Pull requests** en escritura, con la organización como dueña.
- `instalar.sh` hace push a `main`: si lo protegiste con un ruleset, desactívalo mientras instalas.
