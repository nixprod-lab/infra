# La puerta de entrada del watchdog: nginx con TLS. La app solo puede
# ESCRIBIR (logs, métricas, backups); nunca leer ni borrar.
{ config, flota, ... }:

let
  soloLaApp = ''
    allow ${flota.app.ip};
    deny all;
    auth_basic "watchdog";
    auth_basic_user_file ${config.sops.templates."ingesta-htpasswd".path};
  '';
in
{
  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    serverTokens = false;

    virtualHosts.${flota.watchdog.dominio} = {
      enableACME = true;
      forceSSL = true;

      # Loki no separa permisos: quien escribe también podría leer. Aquí
      # solo se publica el endpoint de escritura.
      locations."= /ingesta/logs/loki/api/v1/push" = {
        proxyPass = "http://127.0.0.1:3100/loki/api/v1/push";
        extraConfig = soloLaApp + "client_max_body_size 10m;";
      };
      locations."= /ingesta/metricas" = {
        proxyPass = "http://127.0.0.1:9090/api/v1/write";
        extraConfig = soloLaApp + "client_max_body_size 10m;";
      };
      # rest-server vuelve a comprobar la credencial y encierra a cada
      # servidor en su propio repositorio (privateRepos).
      locations."/ingesta/backups/" = {
        proxyPass = "http://127.0.0.1:8000/";
        extraConfig = soloLaApp + ''
          client_max_body_size 0;
          proxy_request_buffering off;
          proxy_read_timeout 300s;
        '';
      };
      # Cualquier otra ruta de ingesta (leer logs, consultar métricas…): no.
      locations."/ingesta/".return = "403";

      locations."/" = {
        proxyPass = "http://127.0.0.1:2586"; # ntfy
        proxyWebsockets = true;
      };
    };
  };
}
