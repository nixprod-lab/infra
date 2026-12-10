# Artículo 6: PostgreSQL solo por socket Unix, con roles de mínimo privilegio.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  pg = config.services.postgresql.package;
in
{
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17;
    # Solo el socket Unix. Sin enableTCPIP, NixOS igual escucha en
    # localhost:5432; con listen_addresses vacío, el puerto ni existe.
    settings = {
      listen_addresses = lib.mkForce "";
      password_encryption = "scram-sha-256";
      log_connections = true; # artículo 9: quién se conectó y con qué usuario
      log_disconnections = true;
      log_line_prefix = "%m [%p] %q%u@%d ";
      max_connections = 50;
    };
    # mkForce: no queda ninguna regla por defecto más permisiva.
    authentication = lib.mkForce ''
      # TYPE  DATABASE  USER       METHOD
      local   all       postgres   peer
      local   notes     notes_app  scram-sha-256
    '';
  };

  # Roles y esquema. Idempotente: corre en cada arranque, en cada despliegue
  # y después de restaurar un backup (notes-restore).
  #   notes_owner  dueño del esquema, NOLOGIN
  #   notes_app    lo que usa la app: SELECT + INSERT, nada más
  systemd.services.notes-db-setup = {
    description = "Roles y esquema de la base notes";
    wantedBy = [ "multi-user.target" ];
    after = [
      "postgresql.service"
      "postgresql-setup.service"
    ];
    requires = [ "postgresql.service" ];
    path = [ pg ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "postgres";
      # La contraseña llega como credencial de systemd: nunca en el entorno.
      LoadCredential = "db-password:${config.sops.secrets."db-password".path}";
    };
    script = ''
      set -euo pipefail
      pw="$(cat "$CREDENTIALS_DIRECTORY/db-password")"
      psql -v ON_ERROR_STOP=1 -v pw="$pw" <<'SQL'
      SELECT 'CREATE ROLE notes_owner NOLOGIN'
        WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'notes_owner') \gexec
      SELECT 'CREATE ROLE notes_app LOGIN'
        WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'notes_app') \gexec
      ALTER ROLE notes_app WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE
        CONNECTION LIMIT 20 PASSWORD :'pw';
      SELECT 'CREATE DATABASE notes OWNER notes_owner'
        WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'notes') \gexec

      \connect notes
      REVOKE ALL ON DATABASE notes FROM PUBLIC;
      GRANT CONNECT ON DATABASE notes TO notes_app;
      REVOKE CREATE ON SCHEMA public FROM PUBLIC;
      GRANT USAGE ON SCHEMA public TO notes_app;

      CREATE TABLE IF NOT EXISTS notes (
        id         bigserial PRIMARY KEY,
        body       text NOT NULL CHECK (length(body) BETWEEN 1 AND 500),
        created_at timestamptz NOT NULL DEFAULT now()
      );
      ALTER TABLE notes OWNER TO notes_owner;
      GRANT SELECT, INSERT ON notes TO notes_app;   -- ni DELETE, ni DROP, ni ALTER
      GRANT USAGE ON SEQUENCE notes_id_seq TO notes_app;
      SQL
    '';
  };

  # Los contenedores montan /run/postgresql. Por defecto systemd lo borra y lo
  # recrea en cada reinicio de Postgres: el contenedor se queda con el
  # directorio viejo, no ve el socket nuevo (ENOENT) y la app no se recupera
  # sola. Conservándolo, el socket nuevo aparece donde el contenedor mira.
  systemd.services.postgresql.serviceConfig.RuntimeDirectoryPreserve = "yes";

  # Las apps no arrancan antes de que exista su rol.
  systemd.services.podman-notes-api-a.after = [ "notes-db-setup.service" ];
  systemd.services.podman-notes-api-b.after = [ "notes-db-setup.service" ];

  services.prometheus.exporters.postgres = {
    enable = true;
    listenAddress = "127.0.0.1";
    runAsLocalSuperUser = true;
  };
  prod.metricasLocales.postgres = 9187;
}
