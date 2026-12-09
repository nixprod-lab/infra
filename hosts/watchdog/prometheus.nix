# Artículo 8: Prometheus recibe las métricas que ENVÍA la app (remote write),
# comprueba la app desde fuera (blackbox) y evalúa las alertas.
{
  lib,
  pkgs,
  flota,
  ...
}:

let
  alerta = nombre: expr: para: severidad: resumen: {
    alert = nombre;
    inherit expr;
    labels.severity = severidad;
    annotations.summary = resumen;
  } // lib.optionalAttrs (para != null) { for = para; };

  reglas = pkgs.writeText "alertas.yml" (
    builtins.toJSON {
      groups = [
        {
          name = "disponibilidad";
          rules = [
            (alerta "HealthCheckFallando" ''probe_success{job="health"} == 0'' "1m" "critical"
              "Health check caído: {{ $labels.instance }}"
            )
            (alerta "RespuestaLenta" ''probe_duration_seconds{job="health"} > 2'' "5m" "warning"
              "{{ $labels.instance }} tarda más de 2 s en responder"
            )
            (alerta "SSHNoResponde" ''probe_success{job="ssh"} == 0'' "2m" "warning"
              "El SSH de {{ $labels.host }} no responde"
            )
            (alerta "PostgresCaido" "pg_up == 0" "1m" "critical" "PostgreSQL no responde en {{ $labels.host }}")
            # El silencio también avisa.
            (alerta "SinMetricas" ''absent_over_time(up{host="app", job="node"}[5m])'' null "critical"
              "No llegan métricas de la app desde hace 5 minutos"
            )
            # Dead man's switch: SIEMPRE activa. Alertmanager la manda a
            # healthchecks.io; si deja de llegar, el watchdog está caído.
            (alerta "Watchdog" "vector(1)" null "none" "El watchdog sigue vivo")
          ];
        }
        {
          name = "recursos";
          rules = [
            (alerta "UnidadSystemdFallida" ''node_systemd_unit_state{state="failed"} == 1'' "2m" "warning"
              "{{ $labels.name }} falló en {{ $labels.host }}"
            )
            (alerta "DiscoCasiLleno"
              ''node_filesystem_avail_bytes{fstype=~"ext4|xfs|btrfs"} / node_filesystem_size_bytes < 0.15''
              "5m"
              "warning"
              "Menos del 15 % libre en {{ $labels.mountpoint }} ({{ $labels.host }})"
            )
            (alerta "MemoriaAlta" "1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes > 0.9" "5m"
              "warning"
              "Memoria por encima del 90 % en {{ $labels.host }}"
            )
          ];
        }
        {
          name = "backups";
          rules = [
            (alerta "BackupFallido" "restic_backup_last_run_success == 0" null "critical"
              "El último backup de {{ $labels.backup }} falló"
            )
            (alerta "BackupDesactualizado" "time() - restic_backup_last_success_timestamp_seconds > 2 * 3600" null
              "critical"
              "Hace más de 2 h que no hay un backup correcto de {{ $labels.backup }}"
            )
          ];
        }
      ];
    }
  );

  # blackbox: Prometheus le pide que visite cada URL y mire la respuesta.
  sonda = job: modulo: targets: {
    job_name = job;
    metrics_path = "/probe";
    params.module = [ modulo ];
    static_configs = targets;
    relabel_configs = [
      {
        source_labels = [ "__address__" ];
        target_label = "__param_target";
      }
      {
        source_labels = [ "__param_target" ];
        target_label = "instance";
      }
      {
        target_label = "__address__";
        replacement = "127.0.0.1:9115";
      }
    ];
  };

  local = job: puerto: {
    job_name = job;
    static_configs = [
      {
        targets = [ "127.0.0.1:${toString puerto}" ];
        labels.host = "watchdog";
      }
    ];
  };
in
{
  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9090;
    retentionTime = "30d";
    globalConfig = {
      scrape_interval = "15s";
      evaluation_interval = "15s";
    };
    # Las reglas se validan con promtool al construir: si escribes mal una,
    # falla la build, no la alerta el día que tenía que saltar.
    ruleFiles = [ reglas ];
    alertmanagers = [ { static_configs = [ { targets = [ "127.0.0.1:9093" ]; } ]; } ];
    extraFlags = [ "--web.enable-remote-write-receiver" ];

    scrapeConfigs = [
      (local "node" 9100)
      (local "loki" 3100)
      (local "restic-rest-server" 8000)
      (local "prometheus" 9090)
      (sonda "health" "http_ok" [
        {
          targets = [
            "https://${flota.app.dominio}/api/health"
            "https://${flota.app.dominio}/health"
          ];
        }
      ])
      (sonda "ssh" "ssh_banner" [
        {
          targets = [ "${flota.app.ip}:22" ];
          labels.host = "app";
        }
      ])
    ];

    exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      configFile = pkgs.writeText "blackbox.yml" (
        builtins.toJSON {
          modules = {
            # Un 200 no basta: el cuerpo tiene que decir "status":"ok".
            http_ok = {
              prober = "http";
              timeout = "5s";
              http = {
                preferred_ip_protocol = "ip4";
                fail_if_body_not_matches_regexp = [ ''"status":"ok"'' ];
              };
            };
            ssh_banner = {
              prober = "tcp";
              timeout = "5s";
              tcp.query_response = [ { expect = "^SSH-2.0-"; } ];
            };
          };
        }
      );
    };
  };
}
