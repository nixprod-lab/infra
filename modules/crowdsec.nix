# Artículo 4: CrowdSec lee los logs de SSH y nginx y bloquea en nftables a
# las IPs que se portan mal, también a las que ya atacaron a otros.
{ flota, ... }:

{
  services.crowdsec = {
    enable = true;
    hub.collections = [
      "crowdsecurity/linux" # SSH y lo básico del sistema
      "crowdsecurity/nginx" # escaneos y exploits contra la web
    ];
    settings = {
      acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
          labels.type = "syslog";
        }
        {
          source = "journalctl";
          journalctl_filter = [ "SYSLOG_IDENTIFIER=nginx" ];
          labels.type = "syslog";
        }
      ];
      # Sin esto no recibe la lista de IPs de la comunidad.
      config.api.server.online_client.credentials_path = "/var/lib/crowdsec/data/online_api_credentials.yaml"; # en data_dir: es lo único escribible para el servicio
      # Nunca bloquear a nuestros propios servidores: la app le habla al
      # watchdog todo el rato, y unos 401 seguidos no deben dejarnos sin logs.
      parsers.s02Enrich = [
        {
          name = "prod/whitelist";
          description = "Nuestros servidores";
          whitelist = {
            reason = "servidores propios";
            ip = [
              flota.app.ip
              flota.watchdog.ip
            ];
          };
        }
      ];
    };
  };

  # El bouncer aplica las decisiones: mete las IPs en un set de nftables.
  services.crowdsec-firewall-bouncer.enable = true;

  # nginx guarda sus accesos en un archivo por defecto: los mandamos al
  # journal, donde los leen CrowdSec y Alloy (artículo 9).
  # nohostname: sin él, nginx escribe "app nginx: ..." y journald no reconoce
  # el identificador. La línea queda sin SYSLOG_IDENTIFIER y el filtro de
  # CrowdSec (SYSLOG_IDENTIFIER=nginx) no ve ni un acceso.
  services.nginx.appendHttpConfig = ''
    access_log syslog:server=unix:/dev/log,tag=nginx,nohostname combined;
  '';
}
