# Artículo 8: Alertmanager ─► alertmanager-ntfy ─► ntfy ─► teléfono.
# Y el dead man's switch a healthchecks.io, por si el que cae es el watchdog.
{
  config,
  flota,
  ...
}:

let
  ph = config.sops.placeholder;
  secreto = {
    sopsFile = ../../secrets/watchdog/watchdog.yaml;
  };
  hook = enviarResuelta: {
    url = "http://127.0.0.1:8111/hook";
    send_resolved = enviarResuelta;
  };
in
{
  sops.secrets = {
    "ntfy-alertas-hash" = secreto;
    "ntfy-alertas-token" = secreto;
    "ntfy-celular-hash" = secreto;
    "healthchecks-url" = secreto; # https://hc-ping.com/<tu-uuid>
  };

  # Usuarios de ntfy declarados en la configuración:
  #   alertas  solo PUBLICA en el topic "alertas" (lo usa Alertmanager)
  #   celular  solo LEE ese topic (lo usas en el teléfono)
  sops.templates."ntfy.env" = {
    restartUnits = [ "ntfy-sh.service" ];
    content = ''
      NTFY_AUTH_USERS=alertas:${ph."ntfy-alertas-hash"}:user,celular:${ph."ntfy-celular-hash"}:user
      NTFY_AUTH_ACCESS=alertas:alertas:wo,celular:alertas:ro
      NTFY_AUTH_TOKENS=alertas:${ph."ntfy-alertas-token"}:alertmanager
    '';
  };

  sops.templates."alertmanager-ntfy.yml" = {
    restartUnits = [ "alertmanager-ntfy.service" ];
    content = builtins.toJSON { ntfy.auth.token = ph."ntfy-alertas-token"; };
  };

  services.prometheus.alertmanager = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9093;
    extraFlags = [ "--cluster.listen-address=" ]; # sin modo cluster
    configuration = {
      route = {
        receiver = "ntfy";
        group_by = [
          "alertname"
          "host"
        ];
        group_wait = "10s";
        group_interval = "1m";
        repeat_interval = "4h";
        routes = [
          {
            # El "sigo vivo" va a healthchecks.io cada pocos minutos.
            matchers = [ ''alertname="Watchdog"'' ];
            receiver = "deadmans-switch";
            group_wait = "0s";
            group_interval = "1m";
            repeat_interval = "5m";
          }
          {
            # Informativas (alguien entró por SSH): sin el aviso de "resuelta".
            matchers = [ ''severity="info"'' ];
            receiver = "ntfy-info";
          }
        ];
      };
      receivers = [
        {
          name = "ntfy";
          webhook_configs = [ (hook true) ];
        }
        {
          name = "ntfy-info";
          webhook_configs = [ (hook false) ];
        }
        {
          name = "deadmans-switch";
          webhook_configs = [
            {
              url_file = "/run/credentials/alertmanager.service/healthchecks-url";
              send_resolved = false;
            }
          ];
        }
      ];
      # Si la app entera está caída, no avisar de cada cosa menor por separado.
      inhibit_rules = [
        {
          source_matchers = [ ''alertname=~"SinMetricas|HealthCheckFallando"'' ];
          target_matchers = [ ''severity="warning"'' ];
          equal = [ "host" ];
        }
      ];
    };
  };
  systemd.services.alertmanager.serviceConfig.LoadCredential = [
    "healthchecks-url:${config.sops.secrets."healthchecks-url".path}"
  ];

  services.prometheus.alertmanager-ntfy = {
    enable = true;
    settings = {
      http.addr = "127.0.0.1:8111";
      ntfy = {
        baseurl = "http://127.0.0.1:2586";
        notification = {
          topic = "alertas";
          templates = {
            title = ''
              {{ if eq .Status "resolved" }}Resuelta: {{ else }}{{ if eq .Labels.severity "critical" }}[CRÍTICA] {{ end }}{{ end }}{{ .Labels.alertname }}{{ with .Labels.host }} · {{ . }}{{ end }}
            '';
            description = ''
              {{ index .Annotations "summary" }}
            '';
          };
        };
      };
    };
    extraConfigFiles = [ config.sops.templates."alertmanager-ntfy.yml".path ];
  };

  # En el teléfono: servidor https://<watchdog>, topic "alertas", usuario "celular".
  services.ntfy-sh = {
    enable = true;
    settings = {
      base-url = "https://${flota.watchdog.dominio}";
      listen-http = "127.0.0.1:2586";
      behind-proxy = true;
      auth-file = "/var/lib/ntfy-sh/user.db";
      auth-default-access = "deny-all"; # sin acceso anónimo
      enable-login = true;
      cache-file = "/var/lib/ntfy-sh/cache.db";
      cache-duration = "72h";
    };
    environmentFile = config.sops.templates."ntfy.env".path;
  };
}
