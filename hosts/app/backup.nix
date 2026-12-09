# Artículo 7: backups cifrados cada hora al watchdog (append-only) y la
# herramienta para restaurarlos.
{
  config,
  lib,
  pkgs,
  flota,
  ...
}:

let
  sandbox = import ../../modules/sandbox.nix { inherit lib; };
  pg = config.services.postgresql.package;
  textfileDir = "/var/lib/node-exporter-textfile";
  secreto = nombre: {
    sopsFile = ../../secrets/app/watchdog.yaml;
    owner = "postgres";
  };

  # Después de cada backup (bien o mal) deja su resultado para Prometheus.
  # Rutas absolutas: un servicio de systemd no tiene awk en el PATH.
  # La etiqueta no puede llamarse "job": Prometheus la reserva.
  metricasBackup = ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    file=${textfileDir}/restic_notes.prom
    now=$(${pkgs.coreutils}/bin/date +%s)
    last_ok=$(${pkgs.gawk}/bin/awk '/^restic_backup_last_success_timestamp_seconds/ {print $2}' "$file" 2>/dev/null || true)
    if [ "''${SERVICE_RESULT:-}" = "success" ]; then ok=1; last_ok=$now; else ok=0; fi
    tmp=$(${pkgs.coreutils}/bin/mktemp ${textfileDir}/.restic_notes.XXXXXX)
    {
      echo "restic_backup_last_run_success{backup=\"notes\"} $ok"
      echo "restic_backup_last_run_timestamp_seconds{backup=\"notes\"} $now"
      [ -n "''${last_ok:-}" ] && echo "restic_backup_last_success_timestamp_seconds{backup=\"notes\"} $last_ok"
    } > "$tmp"
    ${pkgs.coreutils}/bin/chmod 0644 "$tmp"
    ${pkgs.coreutils}/bin/mv "$tmp" "$file"
  '';

  # La misma herramienta para el simulacro y para un desastre real:
  #   sudo notes-restore            el último snapshot
  #   sudo notes-restore 3f2a91c4   uno concreto
  notesRestore = pkgs.writeShellApplication {
    name = "notes-restore";
    runtimeInputs = [
      pg
      pkgs.util-linux
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      snapshot="''${1:-latest}"
      as_pg() { runuser -u postgres -- "$@"; }
      inicio=$(date +%s)

      echo ">> Snapshots disponibles (últimos 5):"
      as_pg restic-notes snapshots --tag postgres --compact | tail -n 7

      echo ">> Recreando la base notes"
      as_pg psql -v ON_ERROR_STOP=1 -qc "DROP DATABASE IF EXISTS notes WITH (FORCE)"
      as_pg psql -v ON_ERROR_STOP=1 -qc "CREATE DATABASE notes OWNER notes_owner"

      echo ">> Restaurando el snapshot $snapshot"
      as_pg restic-notes dump --tag postgres "$snapshot" /notes.dump \
        | as_pg pg_restore --exit-on-error --dbname=notes

      echo ">> Reaplicando roles y permisos"
      systemctl restart notes-db-setup.service

      filas=$(as_pg psql -d notes -tAc "SELECT count(*) FROM notes")
      echo ">> Listo: $filas notas, en $(( $(date +%s) - inicio )) s"
    '';
  };
in
{
  sops.secrets = {
    "restic-password" = secreto "restic-password";
    # watchdog-password ya está declarado en modules/agente.nix (lo usa Alloy).
  };

  # La URL del repositorio lleva la credencial de este servidor ante el watchdog.
  sops.templates."restic-repository" = {
    owner = "postgres";
    content = "rest:https://app:${config.sops.placeholder."watchdog-password"}@${flota.watchdog.dominio}/ingesta/backups/app/";
  };

  services.restic.backups.notes = {
    user = "postgres";
    repositoryFile = config.sops.templates."restic-repository".path;
    passwordFile = config.sops.secrets."restic-password".path; # cifra aquí
    initialize = true;
    # pg_dump va directo a restic: nunca hay un dump sin cifrar en disco.
    command = [
      "${pg}/bin/pg_dump"
      "--format=custom"
      "notes"
    ];
    extraBackupArgs = [
      "--stdin-filename=notes.dump"
      "--tag=postgres"
    ];
    # Sin pruneOpts: con append-only el cliente NO puede borrar.
    timerConfig = {
      OnCalendar = "hourly";
      RandomizedDelaySec = "5m";
      Persistent = true;
    };
    backupCleanupCommand = metricasBackup;
  };

  systemd.services.restic-backups-notes = {
    after = [ "notes-db-setup.service" ];
    serviceConfig = sandbox { escribe = [ textfileDir ]; };
  };

  prod.grupoTextfile = "postgres";
  environment.systemPackages = [ notesRestore ];
}
