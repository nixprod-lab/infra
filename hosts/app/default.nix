# El servidor de la app (artículos 6, 7 y 10).
#
#   internet ─► nginx :443 ─┬─ /api/ ─► notes-api-a :3000 / notes-api-b :3001 ─► Postgres (socket Unix)
#                           └─ /     ─► php-web-a   :9000 / php-web-b   :9001
#
#   Cada app corre en contenedores Podman rootless, con su propio usuario y
#   sin poder abrir conexiones nuevas (ni a internet ni al propio servidor).
#   Logs, métricas y backups SALEN hacia el watchdog; nadie entra a buscarlos.
{ lib, config, ... }:

{
  imports = [
    ./nginx.nix
    ./contenedores.nix
    ./postgres.nix
    ./backup.nix
    ./tetragon.nix
  ];

  warnings = lib.optional config.prod.vulnDemo.enable "prod.vulnDemo está ACTIVADO: /vuln.php ejecuta comandos. Solo para la demo del artículo 10.";
}
