# Artículos 9 y 10: Loki sin API de borrado, 30 días de retención y
# alertas sobre los logs (las evalúa el ruler y van a Alertmanager).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  sandbox = import ../../modules/sandbox.nix { inherit lib; };

  alerta = nombre: expr: severidad: resumen: {
    alert = nombre;
    inherit expr;
    labels.severity = severidad;
    annotations.summary = resumen;
  };

  reglas = pkgs.writeTextDir "fake/seguridad.yaml" (
    builtins.toJSON {
      groups = [
        {
          name = "seguridad";
          interval = "30s";
          rules = [
            # Artículo 10: PHP y Node nunca ejecutan programas.
            (alerta "EjecucionEnApp"
              ''sum by (host) (count_over_time({job="tetragon"} |= "process_kprobe" [2m])) > 0''
              "critical"
              "Un proceso de la app en {{ $labels.host }} intentó ejecutar un programa (posible RCE)"
            )
            (alerta "EjecucionBloqueada"
              ''sum by (host) (count_over_time({job="tetragon"} |= "KPROBE_ACTION_SIGKILL" [2m])) > 0''
              "critical"
              "Tetragon bloqueó una ejecución desde la app en {{ $labels.host }}"
            )
            (alerta "EgressBloqueado"
              ''sum by (host) (count_over_time({transport="kernel"} |= "egress-bloqueado: " [2m])) > 0''
              "critical"
              "Una app en {{ $labels.host }} intentó conectarse a donde no debe"
            )
            (alerta "FuerzaBrutaSSH"
              ''sum by (host) (count_over_time({unit="sshd.service"} |~ "Invalid user|Failed publickey|Connection closed by authenticating user" [5m])) > 10''
              "warning"
              "Muchos intentos de login SSH fallidos en {{ $labels.host }}"
            )
            # Casi nadie entra a estos servidores: cada login es noticia.
            (alerta "LoginSSH"
              ''sum by (host, usuario, origen) (count_over_time({unit="sshd.service"} |~ `Accepted \S+ for ` | regexp `Accepted \S+ for (?P<usuario>\S+) from (?P<origen>\S+)` [1m])) > 0''
              "info"
              "{{ $labels.usuario }} entró por SSH a {{ $labels.host }} desde {{ $labels.origen }}"
            )
            # El silencio también avisa: la app escribe un latido cada 5 min.
            (alerta "SinLogs"
              ''absent_over_time({host="app", unit="latido.service"}[15m])''
              "critical"
              "No llegan logs de la app desde hace 15 min: ¿servidor caído o alguien apagó el agente?"
            )
          ];
        }
      ];
    }
  );
in
{
  services.loki = {
    enable = true;
    configuration = {
      auth_enabled = false;
      server = {
        http_listen_address = "127.0.0.1";
        http_listen_port = 3100;
        grpc_listen_address = "127.0.0.1";
        grpc_listen_port = 9096;
        log_level = "warn";
      };
      common = {
        path_prefix = "/var/lib/loki";
        replication_factor = 1;
        ring = {
          instance_addr = "127.0.0.1";
          kvstore.store = "inmemory";
        };
        storage.filesystem = {
          chunks_directory = "/var/lib/loki/chunks";
          rules_directory = "/var/lib/loki/rules";
        };
      };
      # gRPC solo escucha en localhost: sin esto las consultas se cuelgan.
      frontend.address = "127.0.0.1";
      # Sin esto, memberlist busca su dirección en eth0/en0. En el VPS la
      # interfaz se llama distinto y, con el sandbox, Loki no arranca.
      memberlist = {
        advertise_addr = "127.0.0.1";
        bind_addr = [ "127.0.0.1" ];
      };
      schema_config.configs = [
        {
          from = "2026-01-01";
          store = "tsdb";
          object_store = "filesystem";
          schema = "v13";
          index = {
            prefix = "index_";
            period = "24h";
          };
        }
      ];
      limits_config = {
        retention_period = "720h"; # 30 días
        reject_old_samples = true;
        reject_old_samples_max_age = "168h";
        deletion_mode = "disabled"; # nadie puede borrar logs
      };
      compactor = {
        working_directory = "/var/lib/loki/compactor";
        retention_enabled = true;
        delete_request_store = "filesystem";
      };
      ruler = {
        storage = {
          type = "local";
          local.directory = "${reglas}";
        };
        rule_path = "/var/lib/loki/rules-tmp";
        alertmanager_url = "http://127.0.0.1:9093";
        ring.kvstore.store = "inmemory";
        evaluation_interval = "30s";
      };
      analytics.reporting_enabled = false;
    };
  };

  # Loki solo escribe en su directorio. Necesita AF_NETLINK para arrancar.
  systemd.services.loki.serviceConfig = sandbox {
    escribe = [ config.services.loki.dataDir ];
    sockets = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
      "AF_NETLINK"
    ];
    extra.ProtectSystem = lib.mkForce "strict";
  };
}
