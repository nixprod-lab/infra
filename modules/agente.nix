# Artículos 8 y 9: el agente de observabilidad de cada servidor.
#
#   node_exporter  métricas del sistema, solo en 127.0.0.1
#   Alloy          lee el journal y lo envía a Loki; en la app, además,
#                  recoge las métricas locales y las ENVÍA al watchdog
#                  (remote write). La app no abre ningún puerto nuevo.
#   latido         una línea en el journal cada 5 min: si deja de llegar
#                  al watchdog, salta la alerta SinLogs.
{
  config,
  lib,
  pkgs,
  flota,
  ...
}:

let
  sandbox = import ./sandbox.nix { inherit lib; };
  host = config.networking.hostName;
  esWatchdog = host == "watchdog";
  credencial = "/run/credentials/alloy.service/watchdog-password";

  autenticacion = ''
    basic_auth {
      username      = "${host}"
      password_file = "${credencial}"
    }
  '';

  urlLogs =
    if esWatchdog then
      "http://127.0.0.1:3100/loki/api/v1/push"
    else
      "https://${flota.watchdog.dominio}/ingesta/logs/loki/api/v1/push";
in
lib.mkMerge [
  {
    services.prometheus.exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9100;
      enabledCollectors = [
        "systemd" # UnidadSystemdFallida
        "processes"
      ];
      # Métricas que escriben los scripts (el resultado del último backup).
      extraFlags = [ "--collector.textfile.directory=/var/lib/node-exporter-textfile" ];
    };
    systemd.tmpfiles.rules = [
      "d /var/lib/node-exporter-textfile 0775 root ${config.prod.grupoTextfile} -"
    ];

    services.alloy = {
      enable = true;
      extraFlags = [ "--disable-reporting" ];
    };
    # Alloy trae un JIT (para las regex) que necesita memoria escribible y
    # ejecutable: sin esta excepción entra en pánico (artículo 9).
    systemd.services.alloy.serviceConfig = sandbox { extra.MemoryDenyWriteExecute = false; };

    environment.etc."alloy/logs.alloy".text = ''
      // Etiquetas para buscar en Loki: host, unit, transport, level.
      loki.relabel "journal" {
        forward_to = []
        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
        }
        rule {
          source_labels = ["__journal__transport"]
          target_label  = "transport"
        }
        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }
        rule {
          source_labels = ["__journal_syslog_identifier"]
          target_label  = "syslog_identifier"
        }
      }

      loki.source.journal "sistema" {
        forward_to    = [loki.write.watchdog.receiver]
        relabel_rules = loki.relabel.journal.rules
        labels        = { host = "${host}", job = "journal" }
        max_age       = "12h"
      }

      loki.write "watchdog" {
        endpoint {
          url = "${urlLogs}"
          ${lib.optionalString (!esWatchdog) ''
            ${autenticacion}
            // Por defecto Alloy se rinde a los ~8 min y DESCARTA los logs.
            // Con esto aguanta unas 3 h de watchdog caído sin perder nada.
            max_backoff_retries = 40
          ''}
        }
      }
    '';
  }

  # Solo en la app: envía las métricas y el latido al watchdog.
  (lib.mkIf (!esWatchdog) {
    prod.metricasLocales.node = 9100;

    sops.secrets."watchdog-password".sopsFile = ../secrets/app/watchdog.yaml;
    systemd.services.alloy.serviceConfig.LoadCredential = [
      "watchdog-password:${config.sops.secrets."watchdog-password".path}"
    ];

    environment.etc."alloy/metricas.alloy".text = ''
      prometheus.scrape "local" {
        targets = [
          ${lib.concatStringsSep ",\n    " (
            lib.mapAttrsToList (
              job: port: ''{"__address__" = "127.0.0.1:${toString port}", "job" = "${job}", "host" = "${host}"}''
            ) config.prod.metricasLocales
          )},
        ]
        scrape_interval = "15s"
        forward_to      = [prometheus.remote_write.watchdog.receiver]
      }

      prometheus.remote_write "watchdog" {
        endpoint {
          url = "https://${flota.watchdog.dominio}/ingesta/metricas"
          ${autenticacion}
        }
      }
    '';

    systemd.services.latido = {
      description = "Latido para el watchdog (alerta SinLogs)";
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        ExecStart = "${pkgs.coreutils}/bin/echo latido";
      };
    };
    systemd.timers.latido = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1m";
        OnUnitActiveSec = "5m";
      };
    };
  })
]
