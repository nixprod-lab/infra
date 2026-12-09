# Artículo 7: rest-server en modo append-only. La app puede agregar
# backups, nunca borrarlos. La poda de los viejos la hace el watchdog.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  repoDir = "/var/lib/restic";
in
{
  # Del archivo de la app (cifrado también para el watchdog): la contraseña
  # del repositorio, para podar, y el hash de su credencial, para dejarla entrar.
  sops.secrets = {
    "restic-password-app" = {
      sopsFile = ../../secrets/app/watchdog.yaml;
      key = "restic-password";
      owner = "restic";
    };
    "watchdog-hash-app" = {
      sopsFile = ../../secrets/app/watchdog.yaml;
      key = "watchdog-hash";
    };
  };

  # El mismo usuario para nginx (ingesta) y rest-server, cada uno con su copia.
  sops.templates = {
    "rest-htpasswd" = {
      owner = "restic";
      content = "app:${config.sops.placeholder."watchdog-hash-app"}\n";
      restartUnits = [ "restic-rest-server.service" ];
    };
    "ingesta-htpasswd" = {
      owner = "nginx";
      content = "app:${config.sops.placeholder."watchdog-hash-app"}\n";
    };
  };

  services.restic.server = {
    enable = true;
    listenAddress = "127.0.0.1:8000"; # se entra por nginx con TLS
    dataDir = repoDir;
    appendOnly = true; # se puede agregar, nunca borrar
    privateRepos = true; # cada servidor solo ve su repositorio
    htpasswd-file = config.sops.templates."rest-htpasswd".path;
    prometheus = true;
    extraFlags = [ "--prometheus-no-auth" ];
  };

  # Retención: 24 por hora, 7 por día, 4 por semana, 6 por mes.
  # Trade-off: para podar hace falta la contraseña del repo, así que el
  # watchdog podría leer los backups. Si no es aceptable, poda desde tu PC.
  systemd.services.restic-prune-app = {
    description = "Poda de los backups de la app";
    path = [ pkgs.restic ];
    environment = {
      RESTIC_REPOSITORY = "${repoDir}/app";
      RESTIC_PASSWORD_FILE = config.sops.secrets."restic-password-app".path;
      RESTIC_CACHE_DIR = "/var/cache/restic-prune-app";
    };
    unitConfig.ConditionPathExists = "${repoDir}/app/config";
    serviceConfig = {
      Type = "oneshot";
      User = "restic";
      CacheDirectory = "restic-prune-app";
    };
    script = ''
      restic forget --prune --keep-hourly 24 --keep-daily 7 --keep-weekly 4 --keep-monthly 6
      restic check
    '';
  };
  systemd.timers.restic-prune-app = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 04:00";
      Persistent = true;
    };
  };
}
