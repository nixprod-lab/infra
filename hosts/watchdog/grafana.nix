# Artículo 8: Grafana solo en localhost. Se entra con un túnel SSH:
#   ssh -L 3000:127.0.0.1:3000 ops@<watchdog>   y abre http://localhost:3000
{ config, ... }:

let
  secreto = {
    sopsFile = ../../secrets/watchdog/watchdog.yaml;
    owner = "grafana";
  };
in
{
  sops.secrets = {
    "grafana-admin-password" = secreto;
    "grafana-secret-key" = secreto;
  };

  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "127.0.0.1";
        http_port = 3000;
        root_url = "http://localhost:3000/";
      };
      security = {
        admin_user = "admin";
        # $__file: Grafana lee el valor al arrancar; nunca pasa por el /nix/store.
        admin_password = "$__file{${config.sops.secrets."grafana-admin-password".path}}";
        secret_key = "$__file{${config.sops.secrets."grafana-secret-key".path}}";
        disable_gravatar = true;
      };
      users.allow_sign_up = false;
      "auth.anonymous".enabled = false;
      analytics = {
        reporting_enabled = false;
        check_for_updates = false;
        check_for_plugin_updates = false;
      };
    };
    provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          type = "prometheus";
          uid = "prometheus";
          url = "http://127.0.0.1:9090";
          isDefault = true;
        }
        {
          name = "Loki";
          type = "loki";
          uid = "loki";
          url = "http://127.0.0.1:3100";
        }
      ];
    };
  };
}
