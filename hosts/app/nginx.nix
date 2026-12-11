# Artículos 6 y 11: nginx con TLS de Let's Encrypt delante de las apps.
# Reparte entre las dos réplicas de cada app y, si una no responde (porque
# se está reiniciando en un despliegue), reintenta en la otra.
{
  config,
  lib,
  flota,
  apps,
  pkgs,
  ...
}:

let
  phpWeb = apps.phpWeb;
  vulnDemo = config.prod.vulnDemo;
  vulnApp = import ./vuln.nix { inherit pkgs; };
  replica = {
    max_fails = 1;
    fail_timeout = "5s";
  };
  fastcgi = script: ''
    include ${config.services.nginx.package}/conf/fastcgi_params;
    fastcgi_param SCRIPT_FILENAME ${script};
    fastcgi_pass php-web;
    fastcgi_next_upstream error timeout;
    fastcgi_next_upstream_tries 2;
    fastcgi_connect_timeout 3s;
    fastcgi_read_timeout 15s;
  '';
in
{
  services.nginx = {
    # La configuración lleva la ruta de php-web en el store: cambia en cada
    # despliegue. Por defecto NixOS reinicia nginx (corta las conexiones
    # abiertas); con reload, los workers viejos terminan lo que tienen.
    enableReload = true;
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;
    serverTokens = false;

    appendHttpConfig = ''
      limit_req_zone $binary_remote_addr zone=api:10m rate=10r/s;
      limit_req_status 429;
    '';

    upstreams = {
      notes-api.servers = {
        "127.0.0.1:3000" = replica;
        "127.0.0.1:3001" = replica;
      };
      php-web.servers = {
        "127.0.0.1:9000" = replica;
        "127.0.0.1:9001" = replica;
      };
    };

    virtualHosts.${flota.app.dominio} = {
      enableACME = true;
      forceSSL = true;

      extraConfig = ''
        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header X-Frame-Options "DENY" always;
        add_header Referrer-Policy "no-referrer" always;
        add_header Content-Security-Policy "default-src 'self'; frame-ancestors 'none'" always;
        client_max_body_size 16k;
      '';

      locations."/api/" = {
        proxyPass = "http://notes-api";
        extraConfig = ''
          limit_req zone=api burst=20 nodelay;
          proxy_next_upstream error timeout http_502 http_503;
          proxy_next_upstream_tries 2;
          proxy_connect_timeout 3s;
          proxy_read_timeout 15s;
        '';
      };

      # Todo lo demás va al front controller de PHP. nginx no necesita ver
      # los archivos: la ruta es la del /nix/store, igual dentro de la imagen.
      locations."/".extraConfig = fastcgi "${phpWeb}/public/index.php";

      # Artículo 10: solo existe en las configuraciones app-vulndemo*.
      locations."= /vuln.php" = lib.mkIf vulnDemo.enable {
        extraConfig = fastcgi "${vulnApp}/vuln/vuln.php";
      };
    };

    # Estado de nginx para su exporter, solo en localhost.
    virtualHosts."estado" = {
      listen = [
        {
          addr = "127.0.0.1";
          port = 8081;
        }
      ];
      locations."= /nginx_status".extraConfig = ''
        stub_status;
        access_log off;
      '';
    };
  };

  services.prometheus.exporters.nginx = {
    enable = true;
    listenAddress = "127.0.0.1";
    scrapeUri = "http://127.0.0.1:8081/nginx_status";
  };
  prod.metricasLocales.nginx = 9113;
}
