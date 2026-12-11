# Artículos 6 y 11: las apps en Podman rootless, dos réplicas de cada una
# y un rollout que las reinicia de una en una (despliegue sin caída).
{
  config,
  lib,
  pkgs,
  apps,
  ...
}:

let
  imagenes = import ./imagenes.nix {
    inherit pkgs lib;
    inherit (apps) notesApi phpWeb;
    vulnDemo = config.prod.vulnDemo;
  };

  # UIDs fijos: nftables filtra la salida por el UID (meta skuid) y valida
  # las reglas al construir.
  uids = {
    notes-api = 2001;
    php-web = 2002;
  };

  usuario = nombre: {
    isNormalUser = true; # rootless necesita subuid/subgid y un home
    uid = uids.${nombre};
    group = nombre;
    home = "/var/lib/contenedores/${nombre}";
    createHome = true;
    linger = true; # su systemd corre aunque nadie inicie sesión
    autoSubUidGidRange = true;
  };

  endurecido = memoria: [
    "--read-only" # nadie modifica la app
    "--tmpfs=/tmp:rw,noexec,nosuid,nodev,size=16m" # se escribe, pero no se ejecuta
    "--cap-drop=all"
    "--security-opt=no-new-privileges"
    "--userns=keep-id" # dentro corre con el UID de su usuario, no como root
    "--pids-limit=64"
    "--memory=${memoria}"
  ];

  notesApi = puerto: {
    image = "notes-api:nix";
    imageStream = imagenes.notesApi; # sin registro: sale del /nix/store
    podman.user = "notes-api";
    ports = [ "127.0.0.1:${toString puerto}:3000" ];
    environment = {
      HOST = "0.0.0.0";
      PORT = "3000";
      PGHOST = "/run/postgresql"; # socket Unix: sin red
      PGDATABASE = "notes";
      PGUSER = "notes_app";
      PGPASSWORD_FILE = "/run/secrets/db-password";
    };
    volumes = [
      "${config.sops.secrets."db-password".path}:/run/secrets/db-password:ro"
      "/run/postgresql:/run/postgresql"
    ];
    extraOptions = endurecido "512m";
  };

  phpWeb = puerto: {
    image = "php-web:nix";
    imageStream = imagenes.phpWeb;
    podman.user = "php-web";
    ports = [ "127.0.0.1:${toString puerto}:9000" ];
    extraOptions = endurecido "256m";
  };

  # Reinicia las réplicas de una en una, esperando a que la primera responda.
  # Si la versión nueva no arranca, se detiene: la réplica b sigue con la
  # vieja y el servicio queda en failed (alerta UnidadSystemdFallida).
  rollout = app: puertos: comprobar: {
    description = "Despliegue sin caída de ${app}";
    wantedBy = [ "multi-user.target" ];
    after = [
      "podman-${app}-a.service"
      "podman-${app}-b.service"
    ];
    # El switch reinicia ESTE servicio (no las réplicas) cuando cambia
    # cualquier cosa de las réplicas: la imagen, los flags, el entorno…
    restartTriggers = [
      config.systemd.units."podman-${app}-a.service".unit
      config.systemd.units."podman-${app}-b.service".unit
    ];
    path = [
      pkgs.curl
      pkgs.systemd
      pkgs.coreutils
      pkgs.fcgi
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      responde() {
        ${comprobar}
      }
      esperar() {
        for _ in $(seq 1 30); do
          responde "$1" && return 0
          sleep 1
        done
        return 1
      }
      systemctl restart podman-${app}-a
      esperar ${toString (lib.elemAt puertos 0)} || { echo "la réplica a no responde: b sigue con la versión vieja"; exit 1; }
      # Si nginx mandó una petición a "a" mientras arrancaba, la da por caída
      # durante fail_timeout (5 s, en nginx.nix). Reiniciar "b" antes deja a
      # nginx sin réplicas vivas: 502. Esperamos a que la vuelva a aceptar.
      sleep 6
      systemctl restart podman-${app}-b
      esperar ${toString (lib.elemAt puertos 1)}
    '';
  };
in
{
  users.users.notes-api = usuario "notes-api";
  users.users.php-web = usuario "php-web";
  users.groups.notes-api.gid = uids.notes-api;
  users.groups.php-web.gid = uids.php-web;

  # La app es la dueña del secreto (lo monta en su contenedor); Postgres lo
  # recibe con LoadCredential (postgres.nix). Si cambia, se aplica sin caída.
  sops.secrets."db-password" = {
    sopsFile = ../../secrets/app/db.yaml;
    owner = "notes-api";
    restartUnits = [
      "notes-db-setup.service"
      "notes-api-rollout.service"
    ];
  };

  virtualisation.podman.enable = true;
  virtualisation.oci-containers = {
    backend = "podman";
    containers = {
      notes-api-a = notesApi 3000;
      notes-api-b = notesApi 3001;
      php-web-a = phpWeb 9000;
      php-web-b = phpWeb 9001;
    };
  };

  systemd.services = {
    # Que el switch no las reinicie a la vez: de eso se encarga el rollout.
    podman-notes-api-a.restartIfChanged = false;
    podman-notes-api-b.restartIfChanged = false;
    podman-php-web-a.restartIfChanged = false;
    podman-php-web-b.restartIfChanged = false;

    notes-api-rollout = rollout "notes-api" [ 3000 3001 ] ''curl -fsS "http://127.0.0.1:$1/api/health" >/dev/null'';
    # php-fpm habla FastCGI, no HTTP: se comprueba con cgi-fcgi.
    php-web-rollout = rollout "php-web" [ 9000 9001 ] ''
      SCRIPT_FILENAME=${apps.phpWeb}/public/index.php REQUEST_METHOD=GET REQUEST_URI=/health \
        cgi-fcgi -bind -connect "127.0.0.1:$1" 2>/dev/null | grep -q '"status":"ok"'
    '';
  };

  # Las conexiones de un contenedor rootless salen del propio servidor con el
  # UID de su usuario. Se les corta cualquier conexión NUEVA, incluso hacia
  # 127.0.0.1 (SSH, métricas, la API de CrowdSec…): solo responden a nginx.
  networking.nftables.tables.apps-egress = {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority filter - 10; policy accept;
        meta skuid { ${toString uids.notes-api}, ${toString uids.php-web} } ct state established,related accept
        meta skuid { ${toString uids.notes-api}, ${toString uids.php-web} } limit rate 10/minute burst 20 packets log prefix "egress-bloqueado: " level info
        meta skuid { ${toString uids.notes-api}, ${toString uids.php-web} } drop
      }
    '';
  };
}
