# Artículo 6: imágenes OCI construidas con Nix en vez de con un Dockerfile.
# Cada binario está fijado por flake.lock: la imagen sale igual bit a bit y
# solo lleva lo que la app necesita.
{
  pkgs,
  lib,
  notesApi,
  phpWeb,
  vulnDemo,
}:

let
  nodejs = pkgs.nodejs_22;
  php = pkgs.php;
  vulnApp = import ./vuln.nix { inherit pkgs; };

  phpIni = pkgs.writeText "php.ini" ''
    expose_php = Off
    display_errors = Off
    log_errors = On
    error_log = /proc/self/fd/2
    allow_url_fopen = Off
    allow_url_include = Off
    open_basedir = ${phpWeb}/public:${lib.optionalString vulnDemo.enable "${vulnApp}/vuln:"}/tmp
    max_execution_time = 10
    memory_limit = 64M
    post_max_size = 1M
    upload_max_filesize = 1M
    ${lib.optionalString vulnDemo.php ''
      ; Esta app no necesita ejecutar programas (artículo 10).
      disable_functions = exec,passthru,shell_exec,system,proc_open,popen,pcntl_exec
    ''}
  '';

  fpmConf = pkgs.writeText "php-fpm.conf" ''
    [global]
    daemonize = no
    error_log = /proc/self/fd/2

    [web]
    ; El contenedor ya corre sin privilegios (rootless): php-fpm no cambia de usuario.
    listen = 0.0.0.0:9000
    pm = ondemand
    pm.max_children = 8
    pm.process_idle_timeout = 30s
    security.limit_extensions = .php
    clear_env = yes
    catch_workers_output = yes
    decorate_workers_output = no
  '';
in
{
  inherit nodejs php;

  # Node: sin shell ni herramientas.
  notesApi = pkgs.dockerTools.streamLayeredImage {
    name = "notes-api";
    tag = "nix";
    contents = [ pkgs.dockerTools.fakeNss ]; # /etc/passwd y /etc/group mínimos
    config = {
      Cmd = [
        "${nodejs}/bin/node"
        "${notesApi}/lib/node_modules/notes-api/server.js"
      ];
      Env = [ "NODE_ENV=production" ];
      ExposedPorts."3000/tcp" = { };
    };
  };

  # PHP: con /bin/sh y coreutils, como las imágenes oficiales (sin curl ni nc).
  # Es lo realista, y justo por eso hacen falta disable_functions y Tetragon.
  phpWeb = pkgs.dockerTools.streamLayeredImage {
    name = "php-web";
    tag = "nix";
    contents = [
      pkgs.dockerTools.fakeNss
      pkgs.dockerTools.binSh
      pkgs.bashInteractive
      pkgs.coreutils
    ];
    config = {
      Cmd = [
        "${php}/bin/php-fpm"
        "--nodaemonize"
        "--fpm-config"
        "${fpmConf}"
        "-c"
        "${phpIni}"
      ];
      ExposedPorts."9000/tcp" = { };
    };
    extraCommands = ''
      mkdir -p tmp
      chmod 1777 tmp
    '';
  };
}
